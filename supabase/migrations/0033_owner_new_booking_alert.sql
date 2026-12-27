-- Saloni — telling the salon when somebody books
--
-- Asked for by the owner after testing on a phone: a customer books, and the
-- salon hears nothing until somebody happens to open the calendar. 0028 told
-- the CUSTOMER their booking was confirmed; nobody told the salon it had one.
--
-- Now every booking a customer makes queues a push to the salon's owner — on
-- every phone or browser they registered — with what was booked, when, with
-- whom and the customer's display name (the same name the calendar already
-- shows them: guarantee 9, no e-mail and no phone number). E-mail too, once
-- 'email' is in notification_settings.channels.
--
-- Not sent, deliberately:
--   * a walk-in or phone booking — the owner typed it themselves;
--   * an owner booking at their own salon — they know;
--   * a booking already cancelled by the time it commits.
--
-- SWITCHED OFF UNTIL THE WORKER KNOWS THIS KIND, by its own flag rather than
-- 0028's notices_enabled, so the salon can be told without customers' notices
-- having to be on and the other way round. An older worker refuses a kind it
-- has no words for (message.ts throws), so a row queued too early fails with
-- a reason rather than arriving worded as a seat offer — but the order is
-- still: redeploy the worker, then switch this on. supabase/README.md.

alter table notification_settings
  add column owner_booking_alerts boolean not null default false;

comment on column notification_settings.owner_booking_alerts is
  'Push the salon owner when a customer books (0033). Switch on only after deploying '
  'a send-notifications worker that knows the salon_new_booking kind.';

create function public.enqueue_owner_booking_alert(p_booking_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  s       notification_settings%rowtype;
  b       bookings%rowtype;
  v_owner profiles%rowtype;
  v_email text;
  v_payload jsonb;
begin
  select * into s from notification_settings where id;
  if s.id is null or not s.owner_booking_alerts then
    return;
  end if;

  select * into b from bookings where id = p_booking_id;
  -- A walk-in has no customer account: the owner wrote it down themselves.
  if b.id is null or b.customer_id is null or b.status not in ('pending', 'confirmed') then
    return;
  end if;

  select p.* into v_owner
    from salons sa join profiles p on p.id = sa.owner_id
   where sa.id = b.salon_id;
  if v_owner.id is null or v_owner.id = b.customer_id then
    return;
  end if;

  v_payload := booking_notice_payload(b.id, 'salon_new_booking')
    || jsonb_build_object(
         -- The display name and nothing else, as salon_day() gives it.
         'customer', (select nullif(full_name, '') from profiles where id = b.customer_id),
         'staff', (select jsonb_build_object('en', st.name_en, 'ar', st.name_ar)
                     from staff st where st.id = b.staff_id),
         'requested_staff', b.staff_requested
       );

  if 'push' = any (s.channels) and v_owner.allow_push
     and exists (select 1 from push_subscriptions where profile_id = v_owner.id) then
    insert into notifications (profile_id, channel, template, payload, locale, send_after, booking_id)
    values (v_owner.id, 'push', 'salon_new_booking', v_payload, v_owner.locale, now(), b.id)
    on conflict do nothing;
  end if;

  select u.email into v_email from auth.users u where u.id = v_owner.id;
  if 'email'::text = any (s.channels::text[]) and coalesce(v_email, '') <> '' then
    insert into notifications (profile_id, channel, template, payload, locale, send_after, booking_id)
    values (v_owner.id, 'email'::text::notify_channel, 'salon_new_booking', v_payload,
            v_owner.locale, now(), b.id)
    on conflict do nothing;
  end if;
end;
$$;

revoke all on function public.enqueue_owner_booking_alert(uuid) from public;
revoke execute on function public.enqueue_owner_booking_alert(uuid) from anon, authenticated;

-- At commit, like 0028's confirmation: create_booking() writes the booking and
-- then its items, and the alert names the services.
create function public.bookings_notify_owner()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform enqueue_owner_booking_alert(new.id);
  return null;
end;
$$;

revoke all on function public.bookings_notify_owner() from public;
revoke execute on function public.bookings_notify_owner() from anon, authenticated;

create constraint trigger bookings_notify_owner
  after insert on bookings
  deferrable initially deferred
  for each row execute function public.bookings_notify_owner();
