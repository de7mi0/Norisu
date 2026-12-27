-- Saloni — a visit completes itself when it is over
--
-- Asked for by the owner after testing: a salon that never taps "Complete"
-- leaves every visit hanging as "confirmed" for ever, so the customer can
-- never review it and the commission statement never counts it. Now an
-- appointment that is still pending, confirmed or in progress when its end
-- time has passed becomes completed on its own.
--
-- What stays the owner's: a customer who never came. The owner marks no-show
-- as before, at any time until the visit ends; and because the automatic
-- completion cannot know who stayed away, an AUTOMATICALLY completed visit may
-- still be changed to no-show by the owner for 48 hours after it ended, while
-- nobody has reviewed it. That is the only way out of `completed` this opens:
-- 0029's rule — a completed visit stays completed — still holds for one the
-- owner completed by hand, for a reviewed one, and after the 48 hours, so a
-- month-end flip to dodge commission is still refused.
--
-- When it runs: whenever the owner's day is read (salon_day), whenever the app
-- asks before showing a customer their bookings, and every few minutes from a
-- pg_cron job if one is scheduled (supabase/README.md, 0034). Nothing here
-- depends on the job; it only means nobody has to open the app.

alter table bookings
  add column auto_completed_at timestamptz;

comment on column bookings.auto_completed_at is
  'Set when the visit was completed automatically at its end time (0034), not by the owner. '
  'In no browser grant: only complete_finished_bookings() writes it.';

create index bookings_unfinished_end_idx on bookings (ends_at)
  where status in ('pending', 'confirmed', 'in_progress');

-- ---------------------------------------------------------------------------
-- 1. The status rule, with the two new doors
-- ---------------------------------------------------------------------------

create or replace function public.enforce_booking_status_transition()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.status is not distinct from old.status then
    return new;
  end if;

  -- No JWT means service_role: the dashboard and the migrations themselves.
  if auth.uid() is null or is_admin() then
    return new;
  end if;

  -- The automatic completion. auto_completed_at is in no browser grant, so
  -- only complete_finished_bookings() can arrive here with it set; a customer
  -- writing status = 'completed' on their own row leaves it null and falls
  -- through to the refusal below.
  if new.status = 'completed'
     and old.status in ('pending', 'confirmed', 'in_progress')
     and new.auto_completed_at is not null and old.auto_completed_at is null
     and new.ends_at <= now() then
    return new;
  end if;

  if is_salon_owner(old.salon_id) then
    if old.status = 'completed' then
      -- The one correction: somebody who never came, on a visit the app
      -- completed by itself, soon after, and before anybody reviewed it.
      if new.status = 'no_show'
         and old.auto_completed_at is not null
         and now() < old.ends_at + interval '48 hours'
         and not exists (select 1 from reviews r where r.booking_id = old.id) then
        return new;
      end if;
      raise exception 'a completed visit cannot be changed; contact Saloni to correct it'
        using errcode = '42501';
    end if;
    return new;
  end if;

  -- The customer may call it off, and that is all (0006, unchanged).
  if old.customer_id = auth.uid() then
    if new.status = 'cancelled' and old.status in ('pending', 'confirmed') then
      return new;
    end if;
    raise exception 'a customer may only cancel a pending or confirmed booking'
      using errcode = '42501';
  end if;

  raise exception 'not entitled to change this booking''s status'
    using errcode = '42501';
end;
$$;

revoke all on function public.enforce_booking_status_transition() from public;
revoke execute on function public.enforce_booking_status_transition() from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Completing what is over
-- ---------------------------------------------------------------------------

-- Takes no arguments and touches only visits that are already over, so there
-- is nothing a caller can aim. A signed-in caller completes their own
-- bookings and their own salon's; with no JWT (the cron job) it completes
-- everybody's.
create function public.complete_finished_bookings()
returns integer
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  n integer;
begin
  update bookings b
     set status = 'completed', auto_completed_at = now()
   where b.status in ('pending', 'confirmed', 'in_progress')
     and b.ends_at <= now()
     and (v_uid is null
          or b.customer_id = v_uid
          or exists (select 1 from salons s where s.id = b.salon_id and s.owner_id = v_uid));
  get diagnostics n = row_count;
  return n;
end;
$$;

revoke all on function public.complete_finished_bookings() from public;
revoke execute on function public.complete_finished_bookings() from anon;
grant execute on function public.complete_finished_bookings() to authenticated;

-- ---------------------------------------------------------------------------
-- 3. The owner's day: completes first, and says which were automatic
-- ---------------------------------------------------------------------------

drop function if exists public.salon_day(uuid, date);

create function public.salon_day(
  p_salon_id uuid,
  p_day      date
)
returns table (
  booking_id     uuid,
  reference      text,
  starts_at      timestamptz,
  ends_at        timestamptz,
  status         booking_status,
  staff_name_en  text,
  staff_name_ar  text,
  customer_name  text,
  customer_phone text,
  is_walk_in     boolean,
  services_en    text[],
  services_ar    text[],
  total_halalas  integer,
  auto_completed boolean
)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
begin
  if not is_salon_owner(p_salon_id) then
    raise exception 'not the owner of this salon' using errcode = '42501';
  end if;

  perform complete_finished_bookings();

  return query
  select
    b.id,
    b.reference,
    b.starts_at,
    b.ends_at,
    b.status,
    st.name_en,
    st.name_ar,
    coalesce(nullif(p.full_name, ''), nullif(b.guest_name, '')),
    -- Never p.phone: guarantee 9, and assertion 92 fails if that changes.
    b.guest_phone,
    -- A walk-in the salon wrote, not a booking whose customer has left.
    b.customer_id is null and b.anonymised_at is null,
    items.names_en,
    items.names_ar,
    b.total_halalas,
    b.auto_completed_at is not null
  from bookings b
  left join profiles p on p.id = b.customer_id
  left join staff st on st.id = b.staff_id
  cross join lateral (
    select
      coalesce(array_agg(bi.name_en order by bi.id), '{}') as names_en,
      coalesce(array_agg(bi.name_ar order by bi.id), '{}') as names_ar
    from booking_items bi
    where bi.booking_id = b.id
  ) items
  where b.salon_id = p_salon_id
    and (b.starts_at at time zone 'Asia/Riyadh')::date = p_day
  order by b.starts_at;
end;
$$;

comment on function public.salon_day(uuid, date) is
  'One salon-day''s appointments for its owner, walk-ins included. security definer so it can '
  'read the customer''s display name, which profiles_select_own otherwise hides; returns no '
  'other profile detail, and the only phone number it returns is one the salon typed itself. '
  'Completes the salon''s finished visits first (0034).';

revoke all on function public.salon_day(uuid, date) from public;
revoke execute on function public.salon_day(uuid, date) from anon;
grant execute on function public.salon_day(uuid, date) to authenticated;
