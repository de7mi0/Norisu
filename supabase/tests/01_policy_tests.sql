-- Saloni — schema and policy assertions.
--
-- Run with scripts/test-db.sh. Every check raises an exception on failure, so
-- the script exits non-zero if any guarantee is broken.

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- Fixtures, created as superuser so RLS does not interfere with setup.
-- ---------------------------------------------------------------------------

insert into auth.users (id, phone) values
  ('11111111-1111-1111-1111-111111111111', '+966500000001'), -- customer A
  ('22222222-2222-2222-2222-222222222222', '+966500000002'), -- customer B
  ('33333333-3333-3333-3333-333333333333', '+966500000003'), -- vendor  A
  ('44444444-4444-4444-4444-444444444444', '+966500000004'); -- vendor  B

update profiles set role = 'vendor'
  where id in ('33333333-3333-3333-3333-333333333333',
               '44444444-4444-4444-4444-444444444444');

insert into salons (id, owner_id, slug, name_en, name_ar, is_verified, is_published)
values
  ('aaaaaaaa-0000-0000-0000-000000000001',
   '33333333-3333-3333-3333-333333333333',
   'maison-noir', 'Maison Noir', 'ميزون نوار', true, true),
  ('bbbbbbbb-0000-0000-0000-000000000002',
   '44444444-4444-4444-4444-444444444444',
   'rose-oud', 'Rose & Oud', 'وردة وعود', true, true);

insert into services (id, salon_id, name_en, name_ar, duration_minutes, price_halalas, discount_percent)
values
  ('cccccccc-0000-0000-0000-000000000001',
   'aaaaaaaa-0000-0000-0000-000000000001',
   'Signature Haircut', 'قص شعر', 45, 15000, 20);

insert into staff (id, salon_id, name_en, name_ar, initials)
values
  ('dddddddd-0000-0000-0000-000000000001',
   'aaaaaaaa-0000-0000-0000-000000000001', 'Layla A.', 'ليلى ع.', 'LA');

-- 10:00–23:00 every day but Friday, which opens at 14:00. Mirrors seed.sql.
insert into working_hours (salon_id, day_of_week, opens_at, closes_at)
select 'aaaaaaaa-0000-0000-0000-000000000001', d, time '10:00', time '23:00'
from generate_series(0, 6) d where d <> 5;
insert into working_hours (salon_id, day_of_week, opens_at, closes_at)
values ('aaaaaaaa-0000-0000-0000-000000000001', 5, time '14:00', time '23:00');


-- ---------------------------------------------------------------------------
-- A day the salon is actually open at the times these assertions book.
--
-- The fixture above mirrors seed.sql, where Friday opens at 14:00 rather than
-- 10:00. Most assertions below book a fixed clock time — 12:00, 15:00 — on a
-- day expressed as an offset from today, which means they pass six days a week
-- and fail on the seventh. Assertion 21 found this by failing on a Friday, five
-- weeks after it was written.
--
-- Stepping over Friday keeps every offset stable and makes the suite give the
-- same answer whichever day it is run. Assertion 25, which is specifically
-- about Friday's late start, finds its own Friday and does not use this.
-- ---------------------------------------------------------------------------

-- The p_offset-th day from now that is not a Friday. Nudging a Friday forward
-- by one is not enough: two adjacent offsets would then land on the same date,
-- and these assertions rely on having a day each — one test's bookings would
-- silently occupy another's slots. Counting non-Fridays keeps every offset
-- distinct as well as open.
create function test_day(p_offset integer) returns date
language sql stable as $$
  select d::date
  from generate_series(current_date + 1,
                       current_date + p_offset + (p_offset / 5) + 8,
                       interval '1 day') d
  where extract(dow from d) <> 5
  offset greatest(p_offset, 1) - 1
  limit 1;
$$;

-- ---------------------------------------------------------------------------
-- 1. A staff member cannot be booked twice over the same period.
--    This is the guarantee the UI cannot make.
-- ---------------------------------------------------------------------------

insert into bookings (
  reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
  subtotal_halalas, total_halalas
) values (
  'SL-0001', '11111111-1111-1111-1111-111111111111',
  'aaaaaaaa-0000-0000-0000-000000000001', 'dddddddd-0000-0000-0000-000000000001',
  '2026-08-20 10:00+03', '2026-08-20 10:45+03', 'confirmed', 12000, 13800
);

do $$
begin
  -- Overlaps the booking above by 15 minutes.
  insert into bookings (
    reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    'SL-0002', '22222222-2222-2222-2222-222222222222',
    'aaaaaaaa-0000-0000-0000-000000000001', 'dddddddd-0000-0000-0000-000000000001',
    '2026-08-20 10:30+03', '2026-08-20 11:15+03', 'confirmed', 12000, 13800
  );
  raise exception 'FAIL 1: overlapping booking was accepted';
exception
  when exclusion_violation then
    raise notice 'PASS 1: overlapping booking rejected by the database';
end
$$;

-- ---------------------------------------------------------------------------
-- 2. Cancelling frees the slot, so it can be rebooked.
-- ---------------------------------------------------------------------------

update bookings set status = 'cancelled', cancelled_at = now()
  where reference = 'SL-0001';

insert into bookings (
  reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
  subtotal_halalas, total_halalas
) values (
  'SL-0003', '22222222-2222-2222-2222-222222222222',
  'aaaaaaaa-0000-0000-0000-000000000001', 'dddddddd-0000-0000-0000-000000000001',
  '2026-08-20 10:00+03', '2026-08-20 10:45+03', 'confirmed', 12000, 13800
);

do $$
begin
  raise notice 'PASS 2: a cancelled booking releases its slot';
end
$$;

-- ---------------------------------------------------------------------------
-- 3. Editing a service price must not change past bookings.
-- ---------------------------------------------------------------------------

insert into booking_items (
  booking_id, service_id, name_en, name_ar, duration_minutes,
  unit_price_halalas, discount_percent
)
select id, 'cccccccc-0000-0000-0000-000000000001',
       'Signature Haircut', 'قص شعر', 45, 15000, 20
from bookings where reference = 'SL-0003';

-- The salon raises its prices.
update services set price_halalas = 18000
  where id = 'cccccccc-0000-0000-0000-000000000001';

do $$
declare
  snapshotted integer;
begin
  select unit_price_halalas into snapshotted
  from booking_items bi
  join bookings b on b.id = bi.booking_id
  where b.reference = 'SL-0003';

  if snapshotted <> 15000 then
    raise exception 'FAIL 3: past booking changed to % after a price rise', snapshotted;
  end if;
  raise notice 'PASS 3: past booking still reads 15000 after the price rose to 18000';
end
$$;

-- ---------------------------------------------------------------------------
-- 4. A customer sees only their own bookings.
-- ---------------------------------------------------------------------------

do $$
declare
  visible integer;
begin
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;

  select count(*) into visible from bookings;

  -- Customer A owns SL-0001 only; SL-0003 belongs to customer B.
  if visible <> 1 then
    raise exception 'FAIL 4: customer A can see % bookings, expected 1', visible;
  end if;
  raise notice 'PASS 4: customer A sees only their own booking';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 5. A salon owner sees every booking made with their salon.
-- ---------------------------------------------------------------------------

do $$
declare
  visible integer;
begin
  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;

  select count(*) into visible from bookings;
  if visible <> 2 then
    raise exception 'FAIL 5: vendor A can see % bookings, expected 2', visible;
  end if;
  raise notice 'PASS 5: vendor A sees both bookings at their salon';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 6. A vendor cannot see or touch another vendor's salon data.
--    This is the one that matters most: it is the tenant boundary.
-- ---------------------------------------------------------------------------

do $$
declare
  visible integer;
  touched integer;
begin
  perform auth.login_as('44444444-4444-4444-4444-444444444444'); -- vendor B
  set local role authenticated;

  select count(*) into visible from bookings;
  if visible <> 0 then
    raise exception 'FAIL 6a: vendor B can see % bookings at another salon', visible;
  end if;

  -- Attempt to discount a competitor's service.
  update services set price_halalas = 1
    where id = 'cccccccc-0000-0000-0000-000000000001';
  get diagnostics touched = row_count;

  if touched <> 0 then
    raise exception 'FAIL 6b: vendor B modified another salon''s service';
  end if;
  raise notice 'PASS 6: vendor B sees no other salon''s bookings and cannot edit its services';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 7. A customer cannot create a booking in someone else's name — and since
--     0008, cannot create one directly at all. create_booking() takes no
--     customer parameter, so filing a booking under somebody else stopped being
--     a rule to enforce and became impossible to express.
-- ---------------------------------------------------------------------------

do $$
begin
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;

  insert into bookings (
    reference, customer_id, salon_id, starts_at, ends_at,
    subtotal_halalas, total_halalas
  ) values (
    'SL-9999', '22222222-2222-2222-2222-222222222222', -- not themselves
    'aaaaaaaa-0000-0000-0000-000000000001',
    '2026-08-21 10:00+03', '2026-08-21 10:45+03', 12000, 13800
  );
  raise exception 'FAIL 7: booking created on behalf of another customer';
exception
  when insufficient_privilege then
    raise notice 'PASS 7: cannot book in another customer''s name';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 8. Reviews can only be left for a completed booking of your own.
-- ---------------------------------------------------------------------------

do $$
declare
  target uuid;
begin
  select id into target from bookings where reference = 'SL-0003';

  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;

  -- The visit has not happened yet: status is 'confirmed'.
  insert into reviews (booking_id, salon_id, customer_id, rating, body)
  values (target, 'aaaaaaaa-0000-0000-0000-000000000001',
          '22222222-2222-2222-2222-222222222222', 5, 'Lovely');
  raise exception 'FAIL 8: review accepted for a visit that has not happened';
exception
  when insufficient_privilege then
    raise notice 'PASS 8: review rejected until the booking is completed';
end
$$;
reset role;

-- Once completed, the same review is allowed.
update bookings set status = 'completed' where reference = 'SL-0003';

do $$
declare
  target uuid;
begin
  select id into target from bookings where reference = 'SL-0003';

  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;

  insert into reviews (booking_id, salon_id, customer_id, rating, body)
  values (target, 'aaaaaaaa-0000-0000-0000-000000000001',
          '22222222-2222-2222-2222-222222222222', 5, 'Lovely');
  raise notice 'PASS 9: review accepted once the booking is completed';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 10. An unverified salon cannot be published.
-- ---------------------------------------------------------------------------

do $$
begin
  insert into salons (owner_id, slug, name_en, name_ar, is_verified, is_published)
  values ('44444444-4444-4444-4444-444444444444',
          'unverified', 'Unverified', 'غير موثق', false, true);
  raise exception 'FAIL 10: an unverified salon was published';
exception
  when check_violation then
    raise notice 'PASS 10: publishing requires verification';
end
$$;

-- ---------------------------------------------------------------------------
-- 11. A salon has at most one cover photo.
-- ---------------------------------------------------------------------------

-- Real paths: `<salon id>/<kind>/<file>`, which 0015 now constrains them to.
insert into salon_media (salon_id, storage_path, is_cover)
values ('aaaaaaaa-0000-0000-0000-000000000001',
        'aaaaaaaa-0000-0000-0000-000000000001/cover/1.jpg', true);

do $$
begin
  insert into salon_media (salon_id, storage_path, is_cover)
  values ('aaaaaaaa-0000-0000-0000-000000000001',
          'aaaaaaaa-0000-0000-0000-000000000001/cover/2.jpg', true);
  raise exception 'FAIL 11: a second cover photo was accepted';
exception
  when unique_violation then
    raise notice 'PASS 11: only one cover photo per salon';
end
$$;

-- ---------------------------------------------------------------------------
-- 12. One live waitlist request per customer, per salon, per day.
-- ---------------------------------------------------------------------------

insert into waitlist_entries (customer_id, salon_id, requested_date)
values ('11111111-1111-1111-1111-111111111111',
        'aaaaaaaa-0000-0000-0000-000000000001', '2026-08-25');

do $$
begin
  insert into waitlist_entries (customer_id, salon_id, requested_date)
  values ('11111111-1111-1111-1111-111111111111',
          'aaaaaaaa-0000-0000-0000-000000000001', '2026-08-25');
  raise exception 'FAIL 12: duplicate waitlist request accepted';
exception
  when unique_violation then
    raise notice 'PASS 12: one active waitlist request per salon per day';
end
$$;

-- ---------------------------------------------------------------------------
-- 13. Anonymous visitors read published salons but no bookings.
-- ---------------------------------------------------------------------------

do $$
declare
  salons_visible integer;
  bookings_visible integer;
begin
  perform set_config('request.jwt.claims', '', true);
  set local role anon;

  select count(*) into salons_visible from salons;
  select count(*) into bookings_visible from bookings;

  if salons_visible <> 2 then
    raise exception 'FAIL 13a: anon sees % published salons, expected 2', salons_visible;
  end if;
  if bookings_visible <> 0 then
    raise exception 'FAIL 13b: anon can read % bookings', bookings_visible;
  end if;
  raise notice 'PASS 13: anon reads published salons and no bookings';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 14. The rating view reflects published reviews.
-- ---------------------------------------------------------------------------

do $$
declare
  computed numeric;
begin
  select rating into computed from salon_ratings
  where salon_id = 'aaaaaaaa-0000-0000-0000-000000000001';

  if computed is distinct from 5.0 then
    raise exception 'FAIL 14: salon rating is %, expected 5.0', computed;
  end if;
  raise notice 'PASS 14: salon rating computed from reviews';
end
$$;

-- ---------------------------------------------------------------------------
-- 15. The catalogue query the app actually issues.
--     Names every column src/data/repository.ts reads, so renaming one here
--     fails the tests rather than the app in someone's browser.
-- ---------------------------------------------------------------------------

do $$
declare
  salon_count integer;
  service_count integer;
  staff_count integer;
begin
  perform set_config('request.jwt.claims', '', true);
  set local role anon;

  select count(*) into salon_count from (
    select id, slug, name_en, name_ar, tags_en, tags_ar, category_en, category_ar,
           area_en, area_ar, phone, is_published
    from salons
    where is_published
    order by name_en
  ) q;

  select count(*) into service_count from (
    select id, salon_id, name_en, name_ar, duration_minutes, price_halalas,
           discount_percent, is_active, is_archived, sort_order
    from services
    where is_active and not is_archived
    order by sort_order
  ) q;

  select count(*) into staff_count from (
    select id, salon_id, name_en, name_ar, role_en, role_ar, initials,
           is_active, is_archived, sort_order
    from staff
    where is_active and not is_archived
    order by sort_order
  ) q;

  -- The rating view must be readable too, even while it is empty.
  perform salon_id, rating, review_count from salon_ratings;

  if salon_count <> 2 then
    raise exception 'FAIL 15: anon sees % published salons, expected 2', salon_count;
  end if;
  if service_count <> 1 then
    raise exception 'FAIL 15: anon sees % live services, expected 1', service_count;
  end if;
  if staff_count <> 1 then
    raise exception 'FAIL 15: anon sees % active staff, expected 1', staff_count;
  end if;
  raise notice 'PASS 15: the app''s catalogue query works for an anonymous visitor';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 16. Sign-in: a user reads their own profile and nobody else's, and can save
--     their language preference. These are the two policies src/lib/auth.ts
--     depends on the moment somebody signs in.
-- ---------------------------------------------------------------------------

do $$
declare
  visible integer;
  own_role user_role;
  saved text;
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"11111111-1111-1111-1111-111111111111"}',
    true
  );
  set local role authenticated;

  -- Four profiles exist; the policy narrows that to one.
  select count(*) into visible from profiles;
  if visible <> 1 then
    raise exception 'FAIL 16a: customer A sees % profiles, expected only their own', visible;
  end if;

  -- Exactly the columns fetchProfile() selects.
  select role into own_role from profiles
  where id = '11111111-1111-1111-1111-111111111111';
  perform id, role, full_name, phone, locale from profiles;
  if own_role <> 'customer' then
    raise exception 'FAIL 16b: new accounts default to role %, expected customer', own_role;
  end if;

  update profiles set locale = 'ar'
  where id = '11111111-1111-1111-1111-111111111111';
  select locale into saved from profiles
  where id = '11111111-1111-1111-1111-111111111111';
  if saved <> 'ar' then
    raise exception 'FAIL 16c: language preference saved as %, expected ar', saved;
  end if;

  -- Writing somebody else's preference must change nothing.
  update profiles set locale = 'ar'
  where id = '22222222-2222-2222-2222-222222222222';
  if found then
    raise exception 'FAIL 16d: customer A rewrote another account''s profile';
  end if;

  raise notice 'PASS 16: a signed-in user reads and updates only their own profile';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 17. The booking the app actually makes, through create_booking().
--     Since 0008 this is the only way one comes into existence: the client no
--     longer states the price, or the staff member, or the end time.
-- ---------------------------------------------------------------------------

do $$
declare
  customer uuid := '22222222-2222-2222-2222-222222222222';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  -- Read rather than hardcoded: what matters is that the function prices from
  -- the salon's own row, whatever earlier assertions have left it saying.
  listed   integer;
  cut      integer;
  net      integer;
  -- Far enough out that it cannot collide with the availability fixtures below,
  -- which all work a week ahead.
  day      date := test_day(200);
  at_time  timestamptz := (day + time '14:30') at time zone 'Asia/Riyadh';
  made     record;
  readback record;
begin
  select price_halalas, discount_percent into listed, cut
  from services where id = service;
  net := round(listed::numeric * (100 - cut) / 100)::integer;

  perform auth.login_as(customer);
  set local role authenticated;

  select * into made from create_booking(
    'aaaaaaaa-0000-0000-0000-000000000001',
    null,                                             -- any professional
    array[service]::uuid[],
    at_time,
    'applepay'
  );

  reset role;

  -- The price is the salon's, not the caller's.
  select b.reference, b.subtotal_halalas, b.discount_halalas, b.vat_halalas,
         b.total_halalas, b.staff_id, b.staff_requested, b.status, b.paid_at,
         b.ends_at, i.name_ar, i.unit_price_halalas,
         sa.name_en as salon_name, st.name_en as staff_name
    into readback
  from bookings b
  join booking_items i on i.booking_id = b.id
  join salons sa on sa.id = b.salon_id
  left join staff st on st.id = b.staff_id
  where b.id = made.booking_id;

  -- Line discounted and rounded on its own, VAT taken on the net. This is
  -- totalsFor() in src/data/bookings.ts, restated — if the two ever disagree,
  -- the cart total and the invoice disagree.
  if readback.subtotal_halalas <> listed
     or readback.discount_halalas <> listed - net
     or readback.vat_halalas <> round(net::numeric * 0.150)::integer
     or readback.total_halalas <> net + round(net::numeric * 0.150)::integer then
    raise exception 'FAIL 17a: priced % / % / % / % from a listed % at %%%',
      readback.subtotal_halalas, readback.discount_halalas,
      readback.vat_halalas, readback.total_halalas, listed, cut;
  end if;
  -- A discount that silently stopped applying would still satisfy the formula
  -- above if both sides dropped it, so check it actually bit.
  if cut > 0 and readback.discount_halalas <= 0 then
    raise exception 'FAIL 17b: the %%% discount was not applied', cut;
  end if;
  if made.total_halalas <> readback.total_halalas then
    raise exception 'FAIL 17c: the function reported a different total (% vs %)',
      made.total_halalas, readback.total_halalas;
  end if;

  -- Nobody was named, so somebody was assigned anyway — that is what brings the
  -- no-double-booking constraint to bear on "any professional".
  if readback.staff_id is null then
    raise exception 'FAIL 17d: no staff member was assigned';
  end if;
  if readback.staff_requested then
    raise exception 'FAIL 17e: an unnamed booking was recorded as a request';
  end if;

  -- The end time follows the service length, not anything the caller said.
  if readback.ends_at <> at_time + interval '45 minutes' then
    raise exception 'FAIL 17f: the appointment does not last 45 minutes';
  end if;

  -- Simulated checkout: a method is recorded, no money moved.
  if readback.paid_at is not null then
    raise exception 'FAIL 17g: the booking came out marked paid';
  end if;

  -- Arabic must survive the round trip byte for byte.
  if readback.name_ar <> 'قص شعر' then
    raise exception 'FAIL 17h: Arabic service name came back as %', readback.name_ar;
  end if;
  if readback.salon_name is null or readback.staff_name is null then
    raise exception 'FAIL 17i: the joins the app relies on returned nothing';
  end if;

  -- Later assertions work on this booking; the reference is generated by the
  -- database now, so it is carried forward rather than hardcoded.
  perform set_config('saloni.booking_ref', readback.reference, false);

  raise notice 'PASS 17: create_booking() prices, assigns and writes in one call';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 18. The price snapshot outlives a price change, and a booking cannot be
--     filed under somebody else's name.
-- ---------------------------------------------------------------------------

do $$
declare
  charged integer;
begin
  -- The salon raises its price after the booking above was taken.
  update services set price_halalas = 25000
  where id = 'cccccccc-0000-0000-0000-000000000001';

  select i.unit_price_halalas into charged
  from booking_items i
  join bookings b on b.id = i.booking_id
  where b.reference = current_setting('saloni.booking_ref');

  -- Whatever the service listed at when the booking was made, that is what the
  -- item still says — 25000 above must not reach it.
  if charged = 25000 then
    raise exception 'FAIL 18a: the price rise rewrote a past booking';
  end if;

  perform set_config(
    'request.jwt.claims',
    '{"sub":"22222222-2222-2222-2222-222222222222"}',
    true
  );
  set local role authenticated;

  begin
    insert into bookings (
      reference, customer_id, salon_id, starts_at, ends_at, status,
      subtotal_halalas, total_halalas
    ) values (
      'SL-FORGERY', '11111111-1111-1111-1111-111111111111',
      'aaaaaaaa-0000-0000-0000-000000000001',
      '2027-04-01 10:00+03', '2027-04-01 10:45+03', 'confirmed', 15000, 17250
    );
    raise exception 'FAIL 18b: booked an appointment in another customer''s name';
  exception
    when insufficient_privilege then null;
  end;

  raise notice 'PASS 18: prices are snapshotted and bookings cannot be forged';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 19. Rescheduling MOVES a booking. It must not leave the old one standing,
--     which is what creating a second row did — the salon was then holding two
--     appointments for one customer.
-- ---------------------------------------------------------------------------

do $$
declare
  before_count integer;
  after_count  integer;
  moved        record;
  items_after  integer;
  total_before integer;
  staff_before uuid;
  -- The day after the one assertion 17 booked, so nothing collides.
  moved_to     timestamptz := ((test_day(201)) + time '16:00') at time zone 'Asia/Riyadh';
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"22222222-2222-2222-2222-222222222222"}',
    true
  );
  set local role authenticated;

  select count(*) into before_count from bookings
  where customer_id = '22222222-2222-2222-2222-222222222222';

  select total_halalas, staff_id into total_before, staff_before
  from bookings where reference = current_setting('saloni.booking_ref');

  -- Exactly the call src/data/bookings.ts issues. Since 0008 this is a function
  -- rather than an update, because moving an unrequested booking has to be able
  -- to re-pick whoever is free.
  perform reschedule_booking(
    (select id from bookings where reference = current_setting('saloni.booking_ref')),
    moved_to
  );

  select count(*) into after_count from bookings
  where customer_id = '22222222-2222-2222-2222-222222222222';

  if after_count <> before_count then
    raise exception 'FAIL 19a: rescheduling changed the booking count from % to %',
      before_count, after_count;
  end if;

  select starts_at, reference, total_halalas, staff_id into moved
  from bookings where reference = current_setting('saloni.booking_ref');

  if moved.starts_at <> moved_to then
    raise exception 'FAIL 19b: booking did not move, starts_at is %', moved.starts_at;
  end if;
  -- The reference and the money must survive the move untouched: this is the
  -- same appointment at a new time, not a new one.
  if moved.total_halalas <> total_before then
    raise exception 'FAIL 19c: moving the booking changed its total from % to %',
      total_before, moved.total_halalas;
  end if;
  -- Nobody was named when it was booked, so the move is free to re-pick — but
  -- it must still land on somebody.
  if moved.staff_id is null then
    raise exception 'FAIL 19e: the moved booking lost its staff member';
  end if;

  select count(*) into items_after from booking_items i
  join bookings b on b.id = i.booking_id where b.reference = current_setting('saloni.booking_ref');
  if items_after <> 1 then
    raise exception 'FAIL 19d: the price snapshot was disturbed (% items)', items_after;
  end if;

  raise notice 'PASS 19: rescheduling moves the booking instead of duplicating it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 20. A cancelled booking keeps its history but releases its slot, so somebody
--     else can take the time.
-- ---------------------------------------------------------------------------

do $$
declare
  still_there integer;
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"22222222-2222-2222-2222-222222222222"}',
    true
  );
  set local role authenticated;

  update bookings set status = 'cancelled', cancelled_at = now()
  where reference = current_setting('saloni.booking_ref');

  select count(*) into still_there from bookings where reference = current_setting('saloni.booking_ref');
  if still_there <> 1 then
    raise exception 'FAIL 20a: cancelling deleted the row instead of marking it';
  end if;

  -- The freed time is immediately bookable by the same staff member, because
  -- the exclusion constraint ignores cancelled rows. Inserted as the table
  -- owner: since 0008 nobody signs in and inserts a booking directly, and what
  -- is under test here is the constraint rather than the write path.
  reset role;
  insert into bookings (
    reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    'SL-AFTERCANCEL', '22222222-2222-2222-2222-222222222222',
    'aaaaaaaa-0000-0000-0000-000000000001', 'dddddddd-0000-0000-0000-000000000001',
    ((test_day(201)) + time '16:00') at time zone 'Asia/Riyadh',
    ((test_day(201)) + time '16:45') at time zone 'Asia/Riyadh',
    'confirmed', 15000, 17250
  );

  raise notice 'PASS 20: cancelling keeps the record and frees the slot';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- Availability (0003). The booking screen used to offer nine hardcoded times;
-- these prove the times now come from the salon's hours, the service length and
-- the appointments already in the book.
--
-- Dates are relative to today on purpose: an absolute date would silently stop
-- testing anything once it fell into the past, because available_slots() never
-- offers a time that has already gone.
-- ---------------------------------------------------------------------------

-- A second staff member, so "any professional" has capacity to count.
insert into staff (id, salon_id, name_en, name_ar, initials)
values ('dddddddd-0000-0000-0000-000000000002',
        'aaaaaaaa-0000-0000-0000-000000000001', 'Noura S.', 'نورة س.', 'NS');

-- Opening hours are set up with the other fixtures at the top of this file:
-- create_booking() needs them too, and it runs long before this section.

-- ---------------------------------------------------------------------------
-- 21. A booked staff member's time is offered but marked taken, and the same
--     time stays free for a colleague.
-- ---------------------------------------------------------------------------

do $$
declare
  day        date := test_day(7);
  layla      uuid := 'dddddddd-0000-0000-0000-000000000001';
  noura      uuid := 'dddddddd-0000-0000-0000-000000000002';
  salon      uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  taken      boolean;
  colleague  boolean;
begin
  insert into bookings (
    id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    'eeeeeeee-0000-0000-0000-000000000001', 'SL-AVAIL1',
    '11111111-1111-1111-1111-111111111111', salon, layla,
    (day + time '12:00') at time zone 'Asia/Riyadh',
    (day + time '12:45') at time zone 'Asia/Riyadh',
    'confirmed', 15000, 17250
  );

  select is_free into taken from available_slots(salon, day, 45, layla)
  where (slot_at at time zone 'Asia/Riyadh')::time = time '12:00';

  if taken is null then
    raise exception 'FAIL 21a: the booked time was not offered at all; it should appear, greyed out';
  end if;
  if taken then
    raise exception 'FAIL 21b: a time already booked was offered as free';
  end if;

  select is_free into colleague from available_slots(salon, day, 45, noura)
  where (slot_at at time zone 'Asia/Riyadh')::time = time '12:00';

  if not colleague then
    raise exception 'FAIL 21c: one staff member being busy blocked another';
  end if;

  raise notice 'PASS 21: a taken time is shown taken, and only for that staff member';
end
$$;

-- ---------------------------------------------------------------------------
-- 22. An overlapping booking, not merely an identical one, takes the slot.
-- ---------------------------------------------------------------------------

do $$
declare
  day   date := test_day(7);
  layla uuid := 'dddddddd-0000-0000-0000-000000000001';
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  free  boolean;
begin
  -- 11:30 + 45 min runs to 12:15, over the 12:00 booking by a quarter hour.
  select is_free into free from available_slots(salon, day, 45, layla)
  where (slot_at at time zone 'Asia/Riyadh')::time = time '11:30';

  if free then
    raise exception 'FAIL 22: a slot overlapping an existing booking was offered';
  end if;

  raise notice 'PASS 22: partial overlaps count as taken, not just exact matches';
end
$$;

-- ---------------------------------------------------------------------------
-- 23. Rescheduling: a booking must not collide with itself, or its own current
--     time would show as unavailable on the screen used to move it.
-- ---------------------------------------------------------------------------

do $$
declare
  day   date := test_day(7);
  layla uuid := 'dddddddd-0000-0000-0000-000000000001';
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  free  boolean;
begin
  select is_free into free
  from available_slots(salon, day, 45, layla, null, 'eeeeeeee-0000-0000-0000-000000000001')
  where (slot_at at time zone 'Asia/Riyadh')::time = time '12:00';

  if not free then
    raise exception 'FAIL 23: a booking blocked its own slot while being rescheduled';
  end if;

  raise notice 'PASS 23: p_exclude_booking_id frees the appointment being moved';
end
$$;

-- ---------------------------------------------------------------------------
-- 24. Cancelling frees the time for everyone else, immediately.
-- ---------------------------------------------------------------------------

do $$
declare
  day   date := test_day(7);
  layla uuid := 'dddddddd-0000-0000-0000-000000000001';
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  free  boolean;
begin
  update bookings set status = 'cancelled', cancelled_at = now()
  where id = 'eeeeeeee-0000-0000-0000-000000000001';

  select is_free into free from available_slots(salon, day, 45, layla)
  where (slot_at at time zone 'Asia/Riyadh')::time = time '12:00';

  if not free then
    raise exception 'FAIL 24: a cancelled booking still held its slot';
  end if;

  update bookings set status = 'confirmed', cancelled_at = null
  where id = 'eeeeeeee-0000-0000-0000-000000000001';

  raise notice 'PASS 24: cancelling releases the time';
end
$$;

-- ---------------------------------------------------------------------------
-- 25. The salon's own opening hours are honoured, including Friday's late start.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  noura    uuid := 'dddddddd-0000-0000-0000-000000000002';
  friday   date;
  ordinary date := test_day(7);
  earliest time;
begin
  -- The next Friday that is not today, so "already passed" cannot interfere.
  select d::date into friday
  from generate_series(current_date + 1, current_date + 8, interval '1 day') d
  where extract(dow from d) = 5
  limit 1;

  select min((slot_at at time zone 'Asia/Riyadh')::time) into earliest
  from available_slots(salon, friday, 45, noura);

  if earliest <> time '14:00' then
    raise exception 'FAIL 25a: Friday opened at %, expected 14:00', earliest;
  end if;

  select min((slot_at at time zone 'Asia/Riyadh')::time) into earliest
  from available_slots(salon, ordinary, 45, noura);

  if earliest <> time '10:00' then
    raise exception 'FAIL 25b: an ordinary day opened at %, expected 10:00', earliest;
  end if;

  raise notice 'PASS 25: opening hours drive the times, Friday included';
end
$$;

-- ---------------------------------------------------------------------------
-- 26. A long service gets no slot that would run past closing time.
-- ---------------------------------------------------------------------------

do $$
declare
  salon  uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  noura  uuid := 'dddddddd-0000-0000-0000-000000000002';
  day    date := test_day(7);
  latest time;
begin
  -- Four hours against a 23:00 close: nothing may start after 19:00.
  select max((slot_at at time zone 'Asia/Riyadh')::time) into latest
  from available_slots(salon, day, 240, noura);

  if latest > time '19:00' then
    raise exception 'FAIL 26: a 4-hour service was offered at %, which runs past closing', latest;
  end if;

  raise notice 'PASS 26: service length is respected against closing time';
end
$$;

-- ---------------------------------------------------------------------------
-- 27. slot_step_minutes is the salon owner's setting and actually changes the
--     grid. Opening hours are already theirs; this is the spacing.
-- ---------------------------------------------------------------------------

do $$
declare
  salon  uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  noura  uuid := 'dddddddd-0000-0000-0000-000000000002';
  day    date := test_day(7);
  half   bigint;
  hourly bigint;
begin
  select count(*) into half from available_slots(salon, day, 45, noura);

  update salons set slot_step_minutes = 60 where id = salon;
  select count(*) into hourly from available_slots(salon, day, 45, noura);

  if hourly >= half then
    raise exception 'FAIL 27a: hourly spacing produced % slots, not fewer than the %  at 30 minutes', hourly, half;
  end if;

  if exists (
    select 1 from available_slots(salon, day, 45, noura)
    where extract(minute from (slot_at at time zone 'Asia/Riyadh')) <> 0
  ) then
    raise exception 'FAIL 27b: hourly spacing still offered a half-past time';
  end if;

  update salons set slot_step_minutes = 30 where id = salon;
  raise notice 'PASS 27: the salon''s slot_step_minutes sets the spacing';
end
$$;

-- ---------------------------------------------------------------------------
-- 28. "Any professional" is a capacity question, since the exclusion constraint
--     cannot cover a null staff_id. An unassigned booking holds a chair without
--     naming anyone — including against a request for the last free person.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  layla uuid := 'dddddddd-0000-0000-0000-000000000001';
  noura uuid := 'dddddddd-0000-0000-0000-000000000002';
  day   date := test_day(7);
  free  boolean;
  chairs integer;
begin
  -- Layla is already booked at 12:00 (assertion 21). One of two staff left.
  select is_free, staff_free into free, chairs
  from available_slots(salon, day, 45, null)
  where (slot_at at time zone 'Asia/Riyadh')::time = time '12:00';

  if not free or chairs <> 1 then
    raise exception 'FAIL 28a: one free staff member of two reported free=%, chairs=%', free, chairs;
  end if;

  -- An unassigned booking takes the remaining chair.
  insert into bookings (
    reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    'SL-AVAIL-ANY', '22222222-2222-2222-2222-222222222222', salon, null,
    (day + time '12:00') at time zone 'Asia/Riyadh',
    (day + time '12:45') at time zone 'Asia/Riyadh',
    'confirmed', 15000, 17250
  );

  select is_free into free from available_slots(salon, day, 45, null)
  where (slot_at at time zone 'Asia/Riyadh')::time = time '12:00';

  if free then
    raise exception 'FAIL 28b: the salon was full but still offered "any professional"';
  end if;

  -- And naming the last person must fail too, or the salon is sold three
  -- appointments for two chairs.
  select is_free into free from available_slots(salon, day, 45, noura)
  where (slot_at at time zone 'Asia/Riyadh')::time = time '12:00';

  if free then
    raise exception 'FAIL 28c: the one chair left was sold twice — once unassigned, once by name';
  end if;

  raise notice 'PASS 28: unassigned bookings consume capacity, by name or otherwise';
end
$$;

-- ---------------------------------------------------------------------------
-- 29. A salon-wide closure blacks out the period for everybody.
-- ---------------------------------------------------------------------------

do $$
declare
  salon  uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  noura  uuid := 'dddddddd-0000-0000-0000-000000000002';
  day    date := test_day(7);
  during boolean;
  after  boolean;
begin
  insert into time_off (salon_id, staff_id, starts_at, ends_at, reason)
  values (salon, null,
          (day + time '16:00') at time zone 'Asia/Riyadh',
          (day + time '18:00') at time zone 'Asia/Riyadh',
          'Maintenance');

  select is_free into during from available_slots(salon, day, 45, noura)
  where (slot_at at time zone 'Asia/Riyadh')::time = time '16:30';

  select is_free into after from available_slots(salon, day, 45, noura)
  where (slot_at at time zone 'Asia/Riyadh')::time = time '18:00';

  if during then
    raise exception 'FAIL 29a: a slot inside a salon-wide closure was offered';
  end if;
  if not after then
    raise exception 'FAIL 29b: the closure blocked times after it had ended';
  end if;

  raise notice 'PASS 29: salon-wide closures black out their period only';
end
$$;

-- ---------------------------------------------------------------------------
-- 30. The security definer function widened exactly one door: an anonymous
--     visitor can ask what is free, and still cannot read a single booking.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  offered bigint;
  leaked  bigint;
begin
  perform set_config('request.jwt.claims', '', true);
  set local role anon;

  select count(*) into offered
  from available_slots(salon, test_day(7), 45, null);

  if offered = 0 then
    raise exception 'FAIL 30a: an anonymous visitor was offered no times at all';
  end if;

  select count(*) into leaked from bookings;
  if leaked <> 0 then
    raise exception 'FAIL 30b: anon read % booking rows through the open door', leaked;
  end if;
end
$$;
reset role;

do $$
begin
  raise notice 'PASS 30: anon may ask what is free, and still cannot read bookings';
end
$$;

-- ---------------------------------------------------------------------------
-- Owner-managed settings (the vendor portal's hours and booking interval).
-- These are written by the app as the signed-in owner, so the policies — not
-- the screen — are what stop one salon editing another's.
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- 31. An owner changes their own booking interval; the schema rejects a value
--     the booking screen could not step by.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  step  smallint;
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  update salons set slot_step_minutes = 15 where id = salon;

  select slot_step_minutes into step from salons where id = salon;
  if step <> 15 then
    raise exception 'FAIL 31a: the owner''s interval did not save, got %', step;
  end if;

  begin
    update salons set slot_step_minutes = 7 where id = salon;
    raise exception 'FAIL 31b: an interval outside the allowed set was accepted';
  exception
    when check_violation then null;
  end;

  update salons set slot_step_minutes = 30 where id = salon;
end
$$;
reset role;

do $$
begin
  raise notice 'PASS 31: an owner sets their own booking interval, within the allowed steps';
end
$$;

-- ---------------------------------------------------------------------------
-- 32. A different vendor cannot change that salon's interval. The update is
--     silently filtered rather than refused, which is how RLS narrows an
--     UPDATE — so the assertion is that the value did not move.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  step  smallint;
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"44444444-4444-4444-4444-444444444444"}',
    true
  );
  set local role authenticated;

  update salons set slot_step_minutes = 60 where id = salon;

  reset role;
  select slot_step_minutes into step from salons where id = salon;
  if step <> 30 then
    raise exception 'FAIL 32: another vendor changed a salon''s interval, now %', step;
  end if;

  raise notice 'PASS 32: one salon cannot change another salon''s booking interval';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 33. An owner edits their own opening hours, and closing a day removes the
--     row — which is exactly what available_slots() reads as "not open".
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  noura    uuid := 'dddddddd-0000-0000-0000-000000000002';
  day      date := test_day(7);
  dow      smallint := extract(dow from test_day(7))::smallint;
  earliest time;
  offered  bigint;
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  -- Open later than the seeded 10:00.
  delete from working_hours
    where salon_id = salon and day_of_week = dow and staff_id is null;
  insert into working_hours (salon_id, staff_id, day_of_week, opens_at, closes_at)
    values (salon, null, dow, time '13:00', time '20:00');

  reset role;
  select min((slot_at at time zone 'Asia/Riyadh')::time) into earliest
  from available_slots(salon, day, 45, noura);

  if earliest is distinct from time '13:00' then
    raise exception 'FAIL 33a: booking screen opened at %, expected the owner''s 13:00', earliest;
  end if;

  -- Now close the day entirely.
  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;
  delete from working_hours
    where salon_id = salon and day_of_week = dow and staff_id is null;

  reset role;
  select count(*) into offered from available_slots(salon, day, 45, noura);
  if offered <> 0 then
    raise exception 'FAIL 33b: a closed day still offered % times', offered;
  end if;

  -- Put the seeded hours back for anything that runs after this.
  insert into working_hours (salon_id, staff_id, day_of_week, opens_at, closes_at)
    values (salon, null, dow, time '10:00', time '23:00');

  raise notice 'PASS 33: an owner''s hours drive the booking screen, closures included';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 34. A vendor cannot write opening hours onto a salon they do not own —
--     the portal would otherwise be one mistaken salon id from editing
--     somebody else's week.
-- ---------------------------------------------------------------------------

do $$
declare
  other uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"44444444-4444-4444-4444-444444444444"}',
    true
  );
  set local role authenticated;

  begin
    insert into working_hours (salon_id, staff_id, day_of_week, opens_at, closes_at)
      values (other, null, 3, time '08:00', time '09:00');
    raise exception 'FAIL 34: a vendor wrote opening hours onto another salon';
  exception
    when insufficient_privilege then null;
  end;

  raise notice 'PASS 34: opening hours can only be written by the salon''s owner';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 35. The vendor portal's own read: an owner finds their salon by owner_id and
--     sees it even before it is published, along with their services and team.
-- ---------------------------------------------------------------------------

do $$
declare
  mine     uuid;
  services bigint;
  team     bigint;
begin
  -- Unpublish it: an owner still setting up must be able to manage their salon.
  update salons set is_published = false
  where id = 'aaaaaaaa-0000-0000-0000-000000000001';

  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  -- How the portal finds it since 0030, when owner_id left every SELECT grant.
  select id into mine from salons where id = my_salon_id();

  if mine is distinct from 'aaaaaaaa-0000-0000-0000-000000000001' then
    raise exception 'FAIL 35a: the owner could not find their own unpublished salon';
  end if;

  select count(*) into services from services where salon_id = mine and not is_archived;
  select count(*) into team     from staff    where salon_id = mine and not is_archived;

  if services = 0 or team = 0 then
    raise exception 'FAIL 35b: owner read % services and % staff on their own salon', services, team;
  end if;

  reset role;
  update salons set is_published = true
  where id = 'aaaaaaaa-0000-0000-0000-000000000001';

  raise notice 'PASS 35: an owner reads their own salon, services and team before publishing';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- Salon registration — the front door of the vendor side. Salons sign
-- themselves up, so these are the guarantees around that.
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- 36. Anyone signed in can register a salon, and it belongs to them. It is
--     created unverified and unpublished, so it is invisible to customers
--     until its commercial registration has been checked.
-- ---------------------------------------------------------------------------

do $$
declare
  newbie    uuid := '55555555-5555-5555-5555-555555555555';
  mine      uuid;
  published boolean;
  verified  boolean;
  visible   bigint;
begin
  insert into auth.users (id, phone) values (newbie, '+966500000005');

  perform set_config('request.jwt.claims', format('{"sub":"%s"}', newbie), true);
  set local role authenticated;

  insert into salons (owner_id, slug, name_en, name_ar, cr_number)
  values (newbie, 'new-salon-test', 'New Salon', 'صالون جديد', '1010999999')
  returning id into mine;

  select is_published, is_verified into published, verified
  from salons where id = mine;

  if published or verified then
    raise exception 'FAIL 36a: a newly registered salon was already live (published=%, verified=%)',
      published, verified;
  end if;

  -- The owner can see it straight away, which is what the portal depends on.
  if my_salon_id() is distinct from mine
     or not exists (select 1 from salons where id = mine) then
    raise exception 'FAIL 36b: the owner cannot see the salon they just registered';
  end if;

  reset role;
  -- An anonymous visitor carries no JWT, so the claim must go too — otherwise
  -- auth.uid() still names the owner and the policy rightly shows them their
  -- own unpublished salon.
  perform set_config('request.jwt.claims', '', true);
  set local role anon;
  select count(*) into visible from salons where id = mine;
  if visible <> 0 then
    raise exception 'FAIL 36c: an unverified salon was visible to the public';
  end if;

  raise notice 'PASS 36: a salon registers itself, owned and hidden until verified';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 37. Registration cannot be used to create a salon in someone else's name —
--     owner_id is checked against the signed-in user, not trusted from the app.
-- ---------------------------------------------------------------------------

do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"55555555-5555-5555-5555-555555555555"}',
    true
  );
  set local role authenticated;

  begin
    insert into salons (owner_id, slug, name_en, name_ar)
    values ('11111111-1111-1111-1111-111111111111', 'forged-salon', 'Forged', 'مزور');
    raise exception 'FAIL 37: a salon was registered in another user''s name';
  exception
    when insufficient_privilege then null;
  end;

  raise notice 'PASS 37: a salon can only be registered for the account doing it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 38. Verifying then publishing is what puts a salon in front of customers,
--     and the constraint refuses that order being skipped.
-- ---------------------------------------------------------------------------

do $$
declare
  mine    uuid;
  visible bigint;
begin
  select id into mine from salons where slug = 'new-salon-test';

  -- Publishing an unverified salon is refused outright.
  begin
    update salons set is_published = true where id = mine;
    raise exception 'FAIL 38a: an unverified salon was published';
  exception
    when check_violation then null;
  end;

  -- Verification is an admin act; the owner cannot self-verify into the
  -- catalogue. Done here as the table owner, which is what a human approving
  -- in the Supabase dashboard is doing.
  update salons set is_verified = true, is_published = true where id = mine;

  perform set_config('request.jwt.claims', '', true);
  set local role anon;
  select count(*) into visible from salons where id = mine;
  if visible <> 1 then
    raise exception 'FAIL 38b: a verified, published salon was still not visible to customers';
  end if;

  raise notice 'PASS 38: a salon reaches customers only after verification, then publishing';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- The owner's own catalogue. A salon that has just registered has no services
-- and no team, so these are the writes that make a real sign-up complete.
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- 39. An owner builds their menu and team, and the schema holds them to the
--     same bounds the form does.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  svc   uuid;
  team  uuid;
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  insert into services (salon_id, name_en, name_ar, duration_minutes, price_halalas)
  values (salon, 'Beard Trim', 'تهذيب لحية', 20, 6000)
  returning id into svc;

  insert into staff (salon_id, name_en, name_ar, role_en, role_ar, initials)
  values (salon, 'Omar K.', 'عمر ك.', 'Barber', 'حلاق', 'OK')
  returning id into team;

  if svc is null or team is null then
    raise exception 'FAIL 39a: an owner could not add a service or a team member';
  end if;

  -- A ten-second service and a 200% discount are refused by Postgres, not by
  -- the form alone.
  begin
    insert into services (salon_id, name_en, name_ar, duration_minutes, price_halalas)
    values (salon, 'Too short', 'قصير جداً', 1, 1000);
    raise exception 'FAIL 39b: a service shorter than the schema allows was accepted';
  exception
    when check_violation then null;
  end;

  begin
    insert into services (salon_id, name_en, name_ar, duration_minutes, price_halalas, discount_percent)
    values (salon, 'Silly discount', 'خصم غريب', 30, 1000, 200);
    raise exception 'FAIL 39c: a discount over 100%% was accepted';
  exception
    when check_violation then null;
  end;

  raise notice 'PASS 39: an owner builds their own menu and team, within the schema''s bounds';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 40. Removing a service archives it. This is the guarantee that matters: a
--     booking made at yesterday's price must still read correctly after the
--     salon takes the service off its menu.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  svc      uuid;
  booking  uuid;
  archived boolean;
  snapshot text;
  price    integer;
  offered  bigint;
begin
  select id into svc from services where salon_id = salon and name_en = 'Beard Trim';

  -- A customer books it at today's price.
  insert into bookings (
    id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    gen_random_uuid(), 'SL-ARCHIVE1', '11111111-1111-1111-1111-111111111111',
    salon, null,
    ((test_day(9)) + time '15:00') at time zone 'Asia/Riyadh',
    ((test_day(9)) + time '15:20') at time zone 'Asia/Riyadh',
    'confirmed', 6000, 6900
  ) returning id into booking;

  insert into booking_items (
    booking_id, service_id, name_en, name_ar, duration_minutes, unit_price_halalas
  ) values (booking, svc, 'Beard Trim', 'تهذيب لحية', 20, 6000);

  -- The owner takes it off the menu.
  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;
  update services set is_archived = true, is_active = false where id = svc;
  reset role;

  select is_archived into archived from services where id = svc;
  if not archived then
    raise exception 'FAIL 40a: removing a service did not archive it';
  end if;

  -- The row survives, so the booking still points at something.
  if not exists (select 1 from services where id = svc) then
    raise exception 'FAIL 40b: the service row was destroyed, orphaning a booking';
  end if;

  select name_en, unit_price_halalas into snapshot, price
  from booking_items where booking_id = booking;

  if snapshot <> 'Beard Trim' or price <> 6000 then
    raise exception 'FAIL 40c: the booking lost its snapshot, got % at %', snapshot, price;
  end if;

  -- And customers are no longer offered it.
  perform set_config('request.jwt.claims', '', true);
  set local role anon;
  select count(*) into offered from services where id = svc;
  if offered <> 0 then
    raise exception 'FAIL 40d: an archived service was still offered to customers';
  end if;

  raise notice 'PASS 40: removing a service archives it, and past bookings keep their prices';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 41. The Live / Hidden switch takes a service out of the customer catalogue
--     without archiving it, and the owner still sees it either way.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  svc     uuid := 'cccccccc-0000-0000-0000-000000000001';
  public_count bigint;
  owner_count  bigint;
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;
  update services set is_active = false where id = svc;

  select count(*) into owner_count from services where id = svc;
  if owner_count <> 1 then
    raise exception 'FAIL 41a: an owner lost sight of their own hidden service';
  end if;

  reset role;
  perform set_config('request.jwt.claims', '', true);
  set local role anon;
  select count(*) into public_count from services where id = svc;
  if public_count <> 0 then
    raise exception 'FAIL 41b: a hidden service was still shown to customers';
  end if;

  reset role;
  update services set is_active = true where id = svc;

  raise notice 'PASS 41: hiding a service removes it from the catalogue, not from the salon';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 42. One salon cannot add a service or a team member to another's.
-- ---------------------------------------------------------------------------

do $$
declare
  other uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"44444444-4444-4444-4444-444444444444"}',
    true
  );
  set local role authenticated;

  begin
    insert into services (salon_id, name_en, name_ar, duration_minutes, price_halalas)
    values (other, 'Sneaked in', 'مُدرج', 30, 1000);
    raise exception 'FAIL 42a: a vendor added a service to another salon';
  exception
    when insufficient_privilege then null;
  end;

  begin
    insert into staff (salon_id, name_en, name_ar, initials)
    values (other, 'Sneaked in', 'مُدرج', 'SI');
    raise exception 'FAIL 42b: a vendor added a team member to another salon';
  exception
    when insufficient_privilege then null;
  end;

  raise notice 'PASS 42: a salon''s menu and team can only be changed by its owner';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- The business profile, and the line between editing a salon and approving it.
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- 43. An owner maintains their own business details — the typo they made at
--     registration should not need a database administrator to fix.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  area  text;
  cr    text;
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  update salons
  set area_en = 'Al Malaz', area_ar = 'الملز', cr_number = '1010123456',
      phone = '+966500000003'
  where id = salon;

  reset role;
  select area_en, cr_number into area, cr from salons where id = salon;

  if area <> 'Al Malaz' or cr <> '1010123456' then
    raise exception 'FAIL 43: an owner could not correct their own details, got % / %', area, cr;
  end if;

  raise notice 'PASS 43: an owner maintains their own business details';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 44. A salon cannot approve itself.
--
--     salons_update_own lets an owner write their own row, and 0002's blanket
--     UPDATE grant once covered every column — so an owner could set
--     is_verified and is_published together and walk straight into the
--     catalogue. published_salons_are_verified constrains the *order* of those
--     flags, not who may set them, so it did not help. 0004 revokes the
--     privilege at the column level, which is the only place this can be said.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  verified boolean;
begin
  update salons set is_verified = false, is_published = false where id = salon;

  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  begin
    update salons set is_verified = true where id = salon;
    raise exception 'FAIL 44a: an owner verified their own salon';
  exception
    when insufficient_privilege then null;
  end;

  begin
    update salons set is_published = true where id = salon;
    raise exception 'FAIL 44b: an owner published their own salon';
  exception
    when insufficient_privilege then null;
  end;

  -- Both at once was the actual bypass: it satisfies the constraint.
  begin
    update salons set is_verified = true, is_published = true where id = salon;
    raise exception 'FAIL 44c: an owner approved and published in one statement';
  exception
    when insufficient_privilege then null;
  end;

  -- Editing everything else still works, so the block is narrow.
  update salons set name_en = 'Maison Noir' where id = salon;

  reset role;
  select is_verified into verified from salons where id = salon;
  if verified then
    raise exception 'FAIL 44d: the salon ended up verified anyway';
  end if;

  -- An admin, connecting as the table owner the way the dashboard does, still can.
  update salons set is_verified = true, is_published = true where id = salon;

  raise notice 'PASS 44: a salon cannot approve itself; only an admin can';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 45. An owner reads their own day, with the customer's name on it.
--
--     bookings_select already lets them read the appointments. The name is the
--     part that needs salon_day(): profiles_select_own hides every profile but
--     the viewer's own, so without this the calendar would show appointments
--     belonging to nobody.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  row_count integer;
  got record;
begin
  -- A named appointment and an unassigned one, on the same salon-day.
  update profiles set full_name = 'Huda A.'
    where id = '11111111-1111-1111-1111-111111111111';

  delete from bookings where salon_id = salon;

  insert into bookings (
    id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    'eeeeeeee-0000-0000-0000-000000000045', 'SL-D001',
    '11111111-1111-1111-1111-111111111111', salon,
    'dddddddd-0000-0000-0000-000000000001',
    '2026-09-10 10:00+03', '2026-09-10 10:45+03', 'confirmed', 12000, 13800
  );

  insert into booking_items (
    booking_id, service_id, name_en, name_ar, duration_minutes, unit_price_halalas
  ) values (
    'eeeeeeee-0000-0000-0000-000000000045',
    'cccccccc-0000-0000-0000-000000000001',
    'Signature Haircut', 'قص شعر', 45, 15000
  );

  -- Customer B has never filled in a name, and asked for "any professional".
  insert into bookings (
    reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    'SL-D002', '22222222-2222-2222-2222-222222222222', salon, null,
    '2026-09-10 12:00+03', '2026-09-10 13:00+03', 'pending', 20000, 23000
  );

  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  select count(*) into row_count
    from salon_day(salon, date '2026-09-10');
  if row_count <> 2 then
    raise exception 'FAIL 45a: expected both appointments, got %', row_count;
  end if;

  select * into got
    from salon_day(salon, date '2026-09-10')
    where reference = 'SL-D001';

  if got.customer_name is distinct from 'Huda A.' then
    raise exception 'FAIL 45b: the customer name did not reach the owner (%)',
      got.customer_name;
  end if;
  if got.staff_name_en is distinct from 'Layla A.' then
    raise exception 'FAIL 45c: the staff name is wrong (%)', got.staff_name_en;
  end if;
  if got.services_en <> array['Signature Haircut'] then
    raise exception 'FAIL 45d: the snapshotted service names are wrong (%)',
      got.services_en;
  end if;

  -- A blank name comes back null rather than as an empty string, so the screen
  -- can fall back to the reference instead of rendering a gap.
  select * into got
    from salon_day(salon, date '2026-09-10')
    where reference = 'SL-D002';
  if got.customer_name is not null then
    raise exception 'FAIL 45e: a blank name should be null, got %', got.customer_name;
  end if;
  -- "Any professional": nobody is assigned, and no name is invented.
  if got.staff_name_en is not null then
    raise exception 'FAIL 45f: an unassigned booking named a staff member';
  end if;
  -- A booking with no items still returns a row, with an empty list.
  if got.services_en <> '{}'::text[] then
    raise exception 'FAIL 45g: expected no services, got %', got.services_en;
  end if;

  reset role;
  raise notice 'PASS 45: an owner reads their own day, with the customer name on it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 46. Nobody else may call it.
--
--     security definer bypasses row-level security, so the guard inside the
--     function is the whole boundary. If it were dropped, any signed-in
--     account could read any salon's diary and its customers' names — this is
--     the assertion that would catch it.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
begin
  -- The other salon's owner.
  perform set_config(
    'request.jwt.claims',
    '{"sub":"44444444-4444-4444-4444-444444444444"}',
    true
  );
  set local role authenticated;

  begin
    perform * from salon_day(salon, date '2026-09-10');
    raise exception 'FAIL 46a: a rival salon read this salon''s day';
  exception
    when insufficient_privilege then null;
  end;

  begin
    perform * from salon_stats(salon, date '2026-09-10');
    raise exception 'FAIL 46b: a rival salon read this salon''s figures';
  exception
    when insufficient_privilege then null;
  end;

  begin
    perform * from salon_reviews(salon);
    raise exception 'FAIL 46c: a rival salon read this salon''s reviews';
  exception
    when insufficient_privilege then null;
  end;

  -- And the customer whose booking it is — they may read their own booking,
  -- but not the salon's diary of everyone else's.
  perform set_config(
    'request.jwt.claims',
    '{"sub":"11111111-1111-1111-1111-111111111111"}',
    true
  );
  begin
    perform * from salon_day(salon, date '2026-09-10');
    raise exception 'FAIL 46d: a customer read the salon''s whole day';
  exception
    when insufficient_privilege then null;
  end;

  reset role;
  raise notice 'PASS 46: the owner''s day, figures and reviews are for that owner alone';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 47. An anonymous visitor cannot call these at all.
--
--     available_slots() is granted to anon on purpose — browsing is ungated.
--     These three are not, and the grant is the only thing separating them.
-- ---------------------------------------------------------------------------

do $$
begin
  set local role anon;
  begin
    perform * from salon_day('aaaaaaaa-0000-0000-0000-000000000001', date '2026-09-10');
    raise exception 'FAIL 47: an anonymous visitor read a salon''s day';
  exception
    when insufficient_privilege then null;
  end;
  reset role;
  raise notice 'PASS 47: the vendor functions are closed to anonymous visitors';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 48. Cancelled bookings stay on the calendar but leave the figures.
--
--     A salon needs to see that somebody dropped out — that is why the row is
--     kept at all — but a cancellation is not a booking taken, is not money
--     agreed, and does not occupy a chair.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  stats record;
  listed integer;
begin
  update bookings set status = 'cancelled', cancelled_at = now()
    where reference = 'SL-D002';

  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  select count(*) into listed from salon_day(salon, date '2026-09-10');
  if listed <> 2 then
    raise exception 'FAIL 48a: the cancelled appointment vanished from the day';
  end if;

  select * into stats from salon_stats(salon, date '2026-09-10');
  if stats.bookings_today <> 1 then
    raise exception 'FAIL 48b: the cancelled booking was counted (%)',
      stats.bookings_today;
  end if;
  if stats.booked_halalas <> 13800 then
    raise exception 'FAIL 48c: the cancelled booking was still valued (%)',
      stats.booked_halalas;
  end if;

  reset role;
  raise notice 'PASS 48: a cancellation stays on the calendar and leaves the figures';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 49. Occupancy is null on a day the salon does not open.
--
--     Dividing by a zero-length day would otherwise report 0% — which reads
--     as "open and empty" when the truth is "closed". The screen says
--     different things, so the function must distinguish them.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  stats record;
begin
  delete from working_hours where salon_id = salon;
  -- 2026-09-10 is a Thursday (dow 4). Ten open hours.
  insert into working_hours (salon_id, day_of_week, opens_at, closes_at)
  values (salon, 4, '10:00', '20:00');

  -- Earlier assertions hired their own staff into this salon. Occupancy is a
  -- fraction of the chairs available, so pin it to the one chair this check
  -- reasons about rather than letting an unrelated fixture move the answer.
  update staff set is_archived = true
    where salon_id = salon
      and id <> 'dddddddd-0000-0000-0000-000000000001';

  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  select * into stats from salon_stats(salon, date '2026-09-10');
  if not stats.is_open then
    raise exception 'FAIL 49a: the salon should be open on the Thursday';
  end if;
  -- 45 minutes booked out of 600 available = 8%.
  if stats.occupancy_percent <> 8 then
    raise exception 'FAIL 49b: occupancy should be 8%%, got %',
      stats.occupancy_percent;
  end if;

  -- The Friday has no hours at all.
  select * into stats from salon_stats(salon, date '2026-09-11');
  if stats.is_open then
    raise exception 'FAIL 49c: the salon should be closed on the Friday';
  end if;
  if stats.occupancy_percent is not null then
    raise exception 'FAIL 49d: a closed day reported %%% occupancy',
      stats.occupancy_percent;
  end if;

  reset role;
  raise notice 'PASS 49: occupancy is a real fraction of the open day, or nothing';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 50. Yesterday's count is the comparison the dashboard shows.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  stats record;
begin
  insert into bookings (
    reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    'SL-D003', '22222222-2222-2222-2222-222222222222', salon,
    'dddddddd-0000-0000-0000-000000000001',
    '2026-09-09 10:00+03', '2026-09-09 11:00+03', 'confirmed', 20000, 23000
  );

  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  select * into stats from salon_stats(salon, date '2026-09-10');
  if stats.bookings_yesterday <> 1 then
    raise exception 'FAIL 50: yesterday''s count is wrong (%)',
      stats.bookings_yesterday;
  end if;

  reset role;
  raise notice 'PASS 50: the dashboard compares against the day before';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 51. A salon reads its own reviews, unpublished ones included, with names.
--
--     Hiding a complaint from the business it is about helps nobody, so
--     is_published is returned rather than filtered on.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  listed integer;
  got record;
begin
  -- A review must belong to a completed booking of the reviewer's own.
  update bookings set status = 'completed'
    where reference = 'SL-D001';

  insert into reviews (booking_id, salon_id, customer_id, rating, body, is_published)
  values (
    'eeeeeeee-0000-0000-0000-000000000045', salon,
    '11111111-1111-1111-1111-111111111111', 4.5, 'Lovely cut.', false
  );

  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  select count(*) into listed from salon_reviews(salon);
  if listed <> 1 then
    raise exception 'FAIL 51a: expected the unpublished review, got % rows', listed;
  end if;

  select * into got from salon_reviews(salon);
  if got.customer_name is distinct from 'Huda A.' then
    raise exception 'FAIL 51b: the reviewer''s name did not reach the owner (%)',
      got.customer_name;
  end if;
  if got.is_published then
    raise exception 'FAIL 51c: the review should still be unpublished';
  end if;

  reset role;
  raise notice 'PASS 51: a salon reads its own reviews, unpublished ones included';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 52. The dashboard's rating tile agrees with the customer's salon card.
--
--     salon_ratings has no row at all for a salon nobody has reviewed, so the
--     figure is null and the tile says "New" — never 0.0, which would read as
--     a terrible salon rather than a new one.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  fresh uuid := 'bbbbbbbb-0000-0000-0000-000000000002';
  stats record;
begin
  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  -- The only review on this salon is still unpublished, so the public view
  -- excludes it and the owner's tile must agree.
  select * into stats from salon_stats(salon, date '2026-09-10');
  if stats.rating is not null or coalesce(stats.review_count, 0) <> 0 then
    raise exception 'FAIL 52a: an unpublished review reached the rating (%, %)',
      stats.rating, stats.review_count;
  end if;

  reset role;
  update reviews set is_published = true where salon_id = salon;

  perform set_config(
    'request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}',
    true
  );
  set local role authenticated;

  select * into stats from salon_stats(salon, date '2026-09-10');
  if stats.rating <> 4.5 or stats.review_count <> 1 then
    raise exception 'FAIL 52b: the published review is not on the tile (%, %)',
      stats.rating, stats.review_count;
  end if;

  reset role;

  -- And a salon nobody has reviewed reports nothing rather than zero.
  perform set_config(
    'request.jwt.claims',
    '{"sub":"44444444-4444-4444-4444-444444444444"}',
    true
  );
  set local role authenticated;

  select * into stats from salon_stats(fresh, date '2026-09-10');
  if stats.rating is not null then
    raise exception 'FAIL 52c: an unreviewed salon reported a rating of %',
      stats.rating;
  end if;

  reset role;
  raise notice 'PASS 52: the rating tile reads the same view the customer does';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 53. A customer cannot make themselves an administrator.
--
--     This is the one that mattered. is_admin() reads profiles.role, and
--     profiles_update_own lets you write your own row — so before 0006 the
--     blanket column grant meant one statement turned any customer into an
--     admin, and admin unlocks reading every profile, every booking at every
--     salon, and every unpublished salon. Confirmed by doing it before the fix.
-- ---------------------------------------------------------------------------

do $$
declare
  attacker uuid := '11111111-1111-1111-1111-111111111111';
  role_now user_role;
begin
  perform set_config('request.jwt.claims',
    format('{"sub":"%s"}', attacker), true);
  set local role authenticated;

  begin
    update profiles set role = 'admin' where id = attacker;
    raise exception 'FAIL 53a: a customer promoted themselves to admin';
  exception
    when insufficient_privilege then null;
  end;

  -- Nor by writing every column at once, which is how the salons equivalent
  -- was bypassed before 0004.
  begin
    update profiles set full_name = 'Huda A.', role = 'admin' where id = attacker;
    raise exception 'FAIL 53b: role slipped through alongside a legitimate column';
  exception
    when insufficient_privilege then null;
  end;

  -- ...and not on somebody else's row either, though the policy already said so.
  begin
    update profiles set role = 'admin'
      where id = '22222222-2222-2222-2222-222222222222';
    raise exception 'FAIL 53c: a customer promoted another account';
  exception
    when insufficient_privilege then null;
  end;

  reset role;
  select role into role_now from profiles where id = attacker;
  if role_now <> 'customer' then
    raise exception 'FAIL 53d: the account ended up % anyway', role_now;
  end if;

  raise notice 'PASS 53: a customer cannot make themselves an administrator';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 54. ...while still being able to edit what is genuinely theirs.
--
--     A fix that stopped people setting their own name or language would be no
--     fix at all: those are the only two profile columns the app writes.
-- ---------------------------------------------------------------------------

do $$
declare
  me uuid := '11111111-1111-1111-1111-111111111111';
  got record;
begin
  perform set_config('request.jwt.claims', format('{"sub":"%s"}', me), true);
  set local role authenticated;

  update profiles set full_name = 'Huda Al-Otaibi' where id = me;
  update profiles set locale = 'ar' where id = me;
  update profiles set phone = '+966500000001', allow_whatsapp = false where id = me;

  select full_name, locale, allow_whatsapp into got from profiles where id = me;
  if got.full_name <> 'Huda Al-Otaibi' or got.locale <> 'ar' or got.allow_whatsapp then
    raise exception 'FAIL 54: the account could not edit its own details';
  end if;

  reset role;
  raise notice 'PASS 54: an account still edits its own name, language and contact preferences';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 55. A salon cannot rewrite the reviews written about it.
--
--     reviews_update lets the customer and the salon owner touch the row, but
--     they own different columns of it and a grant cannot draw that line — so
--     0006 revokes UPDATE on the table outright and grants nothing back.
--     Before it, an owner turned a 1.0 "Terrible" into a 5.0 rave, still in the
--     customer's name, and salon_ratings averaged the result.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  got record;
begin
  -- Assertion 51 left one review on this salon; make its content known.
  update reviews set rating = 1.0, body = 'Terrible. Rude staff and dirty tools.'
    where salon_id = salon;

  perform set_config('request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}', true);
  set local role authenticated;

  begin
    update reviews set rating = 5.0, body = 'Wonderful!' where salon_id = salon;
    raise exception 'FAIL 55a: the salon rewrote a review of itself';
  exception
    when insufficient_privilege then null;
  end;

  -- Replying is not built yet, and until it is a function it is closed too.
  begin
    update reviews set reply = 'Thanks!' where salon_id = salon;
    raise exception 'FAIL 55b: the salon wrote a reply through a raw update';
  exception
    when insufficient_privilege then null;
  end;

  -- Hiding an unflattering review is the other half of the same abuse.
  begin
    update reviews set is_published = false where salon_id = salon;
    raise exception 'FAIL 55c: the salon buried a review';
  exception
    when insufficient_privilege then null;
  end;

  reset role;
  select rating, body into got from reviews where salon_id = salon;
  if got.rating <> 1.0 or got.body <> 'Terrible. Rude staff and dirty tools.' then
    raise exception 'FAIL 55d: the review was altered anyway (% / %)', got.rating, got.body;
  end if;

  raise notice 'PASS 55: a salon cannot rewrite, bury or reply to reviews by raw update';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 56. Nobody on a booking can rewrite what it cost.
--
--     Before 0006 the customer zeroed their own subtotal and total, and the
--     owner set paid_at on a booking nobody had paid for. Today that corrupts
--     the vendor dashboard, which sums total_halalas; the day money moves it is
--     a payment bypass.
--
--     Note what this does NOT cover: the price is still stated by the client
--     when the booking is first created. Only computing it in Postgres closes
--     that — see the comment in 0006 and create_booking() on the roadmap.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  customer uuid := '22222222-2222-2222-2222-222222222222';
  owner    uuid := '33333333-3333-3333-3333-333333333333';
  booking  uuid;
  got      record;
begin
  insert into bookings (
    reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    'SL-MONEY', customer, salon, 'dddddddd-0000-0000-0000-000000000001',
    '2026-10-01 10:00+03', '2026-10-01 11:00+03', 'confirmed', 50000, 57500
  ) returning id into booking;

  perform set_config('request.jwt.claims', format('{"sub":"%s"}', customer), true);
  set local role authenticated;

  begin
    update bookings set total_halalas = 0, subtotal_halalas = 0 where id = booking;
    raise exception 'FAIL 56a: the customer rewrote what they owe';
  exception
    when insufficient_privilege then null;
  end;

  begin
    update bookings set paid_at = now() where id = booking;
    raise exception 'FAIL 56b: the customer marked their own booking paid';
  exception
    when insufficient_privilege then null;
  end;

  -- Moving one by hand is refused since 0015. It was granted in 0006 because
  -- rescheduling was an UPDATE from the browser; 0008 made it a function and
  -- the grant outlived its use, which let a customer stretch a booking across
  -- a whole day and hold the chair. reschedule_booking() is the way now, and
  -- assertion 68 covers that it still works.
  begin
    update bookings set ends_at = '2026-10-01 22:00+03' where id = booking;
    raise exception 'FAIL 56h: the customer stretched their booking to hold the chair';
  exception
    when insufficient_privilege then null;
  end;

  begin
    update bookings set staff_id = 'dddddddd-0000-0000-0000-000000000001' where id = booking;
    raise exception 'FAIL 56i: the customer chose the chair their booking occupies';
  exception
    when insufficient_privilege then null;
  end;

  -- Calling it off must still work: it is the one booking update the app still
  -- makes directly.
  update bookings set status = 'cancelled', cancelled_at = now() where id = booking;

  reset role;

  perform set_config('request.jwt.claims', format('{"sub":"%s"}', owner), true);
  set local role authenticated;

  begin
    update bookings set paid_at = now() where id = booking;
    raise exception 'FAIL 56c: the salon marked an unpaid booking paid';
  exception
    when insufficient_privilege then null;
  end;

  begin
    update bookings set total_halalas = 99999 where id = booking;
    raise exception 'FAIL 56d: the salon inflated a booking after the fact';
  exception
    when insufficient_privilege then null;
  end;

  reset role;
  select subtotal_halalas, total_halalas, paid_at, status, starts_at, ends_at
    into got from bookings where id = booking;
  if got.ends_at <> '2026-10-01 11:00+03'::timestamptz then
    raise exception 'FAIL 56j: the booking ended up longer than it was made (%)', got.ends_at;
  end if;
  if got.subtotal_halalas <> 50000 or got.total_halalas <> 57500 then
    raise exception 'FAIL 56e: the price changed anyway (% / %)',
      got.subtotal_halalas, got.total_halalas;
  end if;
  if got.paid_at is not null then
    raise exception 'FAIL 56f: the booking ended up marked paid';
  end if;
  if got.status <> 'cancelled' then
    raise exception 'FAIL 56g: the customer could no longer cancel';
  end if;

  raise notice 'PASS 56: a booking''s money, hours and chair are all fixed once made; cancelling still works';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 57. A customer cannot mark their own booking completed.
--
--     reviews_insert_after_visit decides who has earned the right to review by
--     reading `status = 'completed'`. A customer who can set that reviews a
--     salon they never visited — guarantee 5 failing quietly. A grant can
--     restrict which column you write, not which value, so this is a trigger.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  customer uuid := '22222222-2222-2222-2222-222222222222';
  owner    uuid := '33333333-3333-3333-3333-333333333333';
  booking  uuid;
  final    booking_status;
begin
  insert into bookings (
    reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
    subtotal_halalas, total_halalas
  ) values (
    'SL-STATUS', customer, salon, 'dddddddd-0000-0000-0000-000000000001',
    '2026-10-02 10:00+03', '2026-10-02 11:00+03', 'confirmed', 50000, 57500
  ) returning id into booking;

  perform set_config('request.jwt.claims', format('{"sub":"%s"}', customer), true);
  set local role authenticated;

  begin
    update bookings set status = 'completed' where id = booking;
    raise exception 'FAIL 57a: a customer marked their own booking completed';
  exception
    when insufficient_privilege then null;
  end;

  -- Nor any other part of the salon's lifecycle.
  begin
    update bookings set status = 'no_show' where id = booking;
    raise exception 'FAIL 57b: a customer marked their own booking a no-show';
  exception
    when insufficient_privilege then null;
  end;

  -- Cancelling is theirs, and still works.
  update bookings set status = 'cancelled' where id = booking;

  -- But not un-cancelling: the record of what happened is not theirs to redo.
  begin
    update bookings set status = 'confirmed' where id = booking;
    raise exception 'FAIL 57c: a customer reinstated a cancelled booking';
  exception
    when insufficient_privilege then null;
  end;

  reset role;

  -- The salon runs the appointment, so the lifecycle is theirs.
  perform set_config('request.jwt.claims', format('{"sub":"%s"}', owner), true);
  set local role authenticated;
  update bookings set status = 'confirmed'   where id = booking;
  update bookings set status = 'in_progress' where id = booking;
  update bookings set status = 'completed'   where id = booking;
  reset role;

  select status into final from bookings where id = booking;
  if final <> 'completed' then
    raise exception 'FAIL 57d: the salon could not run its own appointment (%)', final;
  end if;

  raise notice 'PASS 57: only the salon may complete a booking; the customer may only cancel';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 58. An admin is still not locked out.
--
--     0004 deliberately left the Supabase dashboard working, because approving
--     a salon has to happen somewhere. The status trigger keeps that door open
--     the same way: no JWT means service_role, and it passes straight through.
-- ---------------------------------------------------------------------------

do $$
declare
  booking uuid;
  final   booking_status;
begin
  select id into booking from bookings where reference = 'SL-STATUS';

  -- No request.jwt.claims set: this is how the dashboard connects.
  perform set_config('request.jwt.claims', '', true);
  update bookings set status = 'no_show' where id = booking;

  select status into final from bookings where id = booking;
  if final <> 'no_show' then
    raise exception 'FAIL 58: an admin could not correct a status (%)', final;
  end if;

  raise notice 'PASS 58: the dashboard can still correct a booking';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 59. A salon answers a review of itself, and touches nothing else.
--
--     0006 left reviews with no UPDATE privilege at all, so replying can only
--     happen through reply_to_review(). The function is security definer, which
--     means its own guard is the entire boundary — the same shape as the 0005
--     functions, and asserted the same way.
-- ---------------------------------------------------------------------------

do $$
declare
  salon  uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  review uuid;
  got    record;
begin
  select id into review from reviews where salon_id = salon;

  perform set_config('request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}', true);
  set local role authenticated;

  perform reply_to_review(review, '  We are sorry, and we have retrained the team.  ');

  reset role;
  select rating, body, reply, replied_at into got from reviews where id = review;

  if got.reply <> 'We are sorry, and we have retrained the team.' then
    raise exception 'FAIL 59a: the reply was not stored (%)', got.reply;
  end if;
  if got.replied_at is null then
    raise exception 'FAIL 59b: a reply was stored without a timestamp';
  end if;

  -- 55 set these; the function must not have been able to reach them.
  if got.rating <> 1.0 or got.body <> 'Terrible. Rude staff and dirty tools.' then
    raise exception 'FAIL 59c: replying altered the customer''s own words (% / %)',
      got.rating, got.body;
  end if;

  -- Clearing the reply clears the timestamp, so the two cannot disagree.
  perform set_config('request.jwt.claims',
    '{"sub":"33333333-3333-3333-3333-333333333333"}', true);
  set local role authenticated;
  perform reply_to_review(review, '');
  reset role;

  select reply, replied_at into got from reviews where id = review;
  if got.reply <> '' or got.replied_at is not null then
    raise exception 'FAIL 59d: clearing the reply left a timestamp behind';
  end if;

  raise notice 'PASS 59: a salon answers a review of itself, and can change nothing else about it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 60. Nobody else may answer it.
--
--     If the guard inside the function were dropped, any signed-in account
--     could put words in any salon's mouth. This is the assertion that catches
--     that.
-- ---------------------------------------------------------------------------

do $$
declare
  salon  uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  review uuid;
begin
  select id into review from reviews where salon_id = salon;

  -- The rival salon.
  perform set_config('request.jwt.claims',
    '{"sub":"44444444-4444-4444-4444-444444444444"}', true);
  set local role authenticated;
  begin
    perform reply_to_review(review, 'Their tools really are dirty.');
    raise exception 'FAIL 60a: a rival salon replied to this salon''s review';
  exception
    when insufficient_privilege then null;
  end;

  -- The customer who wrote it. Editing their own review is a different job and
  -- is not this function.
  perform set_config('request.jwt.claims',
    '{"sub":"11111111-1111-1111-1111-111111111111"}', true);
  begin
    perform reply_to_review(review, 'Actually it was fine.');
    raise exception 'FAIL 60b: the customer wrote the salon''s reply';
  exception
    when insufficient_privilege then null;
  end;

  -- A review that does not exist answers exactly like one that is not yours,
  -- so the function cannot be used to find out which reviews are real.
  begin
    perform reply_to_review('00000000-0000-0000-0000-000000000000', 'hello');
    raise exception 'FAIL 60c: a missing review answered differently';
  exception
    when insufficient_privilege then null;
  end;

  reset role;
  raise notice 'PASS 60: only the salon a review is about may answer it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 61. The salon runs the appointment; reassigning cannot double-book.
--
--     Phase 1 lets an owner confirm, complete, cancel, no-show and reassign
--     from the calendar. The status half is 0006's trigger (57); this is the
--     other half — moving an appointment to a staff member who is already busy
--     must be refused by the exclusion constraint rather than quietly accepted.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  owner    uuid := '33333333-3333-3333-3333-333333333333';
  layla    uuid := 'dddddddd-0000-0000-0000-000000000001';
  omar     uuid;
  first_b  uuid;
  second_b uuid;
  final    booking_status;
begin
  insert into staff (salon_id, name_en, name_ar, initials)
  values (salon, 'Omar K.', 'عمر ك.', 'OK') returning id into omar;

  -- Two appointments at the same time, on different people.
  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-REA1', '11111111-1111-1111-1111-111111111111', salon, layla,
          '2026-11-01 10:00+03', '2026-11-01 11:00+03', 'confirmed', 10000, 11500)
  returning id into first_b;

  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-REA2', '22222222-2222-2222-2222-222222222222', salon, omar,
          '2026-11-01 10:00+03', '2026-11-01 11:00+03', 'confirmed', 10000, 11500)
  returning id into second_b;

  perform set_config('request.jwt.claims', format('{"sub":"%s"}', owner), true);
  set local role authenticated;

  -- Reassigning goes through the function since 0015: the column itself is no
  -- longer writable, because the same grant let a *customer* move their booking
  -- onto another salon's stylist.
  begin
    update bookings set staff_id = layla where id = second_b;
    raise exception 'FAIL 61a: the chair is still writable by hand';
  exception
    when insufficient_privilege then null;
  end;

  -- Moving the second onto Layla would put her in two chairs at once.
  begin
    perform reassign_appointment(second_b, layla);
    raise exception 'FAIL 61b: reassigning double-booked a staff member';
  exception
    when exclusion_violation then null;
  end;

  -- Freeing the slot first makes the same move legitimate.
  update bookings set status = 'cancelled', cancelled_at = now() where id = first_b;
  perform reassign_appointment(second_b, layla);

  -- And the salon may run the appointment through to the end.
  update bookings set status = 'in_progress' where id = second_b;
  update bookings set status = 'completed'   where id = second_b;

  reset role;
  select status into final from bookings where id = second_b;
  if final <> 'completed' then
    raise exception 'FAIL 61c: the salon could not complete its own appointment (%)', final;
  end if;

  raise notice 'PASS 61: a salon runs its own appointments, and reassigning cannot double-book';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- create_booking() and reschedule_booking() (0008).
--
-- Assertion 49 cut this salon back to one weekday to test a closed day, and
-- create_booking() refuses a time the salon is not open for — so the week goes
-- back before any of these run.
-- ---------------------------------------------------------------------------

delete from working_hours where salon_id = 'aaaaaaaa-0000-0000-0000-000000000001';
insert into working_hours (salon_id, day_of_week, opens_at, closes_at)
select 'aaaaaaaa-0000-0000-0000-000000000001', d, time '10:00', time '23:00'
from generate_series(0, 6) d where d <> 5;
insert into working_hours (salon_id, day_of_week, opens_at, closes_at)
values ('aaaaaaaa-0000-0000-0000-000000000001', 5, time '14:00', time '23:00');

-- Assertion 49 also archived the rest of the team to pin occupancy to one
-- chair. Two are needed here, so "any professional" has somewhere to go.
update staff set is_active = true, is_archived = false
where id in ('dddddddd-0000-0000-0000-000000000001',
             'dddddddd-0000-0000-0000-000000000002');

-- ---------------------------------------------------------------------------
-- 62. Two people cannot both take the last chair through "any professional".
--
--     THE race this whole migration exists for, open since 0001. With staff_id
--     null the exclusion constraint has nobody to compare against, so both
--     bookings were written and the salon was oversold. create_booking()
--     assigns a chair before inserting, which is what brings the constraint to
--     bear — and when the chairs run out there is simply nobody to assign.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  day      date := test_day(210);
  at_time  timestamptz := (day + time '15:00') at time zone 'Asia/Riyadh';
  taken    integer;
  who      uuid[];
begin
  -- Exactly two people can work, so the third booking has nowhere to go.
  update staff set is_active = false, is_archived = true
   where salon_id = salon
     and id not in ('dddddddd-0000-0000-0000-000000000001',
                    'dddddddd-0000-0000-0000-000000000002');

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  perform create_booking(salon, null, array[service]::uuid[], at_time, 'cash');
  reset role;

  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  perform create_booking(salon, null, array[service]::uuid[], at_time, 'cash');
  reset role;

  -- Both fitted, on different people.
  select count(*), array_agg(distinct staff_id) into taken, who
  from bookings
  where salon_id = salon and starts_at = at_time
    and status in ('pending', 'confirmed', 'in_progress');

  if taken <> 2 then
    raise exception 'FAIL 62a: expected two bookings to fit, got %', taken;
  end if;
  if array_length(who, 1) <> 2 or who @> array[null]::uuid[] then
    raise exception 'FAIL 62b: they were not given different staff (%)', who;
  end if;

  -- The third has nobody left, and must be refused rather than oversold.
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  begin
    perform create_booking(salon, null, array[service]::uuid[], at_time, 'cash');
    raise exception 'FAIL 62c: a third booking was accepted with no chair free';
  exception
    when sqlstate 'SL003' then null;
  end;
  reset role;

  select count(*) into taken
  from bookings
  where salon_id = salon and starts_at = at_time
    and status in ('pending', 'confirmed', 'in_progress');
  if taken <> 2 then
    raise exception 'FAIL 62d: the salon ended up oversold (% bookings)', taken;
  end if;

  raise notice 'PASS 62: "any professional" can no longer oversell the salon';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 63. An unnamed booking goes to whoever has least on that day.
--
--     The alternative — first by sort order — piles every unnamed booking onto
--     one person until they are full.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  layla   uuid := 'dddddddd-0000-0000-0000-000000000001';
  noura   uuid := 'dddddddd-0000-0000-0000-000000000002';
  day     date := test_day(211);
  chosen  uuid;
begin
  -- Layla already has one that morning; Noura has nothing.
  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-LOAD1', '11111111-1111-1111-1111-111111111111', salon, layla,
          (day + time '10:00') at time zone 'Asia/Riyadh',
          (day + time '10:45') at time zone 'Asia/Riyadh',
          'confirmed', 1000, 1150);

  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  select f.staff_id into chosen from create_booking(
    salon, null, array[service]::uuid[],
    (day + time '15:00') at time zone 'Asia/Riyadh', 'cash') f;
  reset role;

  if chosen <> noura then
    raise exception 'FAIL 63: the busier staff member was given the booking';
  end if;

  raise notice 'PASS 63: an unnamed booking goes to whoever has least on that day';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 64. Naming somebody is honoured, and recorded — and refused if they are busy.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  layla    uuid := 'dddddddd-0000-0000-0000-000000000001';
  day      date := test_day(212);
  at_time  timestamptz := (day + time '16:00') at time zone 'Asia/Riyadh';
  made     record;
  asked    boolean;
begin
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select * into made from create_booking(salon, layla, array[service]::uuid[], at_time, 'cash');
  reset role;

  if made.staff_id <> layla then
    raise exception 'FAIL 64a: the named specialist was not the one booked';
  end if;
  select staff_requested into asked from bookings where id = made.booking_id;
  if not asked then
    raise exception 'FAIL 64b: naming somebody was not recorded';
  end if;

  -- She is now busy, so asking for her again is refused rather than quietly
  -- handed to a colleague.
  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  begin
    perform create_booking(salon, layla, array[service]::uuid[], at_time, 'cash');
    raise exception 'FAIL 64c: a busy specialist was booked twice';
  exception
    when sqlstate 'SL003' then null;
  end;
  reset role;

  raise notice 'PASS 64: naming a specialist is honoured, recorded, and refused when busy';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 65. The caller can no longer state a price, or write a booking at all.
--
--     0006 stopped a price being edited. This is the other half: creating one
--     is not something a browser can do any more, so there is no moment at
--     which a total is taken on trust.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
begin
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;

  begin
    insert into bookings (reference, customer_id, salon_id, starts_at, ends_at,
                          subtotal_halalas, total_halalas)
    values ('SL-FREE', '11111111-1111-1111-1111-111111111111', salon,
            (test_day(213) + time '10:00') at time zone 'Asia/Riyadh',
            (test_day(213) + time '10:45') at time zone 'Asia/Riyadh',
            0, 0);
    raise exception 'FAIL 65a: a customer wrote their own booking, priced at zero';
  exception
    when insufficient_privilege then null;
  end;

  begin
    insert into booking_items (booking_id, name_en, name_ar, duration_minutes,
                               unit_price_halalas)
    values ((select id from bookings limit 1), 'x', 'x', 30, 0);
    raise exception 'FAIL 65b: a customer wrote a line item directly';
  exception
    when insufficient_privilege then null;
  end;

  reset role;
  raise notice 'PASS 65: only create_booking() can bring a booking into existence';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 66. A booking and its items are written together or not at all.
--
--     They used to be two round trips with a compensating delete between them,
--     and the compensation could itself fail — leaving a booking with no
--     services on it and no price anybody could explain.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  before_count integer;
  after_count  integer;
  orphans      integer;
begin
  select count(*) into before_count from bookings;

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;

  -- One real service and one that belongs to nobody.
  begin
    perform create_booking(
      salon, null,
      array[service, '00000000-0000-0000-0000-000000000000']::uuid[],
      (test_day(214) + time '15:00') at time zone 'Asia/Riyadh', 'cash');
    raise exception 'FAIL 66a: a booking was made with a service that does not exist';
  exception
    when sqlstate 'SL001' then null;
  end;

  -- A hidden service is refused the same way, so a customer cannot book
  -- something the salon has taken off its menu. Hidden as the table owner: a
  -- customer cannot edit a salon's services, and services_write would filter
  -- the update to nothing rather than fail, quietly making this prove nothing.
  reset role;
  update services set is_active = false where id = service;

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  begin
    perform create_booking(salon, null, array[service]::uuid[],
      (test_day(214) + time '16:00') at time zone 'Asia/Riyadh', 'cash');
    raise exception 'FAIL 66b: a hidden service was bookable';
  exception
    when sqlstate 'SL001' then null;
  end;
  reset role;
  update services set is_active = true where id = service;

  select count(*) into after_count from bookings;
  if after_count <> before_count then
    raise exception 'FAIL 66c: a failed booking left % row(s) behind',
      after_count - before_count;
  end if;

  -- Every booking the function has made carries its services. Matched on the
  -- reference it generates, because assertions elsewhere insert bare fixture
  -- bookings as the table owner and those are not what is under test here.
  select count(*) into orphans from bookings b
  where b.reference ~ '^SL-[0-9A-F]{8}$'
    and not exists (select 1 from booking_items i where i.booking_id = b.id);
  if orphans > 0 then
    raise exception 'FAIL 66d: % booking(s) exist with no services on them', orphans;
  end if;

  raise notice 'PASS 66: a booking that cannot be completed leaves nothing behind';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 67. The salon's opening hours bound what can be booked, not just what is
--     offered. available_slots() never offers a time outside them; this is what
--     stops somebody calling the API directly and taking one anyway.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  day     date := test_day(215);
begin
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;

  -- Long before it opens.
  begin
    perform create_booking(salon, null, array[service]::uuid[],
      (day + time '06:00') at time zone 'Asia/Riyadh', 'cash');
    raise exception 'FAIL 67a: booked before the salon opens';
  exception
    when sqlstate 'SL002' then null;
  end;

  -- Starts inside the day but would run past closing.
  begin
    perform create_booking(salon, null, array[service]::uuid[],
      (day + time '22:45') at time zone 'Asia/Riyadh', 'cash');
    raise exception 'FAIL 67b: booked an appointment that runs past closing';
  exception
    when sqlstate 'SL002' then null;
  end;

  -- And the past is not bookable at all.
  begin
    perform create_booking(salon, null, array[service]::uuid[],
      (current_date - 1 + time '11:00') at time zone 'Asia/Riyadh', 'cash');
    raise exception 'FAIL 67c: booked a time that has already passed';
  exception
    when sqlstate 'SL002' then null;
  end;

  reset role;
  raise notice 'PASS 67: opening hours bound what can be booked, not just what is offered';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 68. Rescheduling re-picks for a booking nobody asked for, keeps the person
--     for one they did, and never touches the money.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  layla    uuid := 'dddddddd-0000-0000-0000-000000000001';
  noura    uuid := 'dddddddd-0000-0000-0000-000000000002';
  day      date := test_day(216);
  target   timestamptz := (day + time '17:00') at time zone 'Asia/Riyadh';
  loose    record;
  firm     record;
  paid     integer;
  landed   uuid;
begin
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  -- One booked without naming anyone, one that asked for Layla.
  select * into loose from create_booking(salon, null, array[service]::uuid[],
    (day + time '15:00') at time zone 'Asia/Riyadh', 'cash');
  select * into firm  from create_booking(salon, layla, array[service]::uuid[],
    (day + time '16:00') at time zone 'Asia/Riyadh', 'cash');
  reset role;

  -- Block the target time for whoever the loose booking landed on, so moving it
  -- there has to find somebody else.
  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  select 'SL-BLOCK', '22222222-2222-2222-2222-222222222222', salon, b.staff_id,
         target, target + interval '45 minutes', 'confirmed', 1000, 1150
  from bookings b where b.id = loose.booking_id;

  select total_halalas into paid from bookings where id = loose.booking_id;

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select r.staff_id into landed from reschedule_booking(loose.booking_id, target) r;

  if landed is null then
    raise exception 'FAIL 68a: an unrequested booking could not be moved';
  end if;
  if landed not in (layla, noura) then
    raise exception 'FAIL 68b: it landed on somebody who does not work here';
  end if;

  -- The person it was blocked against must not be the one it landed on.
  if exists (select 1 from bookings where reference = 'SL-BLOCK' and staff_id = landed) then
    raise exception 'FAIL 68c: it was moved onto somebody already busy';
  end if;

  -- Asking for Layla means Layla. Moving that booking onto the hour she is
  -- already working must fail rather than quietly hand it to a colleague.
  begin
    perform reschedule_booking(firm.booking_id,
      (select starts_at from bookings where id = loose.booking_id));
    raise exception 'FAIL 68d: a requested specialist was silently swapped';
  exception
    when sqlstate 'SL003' then null;
  end;
  reset role;

  if (select total_halalas from bookings where id = loose.booking_id) <> paid then
    raise exception 'FAIL 68e: moving the booking changed what it cost';
  end if;

  raise notice 'PASS 68: rescheduling re-picks when nobody was asked for, and keeps them when they were';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 69. What the customer asked for is not theirs to rewrite afterwards.
-- ---------------------------------------------------------------------------

do $$
declare
  booking uuid;
begin
  select id into booking from bookings
  where customer_id = '11111111-1111-1111-1111-111111111111'
  order by created_at desc limit 1;

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  begin
    update bookings set staff_requested = true where id = booking;
    raise exception 'FAIL 69: staff_requested was rewritten after the booking';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  raise notice 'PASS 69: what the customer asked for is recorded once and not edited';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- The waitlist (0009).
--
-- Holds are 15 minutes and nothing runs on a schedule, so these move
-- expires_at directly rather than waiting — the behaviour under test is what
-- happens when a hold has lapsed, not how long a minute is.
-- ---------------------------------------------------------------------------

-- 70. A cancellation offers the freed seat to whoever has waited longest.

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  day      date := test_day(300);
  at_time  timestamptz := (day + time '15:00') at time zone 'Asia/Riyadh';
  booking  uuid;
  first_e  uuid;
  second_e uuid;
  held     uuid;
begin
  -- Somebody has the slot, and two people are waiting for that day. The second
  -- joins later, so the first must be asked first.
  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-WL1', '44444444-4444-4444-4444-444444444444', salon,
          'dddddddd-0000-0000-0000-000000000001',
          at_time, at_time + interval '45 minutes', 'confirmed', 15000, 17250)
  returning id into booking;

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select w.entry_id into first_e from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;

  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  select w.entry_id into second_e from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;

  -- Make the order unambiguous rather than relying on clock resolution.
  update waitlist_entries set created_at = now() - interval '2 hours' where id = first_e;
  update waitlist_entries set created_at = now() - interval '1 hour'  where id = second_e;

  -- The salon cancels, which is the real path — and the one 0006's status
  -- trigger permits. Nothing in it knows the waitlist exists.
  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  update bookings set status = 'cancelled', cancelled_at = now() where id = booking;
  reset role;

  select o.entry_id into held from waitlist_offers o where o.starts_at = at_time;
  if held is distinct from first_e then
    raise exception 'FAIL 70a: the seat went to the wrong person';
  end if;
  if (select count(*) from waitlist_offers where starts_at = at_time) <> 1 then
    raise exception 'FAIL 70b: it was offered to more than one person at once';
  end if;
  if (select status from waitlist_entries where id = first_e) <> 'offered' then
    raise exception 'FAIL 70c: the entry was not marked as holding the seat';
  end if;
  if (select status from waitlist_entries where id = second_e) <> 'waiting' then
    raise exception 'FAIL 70d: the second person was disturbed';
  end if;

  perform set_config('saloni.wl_slot', at_time::text, false);
  perform set_config('saloni.wl_first', first_e::text, false);
  perform set_config('saloni.wl_second', second_e::text, false);

  raise notice 'PASS 70: a cancellation offers the freed seat to whoever waited longest';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 71. A lapsed hold passes to the next person, and never back to the first.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  first_e  uuid := current_setting('saloni.wl_first')::uuid;
  second_e uuid := current_setting('saloni.wl_second')::uuid;
  at_time  timestamptz := current_setting('saloni.wl_slot')::timestamptz;
  held     uuid;
begin
  -- The 15 minutes run out.
  -- Wind the hold back rather than waiting out fifteen real minutes. Both
  -- timestamps move, because offer_expires_after_offer keeps them in order.
  update waitlist_offers
     set offered_at = now() - interval '20 minutes',
         expires_at = now() - interval '5 minutes'
   where starts_at = at_time and claimed_at is null;

  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  perform salon_waitlist(salon);          -- reading is what sweeps
  reset role;

  select o.entry_id into held from waitlist_offers o
   where o.starts_at = at_time and o.expires_at > now();
  if held is distinct from second_e then
    raise exception 'FAIL 71a: the seat did not pass to the next in the queue';
  end if;

  -- The first person is back in the queue for other slots, but must not be
  -- offered this one again.
  if (select status from waitlist_entries where id = first_e) <> 'waiting' then
    raise exception 'FAIL 71b: the lapsed holder was left marked as holding';
  end if;
  if (select count(*) from waitlist_offers where starts_at = at_time and entry_id = first_e) <> 1 then
    raise exception 'FAIL 71c: the same slot was offered to the same person twice';
  end if;

  raise notice 'PASS 71: a lapsed hold passes on, and nobody gets the same slot twice';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 72. Once everybody has had a turn, the slot is open to all of them.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  first_e  uuid := current_setting('saloni.wl_first')::uuid;
  at_time  timestamptz := current_setting('saloni.wl_slot')::timestamptz;
  mine     record;
begin
  -- The second person's hold lapses too, so both have now been asked.
  -- Wind the hold back rather than waiting out fifteen real minutes. Both
  -- timestamps move, because offer_expires_after_offer keeps them in order.
  update waitlist_offers
     set offered_at = now() - interval '20 minutes',
         expires_at = now() - interval '5 minutes'
   where starts_at = at_time and claimed_at is null;

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select * into mine from my_waitlist() where entry_id = first_e;
  reset role;

  if mine.offer_id is null then
    raise exception 'FAIL 72a: the first person cannot see the slot at all';
  end if;
  if not mine.claimable then
    raise exception 'FAIL 72b: nobody was left to ask, but the slot is not open to them';
  end if;

  raise notice 'PASS 72: when everybody has had a turn the slot opens to all of them';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 73. Claiming makes a real booking, and only once.
-- ---------------------------------------------------------------------------

do $$
declare
  first_e  uuid := current_setting('saloni.wl_first')::uuid;
  second_e uuid := current_setting('saloni.wl_second')::uuid;
  at_time  timestamptz := current_setting('saloni.wl_slot')::timestamptz;
  offer_1  uuid;
  offer_2  uuid;
  got      record;
  priced   record;
begin
  select id into offer_1 from waitlist_offers where entry_id = first_e and starts_at = at_time;
  select id into offer_2 from waitlist_offers where entry_id = second_e and starts_at = at_time;

  -- One chair, so the claim genuinely takes the last of them. With two free
  -- the second claim below would rightly succeed and prove nothing.
  update staff set is_active = false, is_archived = true
   where id = 'dddddddd-0000-0000-0000-000000000002';

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select * into got from claim_waitlist_offer(offer_1);
  reset role;

  select b.reference, b.starts_at, b.customer_id, b.staff_id, b.total_halalas,
         count(i.*) as items
    into priced
  from bookings b join booking_items i on i.booking_id = b.id
  where b.id = got.booking_id
  group by b.reference, b.starts_at, b.customer_id, b.staff_id, b.total_halalas;

  if priced.starts_at <> at_time then
    raise exception 'FAIL 73a: the booking is not at the offered time';
  end if;
  if priced.customer_id <> '11111111-1111-1111-1111-111111111111' then
    raise exception 'FAIL 73b: the booking belongs to somebody else';
  end if;
  -- Priced and staffed like any other booking, not a lesser kind.
  if priced.total_halalas <= 0 or priced.staff_id is null or priced.items < 1 then
    raise exception 'FAIL 73c: the claimed booking is not a real one (% / % / %)',
      priced.total_halalas, priced.staff_id, priced.items;
  end if;
  if (select status from waitlist_entries where id = first_e) <> 'claimed' then
    raise exception 'FAIL 73d: the entry was not closed off';
  end if;

  -- Claiming the same offer again is refused outright.
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  begin
    perform claim_waitlist_offer(offer_1);
    raise exception 'FAIL 73e: the same offer was claimed twice';
  exception
    when sqlstate 'SL012' then null;
  end;
  reset role;

  -- And the second person is now too late: the chair is gone, so they are told
  -- rather than the salon being double-booked.
  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  begin
    perform claim_waitlist_offer(offer_2);
    raise exception 'FAIL 73f: a claim went through with no chair free';
  exception
    when sqlstate 'SL003' then null;
  end;
  reset role;

  -- Put the team back for the assertions that follow.
  update staff set is_active = true, is_archived = false
   where id = 'dddddddd-0000-0000-0000-000000000002';

  raise notice 'PASS 73: claiming makes a real, priced booking, and only the first one wins';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 74. Extending is offered only when nobody is queued behind.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  day     date := test_day(301);
  at_time timestamptz := (day + time '16:00') at time zone 'Asia/Riyadh';
  booking uuid;
  e1      uuid;
  e2      uuid;
  offer   uuid;
  before  timestamptz;
  after_  timestamptz;
  row_    record;
begin
  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-WL2', '44444444-4444-4444-4444-444444444444', salon,
          'dddddddd-0000-0000-0000-000000000001',
          at_time, at_time + interval '45 minutes', 'confirmed', 15000, 17250)
  returning id into booking;

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select w.entry_id into e1 from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;
  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  select w.entry_id into e2 from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;
  update waitlist_entries set created_at = now() - interval '2 hours' where id = e1;
  update waitlist_entries set created_at = now() - interval '1 hour'  where id = e2;

  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  update bookings set status = 'cancelled', cancelled_at = now() where id = booking;
  reset role;
  select id, expires_at into offer, before from waitlist_offers where starts_at = at_time;

  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;

  -- Somebody is queued behind, so it passes on rather than being held longer.
  begin
    perform extend_waitlist_offer(offer, 15);
    raise exception 'FAIL 74a: extended a hold while somebody was queued behind';
  exception
    when sqlstate 'SL013' then null;
  end;

  -- The screen must not offer a button that would be refused.
  select * into row_ from salon_waitlist(salon) where entry_id = e1;
  if row_.can_extend then
    raise exception 'FAIL 74b: the screen offered Extend with a queue behind';
  end if;
  reset role;

  -- The person behind leaves, so there is nobody left to pass it to.
  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  perform leave_waitlist(e2);
  reset role;

  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  select extend_waitlist_offer(offer, 20) into after_;
  select * into row_ from salon_waitlist(salon) where entry_id = e1;
  reset role;

  if after_ <= before then
    raise exception 'FAIL 74c: the hold was not extended (% -> %)', before, after_;
  end if;
  if not row_.can_extend then
    raise exception 'FAIL 74d: Extend is still hidden with nobody queued behind';
  end if;

  raise notice 'PASS 74: a hold can be extended only when nobody is waiting behind';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 75. The queue is not something a customer can write themselves into.
--
--     created_at decides position, so an account able to insert its own row
--     could insert itself at the front of it. status is writable too, which
--     would let it hold a seat nobody offered.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  day     date := test_day(302);
  mine    uuid;
  theirs  uuid;
begin
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select w.entry_id into mine from join_waitlist(salon, array[service]::uuid[], day) w;

  begin
    insert into waitlist_entries (customer_id, salon_id, service_id, requested_date, created_at)
    values ('11111111-1111-1111-1111-111111111111', salon, service,
            test_day(303), now() - interval '10 years');
    raise exception 'FAIL 75a: a customer wrote themselves to the front of the queue';
  exception
    when insufficient_privilege then null;
  end;

  begin
    update waitlist_entries set status = 'offered' where id = mine;
    raise exception 'FAIL 75b: a customer marked themselves as holding a seat';
  exception
    when insufficient_privilege then null;
  end;

  -- Joining twice for the same salon and day is refused, in its own words.
  begin
    perform join_waitlist(salon, array[service]::uuid[], day);
    raise exception 'FAIL 75c: joined the same day twice';
  exception
    when sqlstate 'SL011' then null;
  end;
  reset role;

  -- Somebody else's entry is invisible, and cannot be left on their behalf.
  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  if exists (select 1 from my_waitlist() where entry_id = mine) then
    raise exception 'FAIL 75d: another customer''s waitlist entry was visible';
  end if;
  begin
    perform leave_waitlist(mine);
    raise exception 'FAIL 75e: another customer removed somebody from the queue';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  -- And a rival salon cannot read the queue at all.
  perform auth.login_as('44444444-4444-4444-4444-444444444444');
  set local role authenticated;
  begin
    perform salon_waitlist(salon);
    raise exception 'FAIL 75f: a rival salon read this salon''s waitlist';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  raise notice 'PASS 75: the queue is the database''s to order, not the customer''s';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 76. Who is not offered a freed seat: the wrong day, and outside the window
--     the customer said they would accept.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  day     date := test_day(304);
  at_time timestamptz := (day + time '15:00') at time zone 'Asia/Riyadh';
  booking uuid;
  evening uuid;
  wrongday uuid;
  gone     uuid;
  offered  integer;
begin
  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-WL3', '44444444-4444-4444-4444-444444444444', salon,
          'dddddddd-0000-0000-0000-000000000001',
          at_time, at_time + interval '45 minutes', 'confirmed', 15000, 17250)
  returning id into booking;

  -- Only wants the evening.
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select w.entry_id into evening
  from join_waitlist(salon, array[service]::uuid[], day, time '18:00', time '22:00') w;
  reset role;

  -- Wants a different day entirely.
  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  select w.entry_id into wrongday
  from join_waitlist(salon, array[service]::uuid[], day + 1) w;
  reset role;

  -- Joined, then changed their mind.
  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  select w.entry_id into gone from join_waitlist(salon, array[service]::uuid[], day) w;
  perform leave_waitlist(gone);
  reset role;

  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  update bookings set status = 'cancelled', cancelled_at = now() where id = booking;
  reset role;

  select count(*) into offered from waitlist_offers where starts_at = at_time;
  if offered <> 0 then
    raise exception 'FAIL 76: % offer(s) went to people who did not want that slot', offered;
  end if;

  raise notice 'PASS 76: a freed seat is not offered to people who did not ask for it';
end
$$;
reset role;


-- ---------------------------------------------------------------------------
-- Notification fixtures. Separate people from the customers above, whose
-- preferences other assertions have already changed.
-- ---------------------------------------------------------------------------

insert into auth.users (id, phone) values
  ('a1111111-0000-0000-0000-00000000000a', '+966555000001'),  -- installed, wants notifying
  ('a2222222-0000-0000-0000-00000000000b', '+966555000002'),  -- installed, then turned it off
  ('a3333333-0000-0000-0000-00000000000c', '+966555000003');  -- willing, never installed

update profiles set locale = 'ar'      where id = 'a1111111-0000-0000-0000-00000000000a';
update profiles set allow_push = false where id = 'a2222222-0000-0000-0000-00000000000b';

-- Two of them have a browser registered. Through the function, as the app does.
do $$
begin
  perform auth.login_as('a1111111-0000-0000-0000-00000000000a');
  set local role authenticated;
  perform register_push_device('https://fcm.googleapis.com/fcm/send/aaa', 'key-a', 'auth-a', 'web', 'iPhone');
  reset role;

  perform auth.login_as('a2222222-0000-0000-0000-00000000000b');
  set local role authenticated;
  perform register_push_device('https://fcm.googleapis.com/fcm/send/bbb', 'key-b', 'auth-b', 'web', 'Pixel');
  reset role;
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 77. Making an offer queues a message the sender can act on: right channel,
--     right template, the customer's own language, and a single-use claim link.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  who     uuid := 'a1111111-0000-0000-0000-00000000000a';
  day     date := test_day(401);
  at_time timestamptz := (day + time '15:00') at time zone 'Asia/Riyadh';
  entry   uuid;
  offer   waitlist_offers%rowtype;
  n       notifications%rowtype;
begin
  perform auth.login_as(who);
  set local role authenticated;
  select w.entry_id into entry
  from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;

  perform offer_next_for_slot(salon, at_time, at_time + interval '45 minutes');

  select * into offer from waitlist_offers o
   join waitlist_entries e on e.id = o.entry_id
   where e.id = entry;
  if offer.id is null then
    raise exception 'FAIL 77: no offer was made, so there is nothing to notify about';
  end if;

  select * into n from notifications where offer_id = offer.id;
  if n.id is null then
    raise exception 'FAIL 77: an offer was made and no message was queued';
  end if;

  if n.channel <> 'push' or n.template <> 'waitlist_seat_offer' then
    raise exception 'FAIL 77: queued as % / %, not a push waitlist offer',
      n.channel, n.template;
  end if;

  -- The language the customer chose in the app, not the salon's or the default.
  if n.locale <> 'ar' then
    raise exception 'FAIL 77: queued in % for a customer whose app is in Arabic', n.locale;
  end if;

  if n.profile_id <> who then
    raise exception 'FAIL 77: queued for the wrong person';
  end if;

  -- The deep link carries the offer's own claim token, so tapping it claims
  -- this seat and no other.
  if n.payload ->> 'claim_url' is null
     or position(offer.claim_token::text in n.payload ->> 'claim_url') = 0 then
    raise exception 'FAIL 77: the queued message has no working claim link';
  end if;

  if n.payload -> 'salon' ->> 'ar' is null or n.payload -> 'services' ->> 'en' is null then
    raise exception 'FAIL 77: the sender cannot fill the template from this payload';
  end if;

  -- Contact details are the sender's to look up, not something to copy into a
  -- row the account itself can read back.
  if n.payload::text ilike '%966555000001%' then
    raise exception 'FAIL 77: the payload carries the customer''s phone number';
  end if;

  if n.sent_at is not null then
    raise exception 'FAIL 77: queued already marked as sent, with no sender running';
  end if;

  raise notice 'PASS 77: an offer queues a push to the customer''s own device, in their own language';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 78. Two people who must not be pushed to: one who turned notifications off,
--     and one who never installed the app. Both still get the offer — they
--     simply find it the next time they open Saloni.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  optedout uuid := 'a2222222-0000-0000-0000-00000000000b';
  nodevice uuid := 'a3333333-0000-0000-0000-00000000000c';
  day1     date := test_day(402);
  day2     date := test_day(403);
  t1 timestamptz := (day1 + time '15:00') at time zone 'Asia/Riyadh';
  t2 timestamptz := (day2 + time '15:00') at time zone 'Asia/Riyadh';
  e1 uuid;
  e2 uuid;
  queued integer;
  offers integer;
begin
  perform auth.login_as(optedout);
  set local role authenticated;
  select w.entry_id into e1 from join_waitlist(salon, array[service]::uuid[], day1) w;
  reset role;

  perform auth.login_as(nodevice);
  set local role authenticated;
  select w.entry_id into e2 from join_waitlist(salon, array[service]::uuid[], day2) w;
  reset role;

  perform offer_next_for_slot(salon, t1, t1 + interval '45 minutes');
  perform offer_next_for_slot(salon, t2, t2 + interval '45 minutes');

  select count(*) into offers from waitlist_offers o
   where o.entry_id in (e1, e2);
  if offers <> 2 then
    raise exception 'FAIL 78: % offers made, expected both people to still be offered a seat', offers;
  end if;

  select count(*) into queued from notifications
   where profile_id in (optedout, nodevice);
  if queued <> 0 then
    raise exception 'FAIL 78: % message(s) queued for people with nowhere to send them', queued;
  end if;

  raise notice 'PASS 78: turning it off, and never installing, both mean silence — not a lost seat';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 79. The same seat is never messaged about twice, however many code paths
--     reach the offer. This is what makes it safe to call from a trigger, a
--     lazy sweep and the salon's Notify button.
-- ---------------------------------------------------------------------------

do $$
declare
  offer  uuid;
  before integer;
  after_ integer;
begin
  select o.id into offer from waitlist_offers o
   join waitlist_entries e on e.id = o.entry_id
   where e.customer_id = 'a1111111-0000-0000-0000-00000000000a'
   limit 1;

  select count(*) into before from notifications where offer_id = offer;
  perform enqueue_offer_notification(offer);
  perform enqueue_offer_notification(offer);
  select count(*) into after_ from notifications where offer_id = offer;

  if before <> 1 or after_ <> 1 then
    raise exception 'FAIL 79: % message(s) before, % after re-queueing the same offer',
      before, after_;
  end if;

  raise notice 'PASS 79: queueing the same offer again does not message anybody twice';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 80. Nothing is ever queued about a seat that has already come and gone.
--     A notification about a slot in the past is the thing that teaches people
--     to stop opening them.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  who     uuid := 'a1111111-0000-0000-0000-00000000000a';
  day     date := test_day(404);
  entry   uuid;
  offer   uuid;
  queued  integer;
begin
  perform auth.login_as(who);
  set local role authenticated;
  select w.entry_id into entry from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;

  -- Written directly: offer_next_for_slot() would not make this offer, so this
  -- is the guard inside the queueing itself being tested, on a row that could
  -- only arrive by a slot falling into the past while a hold was live.
  insert into waitlist_offers (entry_id, starts_at, ends_at, expires_at)
  values (entry, now() - interval '2 hours', now() - interval '75 minutes',
          now() + interval '5 minutes')
  returning id into offer;

  perform enqueue_offer_notification(offer);

  select count(*) into queued from notifications where offer_id = offer;
  if queued <> 0 then
    raise exception 'FAIL 80: queued a message about a seat that is already in the past';
  end if;

  raise notice 'PASS 80: a seat that has already passed is never messaged about';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 81. Somebody already pinged their fill this hour is passed over rather than
--     pestered — and keeps their place, because no offer is spent on them.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  who     uuid := 'a1111111-0000-0000-0000-00000000000a';
  day     date := test_day(405);
  at_time timestamptz := (day + time '15:00') at time zone 'Asia/Riyadh';
  entry   uuid;
  offered integer;
  status_ waitlist_status;
begin
  perform auth.login_as(who);
  set local role authenticated;
  select w.entry_id into entry from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;

  -- This person has already been messaged about earlier seats in this run.
  update notification_settings set rate_per_hour = 1;

  perform offer_next_for_slot(salon, at_time, at_time + interval '45 minutes');

  select count(*) into offered from waitlist_offers where entry_id = entry;
  if offered <> 0 then
    raise exception 'FAIL 81: offered a seat to somebody already at their message cap';
  end if;

  select status into status_ from waitlist_entries where id = entry;
  if status_ <> 'waiting' then
    raise exception 'FAIL 81: being passed over cost them their place (status %)', status_;
  end if;

  -- Raise the cap and the same seat reaches them normally.
  update notification_settings set rate_per_hour = 20;
  perform offer_next_for_slot(salon, at_time, at_time + interval '45 minutes');

  select count(*) into offered from waitlist_offers where entry_id = entry;
  if offered <> 1 then
    raise exception 'FAIL 81: % offers once under the cap, expected exactly 1', offered;
  end if;

  update notification_settings set rate_per_hour = 4;

  raise notice 'PASS 81: nobody is pestered past the cap, and being skipped costs them nothing';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 82. Quiet hours hold the seat rather than waking anybody. Suppressing the
--     message alone would be the unfair version: the hold would lapse unseen
--     and "never the same slot twice" would bar them from it forever.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  who     uuid := 'a1111111-0000-0000-0000-00000000000a';
  day     date := test_day(406);
  at_time timestamptz := (day + time '15:00') at time zone 'Asia/Riyadh';
  local_now time := (now() at time zone 'Asia/Riyadh')::time;
  entry   uuid;
  offer   waitlist_offers%rowtype;
  n       notifications%rowtype;
begin
  perform auth.login_as(who);
  set local role authenticated;
  select w.entry_id into entry from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;

  -- A window that certainly contains this instant, whenever the suite is run,
  -- and that wraps midnight if the hour happens to be near it.
  update notification_settings
     set quiet_from = local_now - interval '1 hour',
         quiet_to   = local_now + interval '1 hour';

  if notification_quiet_until(now()) is null then
    raise exception 'FAIL 82: the quiet window does not contain the present moment';
  end if;

  perform offer_next_for_slot(salon, at_time, at_time + interval '45 minutes');

  select * into offer from waitlist_offers where entry_id = entry;
  if offer.id is null then
    raise exception 'FAIL 82: quiet hours suppressed the offer instead of holding it';
  end if;

  -- The ordinary hold is 15 minutes; this one has to cover the silence.
  if offer.expires_at < now() + interval '45 minutes' then
    raise exception 'FAIL 82: the hold expires at %, before the quiet window even ends',
      offer.expires_at;
  end if;

  select * into n from notifications where offer_id = offer.id;
  if n.id is null then
    raise exception 'FAIL 82: nothing queued at all — the message should wait, not vanish';
  end if;
  if n.send_after < now() + interval '30 minutes' then
    raise exception 'FAIL 82: the message would go out at %, during the quiet window',
      n.send_after;
  end if;

  -- And with quiet hours off, the ordinary 15-minute hold is back.
  update notification_settings set quiet_from = null, quiet_to = null;
  if notification_quiet_until(now()) is not null then
    raise exception 'FAIL 82: quiet hours still apply after being switched off';
  end if;

  raise notice 'PASS 82: quiet hours stretch the hold instead of waking anybody';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 83. The outbox belongs to the sender. Draining it hands over the phone
--     number and name of everybody with a message waiting, so an account
--     reaching it would be a directory of who is waiting and how to call them.
-- ---------------------------------------------------------------------------

do $$
declare
  mine integer;
  got  integer;
begin
  perform auth.login_as('a1111111-0000-0000-0000-00000000000a');
  set local role authenticated;

  begin
    perform * from claim_pending_notifications(10);
    raise exception 'FAIL 83a: an ordinary account drained the outbox';
  exception
    when insufficient_privilege then null;
  end;

  begin
    perform mark_notification_sent(gen_random_uuid());
    raise exception 'FAIL 83b: an ordinary account marked a message as sent';
  exception
    when insufficient_privilege then null;
  end;

  begin
    insert into notifications (profile_id, channel, template)
    values ('a1111111-0000-0000-0000-00000000000a', 'whatsapp', 'forged');
    raise exception 'FAIL 83c: an ordinary account queued a message';
  exception
    when insufficient_privilege then null;
  end;

  begin
    update notifications set sent_at = now() where profile_id = auth.uid();
    raise exception 'FAIL 83d: an ordinary account rewrote its own outbox rows';
  exception
    when insufficient_privilege then null;
  end;

  -- Reading your own messages is still allowed: it is what a notification
  -- centre in the app would be built on.
  select count(*) into mine from notifications;
  if mine = 0 then
    raise exception 'FAIL 83e: an account cannot read the messages queued for it';
  end if;
  reset role;

  -- The sender, holding the secret key, can do the job.
  set local role service_role;
  select count(*) into got from claim_pending_notifications(50);
  if got = 0 then
    raise exception 'FAIL 83f: the sender found nothing to send in a full outbox';
  end if;
  reset role;

  raise notice 'PASS 83: only the sender drains the outbox; an account reads its own and writes none';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 84. No internal function is reachable from the browser.
--
--     This one is a guard against a mistake rather than a specific hole.
--     Supabase grants execute on every new function to anon and authenticated
--     by default, so "revoke ... from public" — written throughout these
--     migrations — revokes nothing. Anything added later that forgets to name
--     anon and authenticated fails here rather than shipping open.
-- ---------------------------------------------------------------------------

do $$
declare
  leaked text;
begin
  -- ANON is checked separately and far more tightly than `authenticated`,
  -- because the two mistakes are different sizes. This half was added after
  -- Supabase's Security Advisor prompted a look: twelve functions that need a
  -- session were reachable by an anonymous visitor, because 0005 ended them
  -- with `revoke all ... from public` and nothing else. Both revokes are
  -- required — revoking from PUBLIC leaves Supabase's named grants, and
  -- revoking from `anon` by name leaves the PUBLIC grant, whose `=X` in proacl
  -- anon inherits through. Either alone looks like it worked. 0022 closes it.
  select string_agg(p.proname, ', ' order by p.proname) into leaked
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.prosecdef
    and has_function_privilege('anon', p.oid, 'EXECUTE')
    -- The only five an anonymous visitor may execute. The three helpers are
    -- NOT optional: row policies are evaluated as the querying role, so
    -- revoking them blanks the customer catalogue for every signed-out
    -- visitor. Assertion 128 proves that, so nobody "tidies" them away.
    -- public_reviews (0024) is browsing, like available_slots; its guard is
    -- inside and assertion 130 proves it.
    and p.proname not in (
      'available_slots', 'is_admin', 'is_salon_owner', 'salon_is_public',
      'public_reviews'
    );

  if leaked is not null then
    raise exception 'FAIL 84a: function(s) an anonymous visitor can execute: %', leaked;
  end if;

  select string_agg(p.proname, ', ' order by p.proname) into leaked
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.prosecdef
    and (has_function_privilege('anon', p.oid, 'EXECUTE')
      or has_function_privilege('authenticated', p.oid, 'EXECUTE'))
    and p.proname not in (
      -- Called by the app over PostgREST.
      'available_slots', 'claim_waitlist_offer', 'create_booking',
      'extend_waitlist_offer', 'join_waitlist', 'leave_waitlist', 'my_waitlist',
      'reoffer_waitlist_slot', 'reply_to_review', 'reschedule_booking',
      'salon_day', 'salon_reviews', 'salon_stats', 'salon_waitlist',
      'create_walkin_booking', 'reassign_appointment', 'my_salon_cr',
      'delete_my_account', 'commission_statement', 'close_my_salon',
      'my_closed_salon', 'my_salon_review', 'public_reviews',
      -- 0029: the owner's own time off, reasons included; guarded inside.
      'salon_time_off',
      -- 0030: which salon is mine, now that owner_id is in no SELECT grant.
      'my_salon_id',
      -- Saloni's own back office (0021). Each is guarded by is_admin() in its
      -- first line rather than by a grant, because an administrator signs in
      -- as `authenticated` like everybody else.
      'admin_salons', 'admin_verify_salon', 'admin_publish_salon',
      'admin_reject_salon', 'admin_close_salon', 'admin_set_commission',
      'register_push_device', 'forget_push_device', 'claim_offer_by_token',
      -- Conversations (0025). Each decides the caller's side inside, and
      -- assertions 131-135 prove an outsider is refused.
      'start_conversation', 'post_message', 'conversation_messages',
      'my_conversations', 'staff_inbox',
      -- 0028: a single flag, so the app offers reminders only when they are sent.
      'reminders_on',
      -- 0034: completes the caller's own finished visits; takes no arguments.
      'complete_finished_bookings',
      -- Called by row policies, which are evaluated as the querying role.
      'is_admin', 'is_salon_owner', 'salon_is_public',
      -- Trigger functions used to be listed here. 0022 removed every grant on
      -- them instead: a trigger fires without an execute check, so nobody
      -- needs to be able to call one, and Postgres refuses anyway (0A000).
      'placeholder_that_matches_nothing'
    );

  if leaked is not null then
    raise exception 'FAIL 84b: internal function(s) reachable from the browser: %', leaked;
  end if;

  raise notice 'PASS 84: nothing is reachable by anon but the five that must be, and nothing else leaks';
end
$$;
reset role;


-- ---------------------------------------------------------------------------
-- 85. A device belongs to the person holding it. Endpoints are the address a
--     push is delivered to, so registering one against somebody else's account
--     would redirect their notifications onto your phone.
-- ---------------------------------------------------------------------------

do $$
declare
  mine   uuid := 'a1111111-0000-0000-0000-00000000000a';
  theirs uuid := 'a2222222-0000-0000-0000-00000000000b';
  seen   integer;
  owner_ uuid;
  gone   integer;
begin
  perform auth.login_as(mine);
  set local role authenticated;

  -- You see your own devices and nobody else's.
  select count(*) into seen from push_subscriptions;
  if seen <> 1 then
    raise exception 'FAIL 85a: sees % devices, expected only its own', seen;
  end if;

  -- The table itself is not writable, so a row cannot be forged against
  -- another profile.
  begin
    insert into push_subscriptions (profile_id, endpoint, p256dh, auth)
    values (theirs, 'https://fcm.googleapis.com/fcm/send/forged', 'k', 'a');
    raise exception 'FAIL 85b: registered a device against another account';
  exception
    when insufficient_privilege then null;
  end;

  begin
    update push_subscriptions set endpoint = 'https://fcm.googleapis.com/fcm/send/hijacked';
    raise exception 'FAIL 85c: re-pointed a device by writing the table';
  exception
    when insufficient_privilege then null;
  end;

  -- Revoking somebody else's device is a no-op, not an error: an error would
  -- say whether that endpoint exists.
  select forget_push_device('https://fcm.googleapis.com/fcm/send/bbb') into gone;
  if gone <> 0 then
    raise exception 'FAIL 85d: revoked another account''s device';
  end if;
  reset role;

  select profile_id into owner_ from push_subscriptions
   where endpoint = 'https://fcm.googleapis.com/fcm/send/bbb';
  if owner_ <> theirs then
    raise exception 'FAIL 85e: another account''s device was taken away from them';
  end if;

  -- Re-registering an endpoint moves it, because it is the same browser and
  -- whoever is signed in now is who should be notified on it.
  perform auth.login_as(mine);
  set local role authenticated;
  perform register_push_device('https://fcm.googleapis.com/fcm/send/bbb', 'key-b', 'auth-b', 'web', 'shared phone');
  reset role;

  select profile_id into owner_ from push_subscriptions
   where endpoint = 'https://fcm.googleapis.com/fcm/send/bbb';
  if owner_ <> mine then
    raise exception 'FAIL 85f: re-registering a shared browser did not move it';
  end if;

  -- Put it back, so later assertions see the fixture they expect.
  update push_subscriptions set profile_id = theirs
   where endpoint = 'https://fcm.googleapis.com/fcm/send/bbb';

  raise notice 'PASS 85: a device is its owner''s, and cannot be registered or moved by anyone else';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 86. WhatsApp is switched off, not removed. It stays under test so that
--     turning it back on is one update rather than a rediscovery.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  who     uuid := 'a3333333-0000-0000-0000-00000000000c';  -- has a number, no device
  day     date := test_day(407);
  at_time timestamptz := (day + time '15:00') at time zone 'Asia/Riyadh';
  entry   uuid;
  offer   uuid;
  chans   integer;
begin
  -- Off by default, which is the point.
  select count(*) into chans from notification_settings
   where 'whatsapp' = any (channels);
  if chans <> 0 then
    raise exception 'FAIL 86: WhatsApp is switched on by default';
  end if;

  perform auth.login_as(who);
  set local role authenticated;
  select w.entry_id into entry from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;

  update notification_settings set channels = '{push,whatsapp}';
  perform offer_next_for_slot(salon, at_time, at_time + interval '45 minutes');

  select o.id into offer from waitlist_offers o where o.entry_id = entry;
  if offer is null then
    raise exception 'FAIL 86: no offer was made';
  end if;

  -- A number but no device: WhatsApp only.
  if not exists (select 1 from notifications where offer_id = offer and channel = 'whatsapp') then
    raise exception 'FAIL 86: WhatsApp switched on and still queued nothing';
  end if;
  if exists (select 1 from notifications where offer_id = offer and channel = 'push') then
    raise exception 'FAIL 86: queued a push to somebody with no device';
  end if;

  update notification_settings set channels = '{push}';

  raise notice 'PASS 86: WhatsApp still works when switched back on, and is off until it is';
end
$$;
reset role;


-- ---------------------------------------------------------------------------
-- 87. The link in a notification claims that seat, for the person it was sent
--     to and nobody else. A forwarded link is worth nothing, which is what
--     makes it safe to put in a message that can be screenshotted.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  mine    uuid := 'a1111111-0000-0000-0000-00000000000a';
  theirs  uuid := 'a2222222-0000-0000-0000-00000000000b';
  day     date := test_day(408);
  at_time timestamptz := (day + time '15:00') at time zone 'Asia/Riyadh';
  entry   uuid;
  token   uuid;
  got     record;
  booked  integer;
begin
  perform auth.login_as(mine);
  set local role authenticated;
  select w.entry_id into entry from join_waitlist(salon, array[service]::uuid[], day) w;
  reset role;

  perform offer_next_for_slot(salon, at_time, at_time + interval '45 minutes');
  select o.claim_token into token from waitlist_offers o where o.entry_id = entry;
  if token is null then
    raise exception 'FAIL 87: no offer was made, so there is no link to follow';
  end if;

  -- Somebody else holding the same link gets nowhere.
  perform auth.login_as(theirs);
  set local role authenticated;
  begin
    perform * from claim_offer_by_token(token);
    raise exception 'FAIL 87a: a forwarded link claimed somebody else''s seat';
  exception
    when insufficient_privilege then null;
  end;

  -- And an invented token is refused the same way, so this cannot be used to
  -- find out which tokens are real.
  begin
    perform * from claim_offer_by_token('11111111-2222-3333-4444-555555555555');
    raise exception 'FAIL 87b: a made-up token was treated as a real one';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  -- The person it was sent to gets the seat, priced and referenced like any
  -- other booking.
  perform auth.login_as(mine);
  set local role authenticated;
  select * into got from claim_offer_by_token(token);
  reset role;

  if got.booking_id is null or got.reference is null then
    raise exception 'FAIL 87c: the link did not produce a booking';
  end if;

  select count(*) into booked from bookings b
   where b.id = got.booking_id and b.starts_at = at_time
     and b.customer_id = mine and b.total_halalas > 0;
  if booked <> 1 then
    raise exception 'FAIL 87d: the claimed booking is not a real priced appointment';
  end if;

  raise notice 'PASS 87: the notification''s link claims that seat, and only for its owner';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 88. A link is good once. Tapping it twice — or tapping it after the seat has
--     gone — books nothing a second time.
-- ---------------------------------------------------------------------------

do $$
declare
  mine  uuid := 'a1111111-0000-0000-0000-00000000000a';
  token uuid;
  before integer;
  after_ integer;
begin
  select o.claim_token into token from waitlist_offers o
   join waitlist_entries e on e.id = o.entry_id
   where e.customer_id = mine and o.claimed_at is not null
   order by o.offered_at desc limit 1;

  if token is null then
    raise exception 'FAIL 88: no claimed offer to try a second time';
  end if;

  select count(*) into before from bookings where customer_id = mine;

  perform auth.login_as(mine);
  set local role authenticated;
  begin
    perform * from claim_offer_by_token(token);
    raise exception 'FAIL 88a: the same link claimed a second booking';
  exception
    when insufficient_privilege then
      raise exception 'FAIL 88b: refused as not-yours rather than as already-taken';
    when others then
      if sqlstate <> 'SL012' then
        raise exception 'FAIL 88c: refused with % rather than SL012', sqlstate;
      end if;
  end;
  reset role;

  select count(*) into after_ from bookings where customer_id = mine;
  if before <> after_ then
    raise exception 'FAIL 88d: % bookings before, % after re-using the link', before, after_;
  end if;

  raise notice 'PASS 88: a claim link is good once, and says so rather than booking twice';
end
$$;
reset role;


-- ---------------------------------------------------------------------------
-- 89. A salon's photographs are its own. The path's first segment is the salon,
--     so uploading into somebody else's folder is the attack this has to stop —
--     a rival replacing a salon's cover photograph would be both trivial and
--     humiliating.
-- ---------------------------------------------------------------------------

do $$
declare
  mine   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';  -- owned by vendor A
  theirs uuid := 'bbbbbbbb-0000-0000-0000-000000000002';  -- owned by vendor B
  seen   integer;
begin
  perform auth.login_as('33333333-3333-3333-3333-333333333333');  -- vendor A
  set local role authenticated;

  -- Their own folder: allowed.
  insert into storage.objects (bucket_id, name)
  values ('salon-photos', mine || '/cover/one.jpg');

  -- Somebody else's: refused.
  begin
    insert into storage.objects (bucket_id, name)
    values ('salon-photos', theirs || '/cover/two.jpg');
    raise exception 'FAIL 89a: uploaded into another salon''s folder';
  exception
    when insufficient_privilege then null;
  end;

  -- And a path that names no salon at all cannot be used to sidestep it.
  begin
    insert into storage.objects (bucket_id, name)
    values ('salon-photos', 'cover/three.jpg');
    raise exception 'FAIL 89b: uploaded outside any salon''s folder';
  exception
    when insufficient_privilege then null;
    -- A single-segment path leaves foldername() empty, so the cast to uuid gets
    -- null and the policy is simply false. Postgres may report either.
    when others then
      if sqlstate not in ('22P02', '42501') then
        raise exception 'FAIL 89b: refused with % rather than a privilege error', sqlstate;
      end if;
  end;
  reset role;

  -- Vendor B may not take over the file vendor A just wrote, in either
  -- direction: not by editing it, and not by moving it into their own folder.
  perform auth.login_as('44444444-4444-4444-4444-444444444444');
  set local role authenticated;

  update storage.objects
     set name = theirs || '/cover/stolen.jpg'
   where name = mine || '/cover/one.jpg';
  if found then
    raise exception 'FAIL 89c: another salon moved a photograph into its own folder';
  end if;

  delete from storage.objects where name = mine || '/cover/one.jpg';
  if found then
    raise exception 'FAIL 89d: another salon deleted a photograph that was not theirs';
  end if;
  reset role;

  select count(*) into seen from storage.objects
   where name = mine || '/cover/one.jpg';
  if seen <> 1 then
    raise exception 'FAIL 89e: the photograph did not survive the attempts on it';
  end if;

  raise notice 'PASS 89: a salon writes photographs only into its own folder';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 90. Photographs are public to look at, because the catalogue renders for
--     visitors who are not signed in — and the bucket says so out loud rather
--     than relying on a flag nobody can see from here.
-- ---------------------------------------------------------------------------

do $$
declare
  visible integer;
  bucket  record;
begin
  select public, file_size_limit, allowed_mime_types into bucket
  from storage.buckets where id = 'salon-photos';

  if bucket is null then
    raise exception 'FAIL 90a: the bucket does not exist';
  end if;
  if not bucket.public then
    raise exception 'FAIL 90b: the bucket is private, so the catalogue cannot show it';
  end if;
  if bucket.file_size_limit is null or bucket.file_size_limit > 5 * 1024 * 1024 then
    raise exception 'FAIL 90c: no usable size limit (%), so a phone photo goes up raw',
      bucket.file_size_limit;
  end if;
  if bucket.allowed_mime_types is null
     or 'application/pdf' = any (bucket.allowed_mime_types)
     or not ('image/jpeg' = any (bucket.allowed_mime_types)) then
    raise exception 'FAIL 90d: the bucket accepts more than photographs: %',
      bucket.allowed_mime_types;
  end if;

  -- Photographs load for a signed-out visitor because the bucket is public
  -- (90b above) — public objects are served without consulting row-level
  -- security at all. What that visitor must NOT be able to do is enumerate the
  -- bucket: the folder names are salon ids, unpublished salons included, and
  -- 0013's read policy handed out exactly that. 0015 replaced it with one that
  -- lists a salon's own folder to its own owner.
  set local role anon;
  select count(*) into visible from storage.objects where bucket_id = 'salon-photos';
  reset role;

  if visible <> 0 then
    raise exception 'FAIL 90e: a signed-out visitor listed % object(s) in the bucket', visible;
  end if;

  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  select count(*) into visible from storage.objects where bucket_id = 'salon-photos';
  reset role;

  if visible < 1 then
    raise exception 'FAIL 90f: the salon cannot list its own photographs';
  end if;

  raise notice 'PASS 90: photographs are public to read, capped, images only, and the bucket is not listable';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 91. The salon writes its own diary: a walk-in with no account behind it is
--     filed under a name the owner typed, holds a chair like any other
--     appointment, and appears on the calendar it was written from.
--
--     The last of those is not obvious. salon_day() joined profiles on
--     customer_id, and an inner join drops a null one — a walk-in would have
--     been written, would have held its chair, and would have been invisible.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  vendor_a uuid := '33333333-3333-3333-3333-333333333333';
  day      date := test_day(500);
  at_time  timestamptz;
  made     record;
  row_     record;
  seen     integer;
  expected integer;
begin
  at_time := (day + time '12:00') at time zone 'Asia/Riyadh';

  perform auth.login_as(vendor_a);
  set local role authenticated;

  select * into made
  from create_walkin_booking(salon, null, array[service], at_time, '  Sara from the counter  ', '0500000009');

  if made.booking_id is null then
    raise exception 'FAIL 91a: the owner could not write a walk-in at all';
  end if;

  -- A chair was assigned, which is what puts it inside the no-double-booking
  -- constraint rather than beside it.
  if made.staff_id is null then
    raise exception 'FAIL 91b: the walk-in holds no chair, so it can be double-booked';
  end if;

  -- Priced from the salon's own service row, not from anything the caller
  -- said. Worked out from the table rather than written in here, which is the
  -- claim being made: the figure comes from the salon's prices.
  select round(net * 1.15)::integer into expected
  from (
    select round(s.price_halalas::numeric * (100 - s.discount_percent) / 100) as net
    from services s where s.id = service
  ) priced;

  if made.total_halalas <> expected then
    raise exception 'FAIL 91c: priced at % rather than the salon''s own % ',
      made.total_halalas, expected;
  end if;

  select * into row_ from salon_day(salon, day) where booking_id = made.booking_id;
  if row_ is null then
    raise exception 'FAIL 91d: the walk-in is invisible on the calendar it was written from';
  end if;
  if row_.customer_name <> 'Sara from the counter' then
    raise exception 'FAIL 91e: filed under % rather than the name the salon typed',
      coalesce(row_.customer_name, '<null>');
  end if;
  if not row_.is_walk_in then
    raise exception 'FAIL 91f: the calendar cannot tell a walk-in from an app booking';
  end if;
  if row_.services_en[1] is null then
    raise exception 'FAIL 91g: the walk-in has no services on it';
  end if;
  reset role;

  -- The chair is genuinely held. Asking for *that* person at that time is
  -- refused — the salon has other chairs by now, and a customer being offered
  -- one of those is right rather than wrong, so the check names the one Sara
  -- is sitting in.
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  begin
    perform create_booking(salon, made.staff_id, array[service], at_time);
    raise exception 'FAIL 91h: a customer was sold the chair the walk-in is in';
  exception
    when sqlstate 'SL003' then
      null;
  end;
  reset role;

  -- And the salon cannot double-book its own person either. This path names a
  -- staff member, so free_staff_for() is not consulted at all: the exclusion
  -- constraint is the whole of the protection, and this is what proves it is
  -- still there.
  perform auth.login_as(vendor_a);
  set local role authenticated;
  begin
    perform create_walkin_booking(salon, made.staff_id, array[service], at_time, 'Second Sara');
    raise exception 'FAIL 91i: the salon double-booked its own stylist';
  exception
    when exclusion_violation then
      null;
  end;
  reset role;

  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;

  -- And no customer can see it. It is the salon's record, not a shared one.
  select count(*) into seen from bookings where id = made.booking_id;
  if seen <> 0 then
    raise exception 'FAIL 91j: a customer can read the salon''s own diary entry';
  end if;
  reset role;

  raise notice 'PASS 91: a walk-in is filed under its name, holds a chair, and shows on the calendar';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 92. The only phone number a salon gets is the one it typed itself.
--
--     Guarantee 9 — a customer's contact details never reach the salon — met
--     the walk-in's phone number in salon_day(), and the tempting one-word
--     change is to coalesce the profile's phone beside it. This fails if
--     anybody makes it.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  vendor_a uuid := '33333333-3333-3333-3333-333333333333';
  cust_a   uuid := '11111111-1111-1111-1111-111111111111';
  day      date := test_day(501);
  walk_in  uuid;
  booked   uuid;
  row_     record;
begin
  -- The customer has filled in a phone number and a name on their profile.
  update profiles set phone = '+966500000001', full_name = 'Huda A.' where id = cust_a;

  perform auth.login_as(cust_a);
  set local role authenticated;
  select booking_id into booked
  from create_booking(salon, null, array[service], (day + time '12:00') at time zone 'Asia/Riyadh');
  reset role;

  perform auth.login_as(vendor_a);
  set local role authenticated;
  select booking_id into walk_in
  from create_walkin_booking(salon, null, array[service],
                             (day + time '15:00') at time zone 'Asia/Riyadh',
                             'Nora', '0501112233');

  select * into row_ from salon_day(salon, day) where booking_id = booked;
  if row_.customer_name <> 'Huda A.' then
    raise exception 'FAIL 92a: the salon cannot see the name the customer chose to give';
  end if;
  if row_.customer_phone is not null then
    raise exception 'FAIL 92b: the salon was handed a customer''s phone number: %',
      row_.customer_phone;
  end if;
  if row_.is_walk_in then
    raise exception 'FAIL 92c: an app booking is reported as a walk-in';
  end if;

  select * into row_ from salon_day(salon, day) where booking_id = walk_in;
  if row_.customer_phone <> '0501112233' then
    raise exception 'FAIL 92d: the salon cannot see the number it wrote down itself: %',
      coalesce(row_.customer_phone, '<null>');
  end if;
  reset role;

  raise notice 'PASS 92: a salon sees the number it typed, and never one from a profile';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 93. Only the salon's own owner may write into its diary. A rival salon and a
--     plain customer are both refused, so "the owner records it" is enforced
--     rather than assumed by the screen that calls it.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  vendor_b uuid := '44444444-4444-4444-4444-444444444444';
  cust_b   uuid := '22222222-2222-2222-2222-222222222222';
  at_time  timestamptz := (test_day(502) + time '12:00') at time zone 'Asia/Riyadh';
  refused  integer := 0;
begin
  perform auth.login_as(vendor_b);
  set local role authenticated;
  begin
    perform create_walkin_booking(salon, null, array[service], at_time, 'Not mine');
    raise exception 'FAIL 93a: a rival salon wrote a booking into this salon''s calendar';
  exception
    when insufficient_privilege then refused := refused + 1;
  end;
  reset role;

  perform auth.login_as(cust_b);
  set local role authenticated;
  begin
    perform create_walkin_booking(salon, null, array[service], at_time, 'Also not mine');
    raise exception 'FAIL 93b: a customer wrote a booking into a salon''s calendar';
  exception
    when insufficient_privilege then refused := refused + 1;
  end;

  -- And the table itself is still shut: 0008 revoked INSERT, so there is no way
  -- round the function.
  begin
    insert into bookings (reference, guest_name, salon_id, staff_id, starts_at, ends_at,
                          status, subtotal_halalas, total_halalas)
    values ('SL-FORGE', 'Forged', salon, 'dddddddd-0000-0000-0000-000000000001',
            at_time, at_time + interval '45 min', 'confirmed', 0, 0);
    raise exception 'FAIL 93c: a booking was inserted directly, bypassing the function';
  exception
    when insufficient_privilege then refused := refused + 1;
  end;
  reset role;

  if refused <> 3 then
    raise exception 'FAIL 93d: only % of the three attempts were refused', refused;
  end if;

  raise notice 'PASS 93: only the salon''s owner writes its walk-ins, and only through the function';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 94. Every booking belongs to somebody. A row with neither an account nor a
--     name is a record of nothing, and one with both raises a question about
--     which is right — so the schema refuses each, whoever is asking.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  staff_  uuid := 'dddddddd-0000-0000-0000-000000000001';
  at_time timestamptz := (test_day(503) + time '12:00') at time zone 'Asia/Riyadh';
  refused integer := 0;
begin
  begin
    insert into bookings (reference, salon_id, staff_id, starts_at, ends_at, status,
                          subtotal_halalas, total_halalas)
    values ('SL-NOBODY', salon, staff_, at_time, at_time + interval '45 min',
            'confirmed', 0, 0);
    raise exception 'FAIL 94a: a booking belonging to nobody was accepted';
  exception
    when check_violation then refused := refused + 1;
  end;

  begin
    insert into bookings (reference, customer_id, guest_name, salon_id, staff_id,
                          starts_at, ends_at, status, subtotal_halalas, total_halalas)
    values ('SL-BOTH', '11111111-1111-1111-1111-111111111111', 'And also Sara',
            salon, staff_, at_time, at_time + interval '45 min', 'confirmed', 0, 0);
    raise exception 'FAIL 94b: a booking with two people on it was accepted';
  exception
    when check_violation then refused := refused + 1;
  end;

  begin
    insert into bookings (reference, guest_name, salon_id, staff_id, starts_at, ends_at,
                          status, subtotal_halalas, total_halalas)
    values ('SL-BLANK', '   ', salon, staff_, at_time, at_time + interval '45 min',
            'confirmed', 0, 0);
    raise exception 'FAIL 94c: a booking filed under a blank name was accepted';
  exception
    when check_violation then refused := refused + 1;
  end;

  if refused <> 3 then
    raise exception 'FAIL 94: only % of the three malformed bookings were refused', refused;
  end if;

  raise notice 'PASS 94: a booking has an account or a name, never neither and never both';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- The second audit (0015). Every one of 95-106 was demonstrated against a
-- database *before* the fix and succeeded there; each is run again here against
-- a database with its own protection removed, and fails.
--
-- The shape they share: a row policy says whose row you may touch, and nothing
-- about what you may put in it, or whether the ids inside it are yours.
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- 95. A salon cannot walk into the catalogue by inserting itself verified.
--
--     THE CRITICAL ONE. 0004 stopped an owner *updating* those two columns;
--     INSERT was column-blind, so one request created a published salon with
--     no commercial registration ever seen. Registering normally must still
--     work, or the fix would have closed the front door of the vendor side.
-- ---------------------------------------------------------------------------

do $$
declare
  cust   uuid := '22222222-2222-2222-2222-222222222222';
  made   uuid;
  v      boolean;
  p      boolean;
begin
  perform auth.login_as(cust);
  set local role authenticated;

  begin
    insert into salons (owner_id, slug, name_en, name_ar, is_verified, is_published)
    values (cust, 'walk-in-live', 'Walked In', 'دخل', true, true);
    raise exception 'FAIL 95a: a new account published a salon with no verification';
  exception
    when insufficient_privilege then null;
  end;

  -- Even one flag on its own.
  begin
    insert into salons (owner_id, slug, name_en, name_ar, is_verified)
    values (cust, 'walk-in-verified', 'Half Way', 'نصف', true);
    raise exception 'FAIL 95b: a new account verified its own salon';
  exception
    when insufficient_privilege then null;
  end;

  -- Registering the honest way still works, and lands unverified.
  insert into salons (owner_id, slug, name_en, name_ar, cr_number)
  values (cust, 'honest-salon', 'Honest', 'صادق', '1010999995')
  returning id into made;

  select is_verified, is_published into v, p from salons where id = made;
  if v or p then
    raise exception 'FAIL 95c: a freshly registered salon was already live (% / %)', v, p;
  end if;
  reset role;

  delete from salons where id = made;

  raise notice 'PASS 95: a salon is registered unverified, and cannot insert itself otherwise';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 96. Verification is about a particular registration number. Changing it puts
--     the salon back in the queue rather than leaving a tick against a number
--     nobody checked.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  owner uuid := '33333333-3333-3333-3333-333333333333';
  v     boolean;
  p     boolean;
begin
  update salons set cr_number = '1010000001', is_verified = true, is_published = true
   where id = salon;

  perform auth.login_as(owner);
  set local role authenticated;
  update salons set cr_number = '9999999999' where id = salon;
  reset role;

  select is_verified, is_published into v, p from salons where id = salon;
  if v or p then
    raise exception 'FAIL 96: the number changed and the salon stayed verified (% / %)', v, p;
  end if;

  -- Put it back, since the assertions after this one need a live salon.
  update salons set is_verified = true, is_published = true where id = salon;

  raise notice 'PASS 96: changing the registration number sends a salon back for review';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 97. A booking's stylist must work at the booking's salon — whoever writes it.
--
--     The grant that let a customer move their own booking is gone (56i), and
--     this is the rule underneath it: even a path with the privilege cannot
--     put one salon's appointment in another salon's chair.
-- ---------------------------------------------------------------------------

do $$
declare
  salon_a uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  salon_b uuid := 'bbbbbbbb-0000-0000-0000-000000000002';
  theirs  uuid;
begin
  insert into staff (salon_id, name_en, name_ar, initials)
  values (salon_b, 'Rival', 'منافس', 'RV') returning id into theirs;

  -- As the database owner: no policy, no grant, nothing but the rule itself.
  begin
    insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                          status, subtotal_halalas, total_halalas)
    values ('SL-CROSS', '11111111-1111-1111-1111-111111111111', salon_a, theirs,
            '2026-12-01 10:00+03', '2026-12-01 11:00+03', 'confirmed', 100, 100);
    raise exception 'FAIL 97: a booking was written into another salon''s chair';
  exception
    when insufficient_privilege then null;
  end;

  raise notice 'PASS 97: a booking can only occupy a chair at its own salon';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 98. Reassigning is the salon's, is bounded to its own team, and never leaves
--     an appointment without a chair — which is the state 0008 closed.
-- ---------------------------------------------------------------------------

do $$
declare
  salon_a uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  salon_b uuid := 'bbbbbbbb-0000-0000-0000-000000000002';
  owner_a uuid := '33333333-3333-3333-3333-333333333333';
  owner_b uuid := '44444444-4444-4444-4444-444444444444';
  layla   uuid := 'dddddddd-0000-0000-0000-000000000001';
  theirs  uuid;
  bk      uuid;
  got     uuid;
begin
  select id into theirs from staff where salon_id = salon_b limit 1;

  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-REASSIGN', '11111111-1111-1111-1111-111111111111', salon_a, layla,
          '2026-12-02 10:00+03', '2026-12-02 11:00+03', 'confirmed', 100, 100)
  returning id into bk;

  -- A rival salon cannot touch it.
  perform auth.login_as(owner_b);
  set local role authenticated;
  begin
    perform reassign_appointment(bk, theirs);
    raise exception 'FAIL 98a: a rival salon reassigned this salon''s appointment';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  perform auth.login_as(owner_a);
  set local role authenticated;

  -- Nor can its own owner hand it to somebody who does not work there. Either
  -- refusal counts: the function checks it, and assertion 97's trigger checks
  -- it again underneath — deliberately, so a path that forgets is still safe.
  begin
    perform reassign_appointment(bk, theirs);
    raise exception 'FAIL 98b: an appointment was handed to another salon''s stylist';
  exception
    when sqlstate 'SL003' or insufficient_privilege then null;
  end;

  -- "Anyone" assigns somebody rather than clearing the chair.
  select reassign_appointment(bk, null) into got;
  reset role;

  if got is null then
    raise exception 'FAIL 98c: reassigning to "anyone" left the appointment with no chair';
  end if;

  select staff_id into got from bookings where id = bk;
  if got is null then
    raise exception 'FAIL 98d: the booking ended up outside the no-double-booking constraint';
  end if;

  raise notice 'PASS 98: only the salon reassigns, only to its own team, and never to nobody';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 99. One salon cannot take another's stylist off sale.
--
--     time_off carried a salon_id and a staff_id and never compared them. The
--     row was accepted, available_slots() ignored it (it scopes by salon) and
--     create_booking() honoured it (it did not) — so customers were offered
--     times that were then refused, for as long as the row lasted.
-- ---------------------------------------------------------------------------

do $$
declare
  salon_b uuid := 'bbbbbbbb-0000-0000-0000-000000000002';
  owner_b uuid := '44444444-4444-4444-4444-444444444444';
  layla   uuid := 'dddddddd-0000-0000-0000-000000000001';
begin
  perform auth.login_as(owner_b);
  set local role authenticated;

  begin
    insert into time_off (salon_id, staff_id, starts_at, ends_at, reason)
    values (salon_b, layla, now(), now() + interval '30 days', 'sabotage');
    raise exception 'FAIL 99: one salon blocked out another salon''s stylist';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  raise notice 'PASS 99: time off can only name a stylist of its own salon';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 100. One salon cannot make another's services unbookable.
--
--      staff_services means "only these people may do this service". Its policy
--      asked whether you owned the *stylist*, never whether the *service* was
--      yours — so linking your own stylist to a rival's service left nobody at
--      that rival qualified to do it, and every booking failed with "nobody is
--      free".
-- ---------------------------------------------------------------------------

do $$
declare
  owner_b  uuid := '44444444-4444-4444-4444-444444444444';
  salon_b  uuid := 'bbbbbbbb-0000-0000-0000-000000000002';
  their_service uuid := 'cccccccc-0000-0000-0000-000000000001';
  mine     uuid;
begin
  select id into mine from staff where salon_id = salon_b limit 1;

  perform auth.login_as(owner_b);
  set local role authenticated;

  begin
    insert into staff_services (staff_id, service_id) values (mine, their_service);
    raise exception 'FAIL 100: one salon narrowed another salon''s service to its own staff';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  raise notice 'PASS 100: a stylist can only be linked to their own salon''s services';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 101. A review cannot arrive with the salon's answer already written in it.
--
--      0006 revoked UPDATE and 0007 made replying a function, so this looked
--      closed. INSERT was still column-blind: a one-star review could carry a
--      reply in the salon's name, and replied_at so it looked answered.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  cust  uuid := '11111111-1111-1111-1111-111111111111';
  bk    uuid;
begin
  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-REVIEWED', cust, salon, 'dddddddd-0000-0000-0000-000000000001',
          now() - interval '2 days', now() - interval '2 days' + interval '1 hour',
          'completed', 100, 100)
  returning id into bk;

  perform auth.login_as(cust);
  set local role authenticated;

  begin
    insert into reviews (booking_id, salon_id, customer_id, rating, body, reply, replied_at)
    values (bk, salon, cust, 1, 'awful', 'We agree, we are awful', now());
    raise exception 'FAIL 101a: a customer wrote the salon''s reply for it';
  exception
    when insufficient_privilege then null;
  end;

  -- Leaving an honest review still works.
  insert into reviews (booking_id, salon_id, customer_id, rating, body)
  values (bk, salon, cust, 4, 'good');
  reset role;

  raise notice 'PASS 101: a review carries the customer''s words only, and still can';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 102. A photograph row cannot point into another salon's folder. The storage
--      rules were already right (89); the row that names the file was not.
-- ---------------------------------------------------------------------------

do $$
declare
  salon_b uuid := 'bbbbbbbb-0000-0000-0000-000000000002';
  owner_b uuid := '44444444-4444-4444-4444-444444444444';
begin
  perform auth.login_as(owner_b);
  set local role authenticated;

  begin
    insert into salon_media (salon_id, storage_path, is_cover)
    values (salon_b, 'aaaaaaaa-0000-0000-0000-000000000001/cover/theirs.jpg', true);
    raise exception 'FAIL 102: a salon listed a rival''s photograph as its own cover';
  exception
    when check_violation then null;
  end;

  -- Its own folder is fine.
  insert into salon_media (salon_id, storage_path)
  values (salon_b, salon_b::text || '/gallery/mine.jpg');
  reset role;

  raise notice 'PASS 102: a photograph row can only name a file in its own salon''s folder';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 103. Nothing a person types is unbounded. The catalogue every visitor
--      downloads on the home screen is built out of these columns.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  owner uuid := '33333333-3333-3333-3333-333333333333';
  n     integer;
begin
  perform auth.login_as(owner);
  set local role authenticated;

  begin
    update salons set name_en = repeat('x', 100000) where id = salon;
    raise exception 'FAIL 103a: a one-hundred-thousand-character salon name was accepted';
  exception
    when check_violation then null;
  end;

  begin
    update services set name_en = repeat('x', 5000)
     where salon_id = salon and id = 'cccccccc-0000-0000-0000-000000000001';
    raise exception 'FAIL 103b: an unbounded service name was accepted';
  exception
    when check_violation then null;
  end;
  reset role;

  select length(name_en) into n from salons where id = salon;
  if n > 80 then
    raise exception 'FAIL 103c: the salon name grew anyway (% characters)', n;
  end if;

  raise notice 'PASS 103: free text is bounded, so one row cannot bloat the catalogue';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 104. One account cannot hold a salon's whole day.
--
--      Nothing is paid, so without a cap an account books every slot for free
--      and simply does not turn up. Deposits are the real answer and need
--      payments; this is what can be done before then.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  cust    uuid := '22222222-2222-2222-2222-222222222222';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  day     date := test_day(600);
  made    integer := 0;
  t       time := '12:00';
begin
  perform auth.login_as(cust);
  set local role authenticated;

  for i in 1..5 loop
    begin
      perform create_booking(salon, null, array[service],
        ((day + t) at time zone 'Asia/Riyadh'));
      made := made + 1;
    exception
      when sqlstate 'SL006' then exit;
    end;
    t := t + interval '90 min';
  end loop;
  reset role;

  if made <> 3 then
    raise exception 'FAIL 104: one account made % bookings at one salon in a day, expected 3', made;
  end if;

  raise notice 'PASS 104: one account cannot book out a salon''s day';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 105. A salon still awaiting review answers nothing about its day.
--
--      available_slots() is open to anon on purpose — browsing is ungated — and
--      never asked whether the salon was published, so an unpublished salon's
--      opening hours and booking shape were readable by anyone holding its id.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  owner   uuid := '33333333-3333-3333-3333-333333333333';
  seen    bigint;
begin
  update salons set is_published = false where id = salon;

  perform set_config('request.jwt.claims', '', true);
  set local role anon;
  select count(*) into seen from available_slots(salon, test_day(601), 45, null);
  reset role;

  if seen <> 0 then
    raise exception 'FAIL 105a: a visitor read % slots of a salon under review', seen;
  end if;

  -- Its own owner still sees it, or the portal would go blank before approval.
  perform auth.login_as(owner);
  set local role authenticated;
  select count(*) into seen from available_slots(salon, test_day(601), 45, null);
  reset role;

  if seen = 0 then
    raise exception 'FAIL 105b: the owner cannot see their own salon''s availability';
  end if;

  update salons set is_published = true where id = salon;

  perform set_config('request.jwt.claims', '', true);
  set local role anon;
  select count(*) into seen from available_slots(salon, test_day(601), 45, null);
  reset role;

  if seen = 0 then
    raise exception 'FAIL 105c: a published salon stopped offering times';
  end if;

  raise notice 'PASS 105: availability is answered for a public salon, or to its owner, and nobody else';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 106. A commercial registration number is not public.
--
--      SELECT is column-blind too, and the catalogue asked for `select *`, so
--      every signed-out visitor was handed each salon's CR number. Revoked from
--      signed-in accounts as well, because signup is open — "signed in" is not
--      a filter. The owner reads their own through a function.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  owner uuid := '33333333-3333-3333-3333-333333333333';
  other uuid := '22222222-2222-2222-2222-222222222222';
  got   text;
  n     bigint;
begin
  perform set_config('request.jwt.claims', '', true);
  set local role anon;
  begin
    select cr_number into got from salons where id = salon;
    raise exception 'FAIL 106a: a signed-out visitor read a commercial registration number';
  exception
    when insufficient_privilege then null;
  end;

  -- The catalogue itself must still load for that visitor.
  select count(*) into n from salons where is_published;
  if n = 0 then
    raise exception 'FAIL 106b: the catalogue stopped loading for signed-out visitors';
  end if;
  reset role;

  perform auth.login_as(other);
  set local role authenticated;
  begin
    select cr_number into got from salons where id = salon;
    raise exception 'FAIL 106c: any signed-in account read another salon''s registration number';
  exception
    when insufficient_privilege then null;
  end;

  -- And a stranger cannot get it through the function either.
  select my_salon_cr(salon) into got;
  if got is not null then
    raise exception 'FAIL 106d: the function handed a stranger the number (%)', got;
  end if;
  reset role;

  perform auth.login_as(owner);
  set local role authenticated;
  select my_salon_cr(salon) into got;
  reset role;

  if got is null then
    raise exception 'FAIL 106e: the owner cannot read their own registration number';
  end if;

  raise notice 'PASS 106: a registration number reaches its own salon''s owner and nobody else';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 107. Deleting an account removes the person and keeps the salon's record.
--
--      Required by both app stores, and the plainest reading of PDPL. The
--      difficulty is that these are two different things wearing one word: the
--      person is theirs to erase, the appointment is the salon's record of its
--      own day. 0014's nullable customer_id is what lets the second survive the
--      first.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  layla    uuid := 'dddddddd-0000-0000-0000-000000000001';
  leaver   uuid := '66666666-6666-6666-6666-666666666666';
  past_b   uuid;
  future_b uuid;
  got      record;
  n        integer;
begin
  insert into auth.users (id, phone) values (leaver, '+966500000066');
  update profiles set full_name = 'Leaving Soon', phone = '+966500000066' where id = leaver;

  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-GONE1', leaver, salon, layla,
          now() - interval '9 days', now() - interval '9 days' + interval '1 hour',
          'completed', 20000, 23000)
  returning id into past_b;

  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-GONE2', leaver, salon, layla,
          now() + interval '9 days', now() + interval '9 days' + interval '1 hour',
          'confirmed', 20000, 23000)
  returning id into future_b;

  insert into push_subscriptions (profile_id, endpoint, p256dh, auth)
  values (leaver, 'https://fcm.googleapis.com/fcm/send/leaver', 'k', 'a');

  perform auth.login_as(leaver);
  set local role authenticated;
  perform delete_my_account();
  reset role;

  -- The account is gone, identity and all.
  select count(*) into n from auth.users where id = leaver;
  if n <> 0 then
    raise exception 'FAIL 107a: the sign-in identity survived the deletion';
  end if;
  select count(*) into n from profiles where id = leaver;
  if n <> 0 then
    raise exception 'FAIL 107b: the profile survived the deletion';
  end if;
  select count(*) into n from push_subscriptions where profile_id = leaver;
  if n <> 0 then
    raise exception 'FAIL 107c: their devices would still be sent notifications';
  end if;

  -- The salon keeps what it did, with nobody attached to it.
  select customer_id, guest_name, total_halalas, status, anonymised_at
    into got from bookings where id = past_b;
  if got is null then
    raise exception 'FAIL 107d: the salon lost its record of an appointment it kept';
  end if;
  if got.customer_id is not null or got.guest_name <> 'SL-GONE1' then
    raise exception 'FAIL 107e: the person is still on the booking (% / %)',
      got.customer_id, got.guest_name;
  end if;
  if got.total_halalas <> 23000 or got.status <> 'completed' then
    raise exception 'FAIL 107f: the salon''s own figures were rewritten';
  end if;
  if got.anonymised_at is null then
    raise exception 'FAIL 107g: nothing records that this was emptied, or when';
  end if;

  -- And what was still to come was called off, so the chair went back on sale.
  select status into got from bookings where id = future_b;
  if got.status <> 'cancelled' then
    raise exception 'FAIL 107h: an upcoming appointment was left standing (%)', got.status;
  end if;

  raise notice 'PASS 107: deleting an account removes the person and leaves the salon its record';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 108. A deleted customer's history is not mistaken for a walk-in, and the
--      salon still sees nothing about the person.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  owner uuid := '33333333-3333-3333-3333-333333333333';
  row_  record;
  day_  date;
begin
  select (starts_at at time zone 'Asia/Riyadh')::date into day_
  from bookings where reference = 'SL-GONE1';

  perform auth.login_as(owner);
  set local role authenticated;
  select * into row_ from salon_day(salon, day_) where reference = 'SL-GONE1';
  reset role;

  if row_ is null then
    raise exception 'FAIL 108a: the appointment vanished from the salon''s own calendar';
  end if;
  if row_.is_walk_in then
    raise exception 'FAIL 108b: a departed customer''s booking is shown as a walk-in';
  end if;
  if row_.customer_phone is not null then
    raise exception 'FAIL 108c: a phone number survived the deletion: %', row_.customer_phone;
  end if;
  if row_.customer_name <> 'SL-GONE1' then
    raise exception 'FAIL 108d: the salon still sees a name (%)', row_.customer_name;
  end if;

  raise notice 'PASS 108: an emptied booking reads as history, not as a walk-in';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 109. An account that owns a salon is refused, and nothing is half-done.
--
--      A salon holds other people's appointments, its staff, its photographs
--      and a registration somebody checked. Deleting the owner would orphan all
--      of it. The refusal has to leave the account exactly as it was.
-- ---------------------------------------------------------------------------

do $$
declare
  owner uuid := '33333333-3333-3333-3333-333333333333';
  n     integer;
begin
  perform auth.login_as(owner);
  set local role authenticated;
  begin
    perform delete_my_account();
    raise exception 'FAIL 109a: a salon owner deleted their account, orphaning the salon';
  exception
    when sqlstate 'SL007' then null;
  end;
  reset role;

  select count(*) into n from profiles where id = owner;
  if n <> 1 then
    raise exception 'FAIL 109b: the refusal still removed the account';
  end if;
  select count(*) into n from salons where owner_id = owner;
  if n = 0 then
    raise exception 'FAIL 109c: the salon was lost anyway';
  end if;

  -- And a signed-out visitor cannot call it at all.
  perform set_config('request.jwt.claims', '', true);
  set local role anon;
  begin
    perform delete_my_account();
    raise exception 'FAIL 109d: an anonymous caller reached the deletion function';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  raise notice 'PASS 109: an owner is refused, the refusal changes nothing, and anon cannot call it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 110. The cap holds when a booking is moved, not only when it is made.
--
--      0015 capped an account at three of a salon's slots in one day, and
--      counted only at INSERT. reschedule_booking() moves a booking to any day,
--      so three on Monday plus three moved onto Monday was six — the rule read
--      as enforced and was not. Found by attacking the functions rather than
--      the tables.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  -- A fresh account: the fixtures' customers have upcoming bookings from
  -- earlier assertions and would meet the twelve-in-total cap on the way in.
  cust    uuid := '88888888-8888-8888-8888-888888888888';
  day     date := test_day(700);
  spare   date := test_day(701);
  bk      uuid;
  moved   integer := 0;
  n       integer;
  t       time := '12:00';
begin
  insert into auth.users (id, phone) values (cust, '+966500000088');

  perform auth.login_as(cust);
  set local role authenticated;

  -- Fill the day to the cap, the honest way.
  for i in 1..3 loop
    perform create_booking(salon, null, array[service], ((day + t) at time zone 'Asia/Riyadh'));
    t := t + interval '90 min';
  end loop;

  -- Then try to walk around it: book elsewhere and move them across.
  t := '12:00';
  for i in 1..2 loop
    select booking_id into bk
    from create_booking(salon, null, array[service], ((spare + t) at time zone 'Asia/Riyadh'));
    begin
      perform reschedule_booking(bk, ((day + (t + interval '5 hours')) at time zone 'Asia/Riyadh'));
      moved := moved + 1;
    exception
      when sqlstate 'SL006' then null;
    end;
    t := t + interval '90 min';
  end loop;
  reset role;

  if moved > 0 then
    raise exception 'FAIL 110a: % booking(s) were moved onto a day already at the cap', moved;
  end if;

  select count(*) into n
  from bookings
  where customer_id = cust and salon_id = salon
    and status in ('pending', 'confirmed')
    and (starts_at at time zone 'Asia/Riyadh')::date = day;

  if n <> 3 then
    raise exception 'FAIL 110b: % bookings on one day at one salon, expected 3', n;
  end if;

  -- And an ordinary move, onto a day with room, still works — the cap must not
  -- have become "no rescheduling".
  perform auth.login_as(cust);
  set local role authenticated;
  select id into bk from bookings
   where customer_id = cust and (starts_at at time zone 'Asia/Riyadh')::date = spare
     and status in ('pending', 'confirmed')
   limit 1;
  perform reschedule_booking(bk, ((spare + time '16:00') at time zone 'Asia/Riyadh'));
  reset role;

  raise notice 'PASS 110: the cap counts when a booking moves, and moving is still possible';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 111. A push endpoint is an address, not a proof.
--
--      register_push_device() upserts on the endpoint and hands it to the
--      caller, which it must: one browser has one endpoint, so a shared phone
--      follows whoever signed in last. It asked for nothing but the URL though,
--      so anybody holding one could take it — stopping the owner's own seat
--      offers and sending their own to somebody else's phone. The keys are what
--      separate the two cases.
-- ---------------------------------------------------------------------------

do $$
declare
  mine   uuid := '11111111-1111-1111-1111-111111111111';
  theirs uuid := '22222222-2222-2222-2222-222222222222';
  url    text := 'https://fcm.googleapis.com/fcm/send/shared-browser';
  holder uuid;
begin
  perform auth.login_as(mine);
  set local role authenticated;
  perform register_push_device(url, 'real-key', 'real-auth', 'web');
  reset role;

  -- Somebody who has only overheard the address gets nowhere.
  perform auth.login_as(theirs);
  set local role authenticated;
  begin
    perform register_push_device(url, 'guessed', 'guessed', 'web');
    raise exception 'FAIL 111a: an account took over a device knowing only its address';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  select profile_id into holder from push_subscriptions where endpoint = url;
  if holder <> mine then
    raise exception 'FAIL 111b: the device changed hands anyway';
  end if;

  -- The browser itself still hands over, because a shared phone must: same
  -- endpoint, same keys, new person signed in.
  perform auth.login_as(theirs);
  set local role authenticated;
  perform register_push_device(url, 'real-key', 'real-auth', 'web');
  reset role;

  select profile_id into holder from push_subscriptions where endpoint = url;
  if holder <> theirs then
    raise exception 'FAIL 111c: a shared browser could not follow whoever signed in';
  end if;

  raise notice 'PASS 111: a device follows its keys, not whoever knows its address';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 112. Neither side of a booking can touch what Saloni is owed.
--
--      Same shape as the money columns 0006 closed, for the same reason: a
--      policy says whose row, never what is in it. A customer who could zero
--      commission_halalas costs Saloni nothing directly — but a salon owner
--      who could is writing their own invoice.
-- ---------------------------------------------------------------------------

do $$
begin
  if has_column_privilege('authenticated', 'bookings', 'commission_halalas', 'UPDATE')
     or has_column_privilege('authenticated', 'bookings', 'commission_bps', 'UPDATE') then
    raise exception 'FAIL 112a: authenticated can rewrite a booking''s commission';
  end if;

  if has_table_privilege('authenticated', 'bookings', 'INSERT') then
    raise exception 'FAIL 112b: authenticated can insert a booking, so it can state its own commission';
  end if;

  raise notice 'PASS 112: the commission on a booking is not writable from the browser';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 113. A salon's rate is neither readable nor settable by the salon.
--
--      Revenue. An owner who could write it would write zero, and one who
--      could read a rival's would learn what deal a competitor negotiated.
--      Closed the way cr_number is (0015): the column is in no grant at all,
--      so this fails the moment somebody adds it to one.
-- ---------------------------------------------------------------------------

do $$
begin
  if has_column_privilege('authenticated', 'salons', 'commission_bps', 'UPDATE')
     or has_column_privilege('authenticated', 'salons', 'commission_bps', 'INSERT') then
    raise exception 'FAIL 113a: a salon owner can set their own commission rate';
  end if;

  if has_column_privilege('authenticated', 'salons', 'commission_bps', 'SELECT')
     or has_column_privilege('anon', 'salons', 'commission_bps', 'SELECT') then
    raise exception 'FAIL 113b: a salon''s commission rate is readable from the browser';
  end if;

  raise notice 'PASS 113: a salon''s rate is not the salon''s to read or set';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 114. A customer's booking carries commission; a walk-in carries none.
--
--      The second half is the decision worth protecting. Commission pays for
--      introducing a customer, and a walk-in is the salon's own customer at
--      its own counter. Charge for it and the salon stops recording walk-ins
--      to dodge the fee — which puts the calendar back to selling hours
--      somebody is already sitting in. If a later change starts charging for
--      them, this fails rather than quietly costing Saloni its data.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service  uuid := 'cccccccc-0000-0000-0000-000000000001';
  booked   uuid;
  walked   uuid;
  bps      integer;
  amount   integer;
  gross    integer;
begin
  -- Deliberately derived from the booking's own stored total rather than from
  -- a hardcoded figure: earlier assertions reprice this service, and a number
  -- written in here would be testing which of them ran last. The guarantee is
  -- the relationship — commission is the salon's rate applied to the GROSS
  -- total, VAT included, which is the owner's deliberate choice (0018's
  -- header). Taking it on the net instead would yield a visibly smaller
  -- number and fail here.
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select c.booking_id into booked
  from create_booking(salon, null, array[service],
                      (test_day(800) + time '12:00') at time zone 'Asia/Riyadh') c;
  reset role;

  select b.commission_bps, b.commission_halalas, b.total_halalas
    into bps, amount, gross
  from bookings b where b.id = booked;

  if bps <> 500 then
    raise exception 'FAIL 114a: the booking did not take the salon''s rate (got %)', bps;
  end if;

  if coalesce(gross, 0) <= 0 then
    raise exception 'FAIL 114b: the booking has no gross total to charge on (got %)', gross;
  end if;

  if amount <> round(gross::numeric * 500 / 10000)::integer then
    raise exception 'FAIL 114c: commission is not 5%% of the gross total (% on %)', amount, gross;
  end if;

  -- The salon's own diary entry, for somebody Saloni never introduced.
  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  select w.booking_id into walked
  from create_walkin_booking(salon, null, array[service],
                             (test_day(801) + time '12:00') at time zone 'Asia/Riyadh',
                             'Counter Customer') w;
  reset role;

  select b.commission_bps, b.commission_halalas into bps, amount
  from bookings b where b.id = walked;

  if bps <> 0 or amount <> 0 then
    raise exception 'FAIL 114d: a walk-in was charged commission (% bps, %)', bps, amount;
  end if;

  raise notice 'PASS 114: a booking carries commission, a walk-in carries none';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 115. A statement reaches its own salon and Saloni, and nobody else.
--
--      And it counts what happened, not what was booked: only 'completed'.
--      A cancellation and a no-show are worth nothing because no service was
--      given, and an appointment still in the future has not happened yet.
--      Billing on anything wider would be billing for work nobody did.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  service uuid := 'cccccccc-0000-0000-0000-000000000001';
  booked  uuid;
  owed    bigint;
  seen    integer;
  due     integer;
  window_from timestamptz := (test_day(802) + time '00:00') at time zone 'Asia/Riyadh';
  window_to   timestamptz := (test_day(802) + time '23:59') at time zone 'Asia/Riyadh';
begin
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  select c.booking_id into booked
  from create_booking(salon, null, array[service],
                      (test_day(802) + time '12:00') at time zone 'Asia/Riyadh') c;
  reset role;

  select b.commission_halalas into due from bookings b where b.id = booked;

  -- A rival salon may not read it.
  perform auth.login_as('44444444-4444-4444-4444-444444444444');
  set local role authenticated;
  begin
    perform commission_statement(salon, window_from, window_to);
    raise exception 'FAIL 115a: a rival salon read another salon''s statement';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  -- Nor may a plain customer.
  perform auth.login_as('22222222-2222-2222-2222-222222222222');
  set local role authenticated;
  begin
    perform commission_statement(salon, window_from, window_to);
    raise exception 'FAIL 115b: a customer read a salon''s statement';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  -- Confirmed but not yet completed: nothing is owed on it.
  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  select s.commission_halalas, s.bookings_count into owed, seen
  from commission_statement(salon, window_from, window_to) s;
  reset role;

  if seen <> 0 or owed <> 0 then
    raise exception 'FAIL 115c: an appointment that has not happened was billed (% for %)', owed, seen;
  end if;

  -- The salon runs the appointment and marks it done. Now it is owed.
  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  update bookings set status = 'completed' where id = booked;

  select s.commission_halalas, s.bookings_count into owed, seen
  from commission_statement(salon, window_from, window_to) s;
  reset role;

  if seen <> 1 or owed <> due then
    raise exception 'FAIL 115d: the completed visit was not billed correctly (% for %, expected %)',
      owed, seen, due;
  end if;

  raise notice 'PASS 115: a statement bills completed visits, to the two people entitled to see it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 116. Only a salon's own owner closes it.
--
--      Closing takes a business out of the catalogue, cancels its appointments
--      and detaches its owner. A rival who could do it could destroy a
--      competitor with one call, so the guard is the whole boundary — the
--      function is security definer and RLS does not filter it.
-- ---------------------------------------------------------------------------

do $$
declare
  salon uuid := 'bbbbbbbb-0000-0000-0000-000000000002';  -- vendor B's
  still integer;
begin
  -- A rival salon owner.
  perform auth.login_as('33333333-3333-3333-3333-333333333333');
  set local role authenticated;
  begin
    perform close_my_salon(salon);
    raise exception 'FAIL 116a: a rival salon closed somebody else''s business';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  -- And a plain customer.
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  begin
    perform close_my_salon(salon);
    raise exception 'FAIL 116b: a customer closed a salon';
  exception
    when insufficient_privilege then null;
  end;
  reset role;

  select count(*) into still from salons
   where id = salon and closed_at is null and owner_id is not null;
  if still <> 1 then
    raise exception 'FAIL 116c: the salon was closed anyway';
  end if;

  raise notice 'PASS 116: only a salon''s own owner closes it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 117. Closing empties the queue, calls off what is to come, and keeps the past.
--
--      A check was written here claiming the ORDER of operations mattered —
--      that clearing the queue before cancelling stops closing handing out
--      seats at a salon that is shutting. It could not fail: the offer and its
--      queued push both cascade from the entry, and the whole thing is one
--      transaction, so both orders commit the same state. It was removed
--      rather than left looking like a guarantee. What remains is the outcome,
--      which is real: nobody waiting, nothing upcoming, and the past intact.
-- ---------------------------------------------------------------------------

do $$
declare
  salon    uuid := 'bbbbbbbb-0000-0000-0000-000000000002';
  owner    uuid := '44444444-4444-4444-4444-444444444444';
  customer uuid := '11111111-1111-1111-1111-111111111111';
  svc      uuid;
  stf      uuid;
  past     uuid;
  soon     uuid;
  row_     record;
  queued   integer;
begin
  -- Vendor B has no fixtures of its own; give it enough to close.
  insert into services (salon_id, name_en, name_ar, duration_minutes, price_halalas)
  values (salon, 'Cut', 'قص', 30, 10000) returning id into svc;
  insert into staff (salon_id, name_en, name_ar, initials)
  values (salon, 'Noura', 'نورة', 'N') returning id into stf;
  insert into working_hours (salon_id, day_of_week, opens_at, closes_at)
  select salon, d, time '10:00', time '23:00' from generate_series(0, 6) d;

  -- One visit already had, and one still to come.
  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-CLOSE1', customer, salon, stf,
          now() - interval '9 days', now() - interval '9 days' + interval '30 min',
          'completed', 10000, 11500)
  returning id into past;

  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-CLOSE2', customer, salon, stf,
          (test_day(810) + time '12:00') at time zone 'Asia/Riyadh',
          (test_day(810) + time '12:30') at time zone 'Asia/Riyadh',
          'confirmed', 10000, 11500)
  returning id into soon;

  -- And somebody waiting, who must not still be waiting afterwards.
  insert into waitlist_entries (customer_id, salon_id, requested_date, status)
  values ('22222222-2222-2222-2222-222222222222', salon, test_day(810), 'waiting');

  perform auth.login_as(owner);
  set local role authenticated;
  perform close_my_salon(salon);
  reset role;

  select * into row_ from salons where id = salon;
  if row_.closed_at is null then
    raise exception 'FAIL 117a: the salon was not marked closed';
  end if;
  if row_.owner_id is not null then
    raise exception 'FAIL 117b: the salon still has an owner, so its owner still cannot leave';
  end if;
  if row_.is_published then
    raise exception 'FAIL 117c: a closed salon is still in the catalogue';
  end if;

  if (select status from bookings where id = soon) <> 'cancelled' then
    raise exception 'FAIL 117d: an appointment still to come survived the closure';
  end if;

  -- The past is the customer's record of their own appointment. It stays.
  if (select status from bookings where id = past) <> 'completed' then
    raise exception 'FAIL 117e: a visit that already happened was rewritten';
  end if;

  select count(*) into queued from waitlist_entries where salon_id = salon;
  if queued <> 0 then
    raise exception 'FAIL 117f: somebody is still queued at a closed salon (%)', queued;
  end if;

  if exists (select 1 from services where salon_id = salon and not is_archived) then
    raise exception 'FAIL 117g: a closed salon still offers services';
  end if;

  raise notice 'PASS 117: closing clears the queue, calls off what is to come, and keeps the past';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 118. And then the owner can actually leave.
--
--      The whole point. 0016 refuses an account that owns a salon, and until
--      0019 there was no way out of that — which reads to a store reviewer as
--      a missing account-deletion requirement. Closing releases the account
--      with no change to delete_my_account() at all, because it finds no salon.
-- ---------------------------------------------------------------------------

do $$
declare
  owner uuid := '44444444-4444-4444-4444-444444444444';
  left_ integer;
begin
  perform auth.login_as(owner);
  set local role authenticated;
  -- Caught so the refusal reports itself rather than escaping as a bare
  -- SL007: "this account owns a salon" from inside the one assertion that
  -- exists to prove it no longer does is a confusing way to fail.
  begin
    perform delete_my_account();
  exception
    when others then
      raise exception 'FAIL 118a: a former owner still cannot delete their account (%)', sqlerrm;
  end;
  reset role;

  select count(*) into left_ from profiles where id = owner;
  if left_ <> 0 then
    raise exception 'FAIL 118b: the account survived, so closing did not release it';
  end if;

  -- The business it used to run is still there, ownerless, with its records.
  if not exists (select 1 from salons
                 where id = 'bbbbbbbb-0000-0000-0000-000000000002'
                   and closed_at is not null and owner_id is null) then
    raise exception 'FAIL 118c: the closed salon went with its owner';
  end if;

  if not exists (select 1 from bookings
                 where reference = 'SL-CLOSE1' and status = 'completed') then
    raise exception 'FAIL 118d: the salon''s record of a day it worked went too';
  end if;

  raise notice 'PASS 118: closing a salon is what lets its owner delete their account';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 119. Closing records who did it, and tells only them.
--
--      0019 severed every link between the person and the salon, which is what
--      releases the account — and left the portal unable to tell "just closed
--      one" from "never had one", so it showed a sample salon and called it
--      not-owned-yet. closed_by restores the link as a record of an action.
--      It must grant nothing and reach nobody else.
-- ---------------------------------------------------------------------------

do $$
declare
  salon  uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
  owner  uuid := '33333333-3333-3333-3333-333333333333';
  rival  uuid := '11111111-1111-1111-1111-111111111111';
  got    record;
  seen   integer;
begin
  perform auth.login_as(owner);
  set local role authenticated;
  perform close_my_salon(salon);
  reset role;

  -- The person who closed it is told what and when.
  perform auth.login_as(owner);
  set local role authenticated;
  select * into got from my_closed_salon();
  reset role;

  if got.name_en is null then
    raise exception 'FAIL 119a: the person who closed a salon is told nothing about it';
  end if;
  if got.closed_at is null then
    raise exception 'FAIL 119b: no date came back, so the portal cannot say when';
  end if;

  -- Nobody else is.
  perform auth.login_as(rival);
  set local role authenticated;
  select count(*) into seen from my_closed_salon();
  reset role;

  if seen <> 0 then
    raise exception 'FAIL 119c: somebody else read which salon this account closed';
  end if;

  -- And it grants nothing: the salon still has no owner, so it cannot be
  -- managed, published or reopened by the person named in closed_by.
  if (select owner_id from salons where id = salon) is not null then
    raise exception 'FAIL 119d: recording who closed it re-attached an owner';
  end if;

  if is_salon_owner(salon) then
    raise exception 'FAIL 119e: closed_by made somebody the owner again';
  end if;

  raise notice 'PASS 119: closing records who did it, grants them nothing, and tells only them';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 120. closed_by is not readable from the browser, and goes with the person.
--
--      Same shape as cr_number (0015) and commission_bps (0018): the column is
--      in no grant at all, so a direct select cannot reach it and only
--      my_closed_salon() answers. And deleting the account clears it, which is
--      what keeps guarantee 26 true — the salon keeps its record of the work
--      it did, and the person is not the salon's to keep.
-- ---------------------------------------------------------------------------

do $$
declare
  owner uuid := '33333333-3333-3333-3333-333333333333';
  salon uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
begin
  if has_column_privilege('authenticated', 'salons', 'closed_by', 'SELECT')
     or has_column_privilege('anon', 'salons', 'closed_by', 'SELECT') then
    raise exception 'FAIL 120a: who closed a salon is readable straight from the browser';
  end if;

  if has_column_privilege('authenticated', 'salons', 'closed_by', 'UPDATE') then
    raise exception 'FAIL 120b: an account can write itself into closed_by';
  end if;

  if (select closed_by from salons where id = salon) <> owner then
    raise exception 'FAIL 120c: the wrong person is recorded as having closed it';
  end if;

  perform auth.login_as(owner);
  set local role authenticated;
  perform delete_my_account();
  reset role;

  if (select closed_by from salons where id = salon) is not null then
    raise exception 'FAIL 120d: a deleted account is still named on the salon it closed';
  end if;

  -- The salon itself outlives both of them.
  if not exists (select 1 from salons where id = salon and closed_at is not null) then
    raise exception 'FAIL 120e: the closed salon went with the account that closed it';
  end if;

  raise notice 'PASS 120: who closed a salon stays private, and goes when they do';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- Fixtures for the back office (0021).
--
-- Assertions 117 and 119 close both salons above, and 120 deletes one owner
-- outright, so everything below needs its own. Two salons: one to walk the
-- whole review journey, one left alone for the rate.
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('ad000000-0000-0000-0000-0000000000a1', 'admin@saloni.test'),   -- Saloni
  ('ad000000-0000-0000-0000-0000000000c1', 'noor@salon.test'),     -- vendor C
  ('ad000000-0000-0000-0000-0000000000d1', 'oud@salon.test');      -- vendor D

update profiles set role = 'admin'
  where id = 'ad000000-0000-0000-0000-0000000000a1';
update profiles set role = 'vendor'
  where id in ('ad000000-0000-0000-0000-0000000000c1',
               'ad000000-0000-0000-0000-0000000000d1');

-- Both arrive the way a real registration does: unverified, unpublished, with
-- a commercial registration number somebody has to check.
insert into salons (id, owner_id, slug, name_en, name_ar, cr_number)
values
  ('ee000000-0000-0000-0000-0000000000e5',
   'ad000000-0000-0000-0000-0000000000c1',
   'noor-salon', 'Noor Salon', 'صالون نور', '1010101010'),
  ('ff000000-0000-0000-0000-0000000000f6',
   'ad000000-0000-0000-0000-0000000000d1',
   'oud-house', 'Oud House', 'بيت العود', '2020202020');

-- ---------------------------------------------------------------------------
-- 121. The back office is closed to everybody but an administrator.
--
--      This is the whole boundary. An admin signs in as `authenticated` like
--      everybody else, so no grant can tell them apart — the guard is the
--      first line of each function and nothing else. A vendor is tested as
--      well as a customer, because owning a salon is the closest anybody
--      legitimately gets to running the platform.
-- ---------------------------------------------------------------------------

do $$
declare
  admin_ uuid := 'ad000000-0000-0000-0000-0000000000a1';
  cust   uuid := '11111111-1111-1111-1111-111111111111';
  vendor uuid := 'ad000000-0000-0000-0000-0000000000d1';
  salon  uuid := 'ee000000-0000-0000-0000-0000000000e5';
  who    uuid;
  denied integer;
  seen   integer;
begin
  foreach who in array array[cust, vendor] loop
    denied := 0;
    perform auth.login_as(who);
    set local role authenticated;

    begin perform count(*) from admin_salons();
      exception when insufficient_privilege then denied := denied + 1; end;
    begin perform admin_verify_salon(salon, true);
      exception when insufficient_privilege then denied := denied + 1; end;
    begin perform admin_publish_salon(salon, true);
      exception when insufficient_privilege then denied := denied + 1; end;
    begin perform admin_reject_salon(salon, 'because');
      exception when insufficient_privilege then denied := denied + 1; end;
    begin perform admin_close_salon(salon, 'because');
      exception when insufficient_privilege then denied := denied + 1; end;
    begin perform admin_set_commission(salon, 0);
      exception when insufficient_privilege then denied := denied + 1; end;

    reset role;

    if denied <> 6 then
      raise exception 'FAIL 121a: % of 6 back-office functions refused %', denied, who;
    end if;
  end loop;

  -- The salon is untouched by all that trying.
  if exists (select 1 from salons where id = salon
               and (is_verified or is_published or closed_at is not null)) then
    raise exception 'FAIL 121b: a non-administrator changed a salon through the back office';
  end if;

  -- And an administrator is let in.
  perform auth.login_as(admin_);
  set local role authenticated;
  select count(*) into seen from admin_salons();
  reset role;

  if seen < 2 then
    raise exception 'FAIL 121c: the register is empty for an administrator (% rows)', seen;
  end if;

  raise notice 'PASS 121: only an administrator reaches the back office, and does';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 122. A commercial registration reaches the administrator checking it, and
--      still nobody else.
--
--      0015 revoked cr_number from every role after the catalogue's `select *`
--      handed it to anonymous visitors. Checking that number IS the review, so
--      the back office has to see it — which is exactly the kind of exception
--      that quietly becomes a grant. It must not.
-- ---------------------------------------------------------------------------

do $$
declare
  admin_ uuid := 'ad000000-0000-0000-0000-0000000000a1';
  vendor uuid := 'ad000000-0000-0000-0000-0000000000d1';
  salon  uuid := 'ee000000-0000-0000-0000-0000000000e5';
  got    text;
begin
  perform auth.login_as(admin_);
  set local role authenticated;
  select a.cr_number into got from admin_salons() a where a.id = salon;
  reset role;

  if got is distinct from '1010101010' then
    raise exception 'FAIL 122a: the administrator cannot read the number they must check (%)', got;
  end if;

  -- The column itself is still in no grant, so a direct select cannot reach it
  -- whoever asks. Assertion 106 states this too and runs first, so a break
  -- here is reported by 106 rather than by this line — kept anyway, because
  -- 106 is about the catalogue and this is about the back office not becoming
  -- the exception that turns into a grant.
  if has_column_privilege('anon', 'salons', 'cr_number', 'SELECT')
     or has_column_privilege('authenticated', 'salons', 'cr_number', 'SELECT') then
    raise exception 'FAIL 122b: commercial registration numbers are readable from the browser again';
  end if;

  -- And a salon owner still reads their own and no other.
  perform auth.login_as(vendor);
  set local role authenticated;
  got := my_salon_cr(salon);
  reset role;

  if got is not null then
    raise exception 'FAIL 122c: one salon owner read another salon''s registration number';
  end if;

  raise notice 'PASS 122: a registration number reaches its reviewer and its owner, and stops there';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 123. Verifying and publishing stay two decisions, in that order.
--
--      Guarantee 6, now that a second route to those columns exists. The
--      constraint has always enforced the order; what is new is a function
--      that could set both in one statement and satisfy it. Approving a
--      registration and putting a salon in front of customers are separate
--      acts, and the second one stays deliberate.
-- ---------------------------------------------------------------------------

do $$
declare
  admin_  uuid := 'ad000000-0000-0000-0000-0000000000a1';
  salon   uuid := 'ee000000-0000-0000-0000-0000000000e5';
  v_ver   boolean;
  v_pub   boolean;
  v_by    uuid;
  v_at    timestamptz;
  refused boolean := false;
begin
  perform auth.login_as(admin_);
  set local role authenticated;

  -- Publishing before verifying is refused in words, not by a constraint name.
  begin
    perform admin_publish_salon(salon, true);
  exception when sqlstate 'SL030' then
    refused := true;
  end;

  if not refused then
    raise exception 'FAIL 123a: an unverified salon went into the customer catalogue';
  end if;

  -- Verifying alone does not publish. Columns are named rather than `select *`
  -- because 0015 grants SELECT on salons column by column — the protection
  -- assertion 122 checks — so `*` is denied to `authenticated` by design.
  perform admin_verify_salon(salon, true);
  select s.is_verified, s.is_published into v_ver, v_pub
    from salons s where s.id = salon;

  if not v_ver then
    raise exception 'FAIL 123b: verifying a salon did not verify it';
  end if;
  if v_pub then
    raise exception 'FAIL 123c: verifying a salon published it as well';
  end if;

  -- Then the second, separate decision.
  perform admin_publish_salon(salon, true);
  select s.is_published into v_pub from salons s where s.id = salon;
  if not v_pub then
    raise exception 'FAIL 123e: a verified salon could not be published';
  end if;

  -- Withdrawing verification takes it back out of the catalogue in the same
  -- statement. Anything else violates published_salons_are_verified.
  perform admin_verify_salon(salon, false);
  select s.is_verified, s.is_published into v_ver, v_pub
    from salons s where s.id = salon;
  if v_ver or v_pub then
    raise exception 'FAIL 123f: withdrawing verification left the salon verified or published';
  end if;

  reset role;

  -- Who decided, and when. Without it two people share the queue by asking
  -- each other, which is the dashboard again.
  select s.reviewed_by, s.reviewed_at into v_by, v_at from salons s where s.id = salon;
  if v_by is distinct from admin_ or v_at is null then
    raise exception 'FAIL 123d: nothing records who reviewed this salon';
  end if;

  raise notice 'PASS 123: verifying and publishing stay two decisions, in that order';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 124. A refusal has to say why, and the owner is who reads it.
--
--      Denying a salon in the dashboard meant doing nothing at all, so the
--      owner learned nothing and telephoned somebody. The reason is the entire
--      reason this moved into the app — a denial nobody can act on is the old
--      silence with more machinery behind it.
-- ---------------------------------------------------------------------------

do $$
declare
  admin_ uuid := 'ad000000-0000-0000-0000-0000000000a1';
  owner_ uuid := 'ad000000-0000-0000-0000-0000000000c1';
  rival  uuid := 'ad000000-0000-0000-0000-0000000000d1';
  salon  uuid := 'ee000000-0000-0000-0000-0000000000e5';
  reason text := 'The registration number does not match the business name.';
  row_   record;
  got    record;
  blank  boolean := false;
begin
  perform auth.login_as(admin_);
  set local role authenticated;

  begin
    perform admin_reject_salon(salon, '   ');
  exception when sqlstate 'SL031' then
    blank := true;
  end;

  if not blank then
    raise exception 'FAIL 124a: a salon was turned down without a reason';
  end if;

  perform admin_reject_salon(salon, reason);
  reset role;

  select * into row_ from salons where id = salon;
  if row_.rejected_at is null then
    raise exception 'FAIL 124b: the refusal was not recorded';
  end if;
  if row_.is_verified or row_.is_published then
    raise exception 'FAIL 124c: a refused salon is still verified or in the catalogue';
  end if;

  -- The owner reads it.
  perform auth.login_as(owner_);
  set local role authenticated;
  select * into got from my_salon_review(salon);
  reset role;

  if got.rejection_reason is distinct from reason then
    raise exception 'FAIL 124d: the owner cannot read why they were turned down';
  end if;

  -- And nobody else does. Another salon owner asking about this salon gets
  -- nothing — the function answers for your own and no other.
  perform auth.login_as(rival);
  set local role authenticated;
  select * into got from my_salon_review(salon);
  reset role;

  if got.rejection_reason is not null then
    raise exception 'FAIL 124e: one salon owner read why another was turned down';
  end if;

  -- The column stays out of every grant, for the reason the function exists:
  -- the row policy lets anybody read a PUBLISHED salon, so a grant here would
  -- expose an old refusal the moment the salon was corrected and went live.
  if has_column_privilege('anon', 'salons', 'rejection_reason', 'SELECT')
     or has_column_privilege('authenticated', 'salons', 'rejection_reason', 'SELECT') then
    raise exception 'FAIL 124f: a refusal is readable straight from the browser';
  end if;

  if has_column_privilege('authenticated', 'salons', 'rejected_at', 'UPDATE')
     or has_column_privilege('authenticated', 'salons', 'reviewed_by', 'UPDATE') then
    raise exception 'FAIL 124g: a salon can clear its own refusal, or sign off its own review';
  end if;

  raise notice 'PASS 124: a refusal says why, reaches its own owner, and reaches nobody else';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 125. Correcting the registration puts a refused salon back in the queue.
--
--      The owner is told to fix the number and fixes it. If nothing then
--      happens, the refusal is a dead end one layer further in than the old
--      one. 0015's trigger already did this for a VERIFIED salon whose number
--      changes; this is the same rule for a refused one.
-- ---------------------------------------------------------------------------

do $$
declare
  owner_ uuid := 'ad000000-0000-0000-0000-0000000000c1';
  salon  uuid := 'ee000000-0000-0000-0000-0000000000e5';
  row_   record;
begin
  perform auth.login_as(owner_);
  set local role authenticated;
  update salons set cr_number = '1010101011' where id = salon;
  reset role;

  select * into row_ from salons where id = salon;

  if row_.rejected_at is not null then
    raise exception 'FAIL 125a: correcting the registration left the salon refused';
  end if;
  if row_.rejection_reason is not null then
    raise exception 'FAIL 125b: the old refusal is still attached to a corrected salon';
  end if;
  if row_.reviewed_at is not null then
    raise exception 'FAIL 125c: the salon still reads as reviewed, so it never reaches the queue';
  end if;

  raise notice 'PASS 125: correcting the registration puts a refused salon back in the queue';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 126. Saloni can close somebody else's salon, and its former owner is told
--      what happened rather than shown a sample one.
--
--      This is 0019 done to a salon that is not yours, and it carries 0020's
--      lesson with it. Closing severs every link — that is what releases the
--      account — so without closed_owner_id the former owner comes back to
--      "this account doesn't own one yet", which is the exact complaint 0020
--      was written to fix, reintroduced by a new feature.
-- ---------------------------------------------------------------------------

do $$
declare
  admin_   uuid := 'ad000000-0000-0000-0000-0000000000a1';
  owner_   uuid := 'ad000000-0000-0000-0000-0000000000c1';
  customer uuid := '11111111-1111-1111-1111-111111111111';
  salon    uuid := 'ee000000-0000-0000-0000-0000000000e5';
  reason   text := 'Trading under a registration that belongs to another business.';
  svc      uuid;
  stf      uuid;
  past     uuid;
  soon     uuid;
  row_     record;
  got      record;
  blank    boolean := false;
  queued   integer;
begin
  insert into services (salon_id, name_en, name_ar, duration_minutes, price_halalas)
  values (salon, 'Cut', 'قص', 30, 10000) returning id into svc;
  insert into staff (salon_id, name_en, name_ar, initials)
  values (salon, 'Hessa', 'حصة', 'H') returning id into stf;
  insert into working_hours (salon_id, day_of_week, opens_at, closes_at)
  select salon, d, time '10:00', time '23:00' from generate_series(0, 6) d;

  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-ADMIN1', customer, salon, stf,
          now() - interval '12 days', now() - interval '12 days' + interval '30 min',
          'completed', 10000, 11500)
  returning id into past;

  insert into bookings (reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas)
  values ('SL-ADMIN2', customer, salon, stf,
          (test_day(820) + time '12:00') at time zone 'Asia/Riyadh',
          (test_day(820) + time '12:30') at time zone 'Asia/Riyadh',
          'confirmed', 10000, 11500)
  returning id into soon;

  insert into waitlist_entries (customer_id, salon_id, requested_date, status)
  values ('22222222-2222-2222-2222-222222222222', salon, test_day(820), 'waiting');

  perform auth.login_as(admin_);
  set local role authenticated;

  -- Cancelling other people's appointments without saying why is not an
  -- administrative action, it is a fault report waiting to be filed.
  begin
    perform admin_close_salon(salon, '');
  exception when sqlstate 'SL031' then
    blank := true;
  end;

  if not blank then
    raise exception 'FAIL 126a: a salon was closed without a reason';
  end if;

  perform admin_close_salon(salon, reason);
  reset role;

  select * into row_ from salons where id = salon;
  if row_.closed_at is null or row_.is_published then
    raise exception 'FAIL 126b: the salon is not closed, or is still in the catalogue';
  end if;
  if row_.owner_id is not null then
    raise exception 'FAIL 126c: the owner is still attached, so they still cannot leave';
  end if;
  if row_.closed_by is distinct from admin_ then
    raise exception 'FAIL 126d: the administrator who closed it is not recorded';
  end if;
  if row_.closed_owner_id is distinct from owner_ then
    raise exception 'FAIL 126e: whose salon it was is not recorded, so the portal cannot tell them';
  end if;

  if (select status from bookings where id = soon) <> 'cancelled' then
    raise exception 'FAIL 126f: an appointment still to come survived the closure';
  end if;
  if (select status from bookings where id = past) <> 'completed' then
    raise exception 'FAIL 126g: a visit that already happened was rewritten';
  end if;
  select count(*) into queued from waitlist_entries where salon_id = salon;
  if queued <> 0 then
    raise exception 'FAIL 126h: somebody is still queued at a closed salon';
  end if;
  if exists (select 1 from staff where salon_id = salon and not is_archived) then
    raise exception 'FAIL 126i: a closed salon still has a team on sale';
  end if;

  -- The former owner comes back and is told, by name, what happened and why.
  perform auth.login_as(owner_);
  set local role authenticated;
  select * into got from my_closed_salon();
  reset role;

  if got.name_en is distinct from 'Noor Salon' then
    raise exception 'FAIL 126j: the former owner is told nothing about their own salon';
  end if;
  if not got.closed_by_saloni then
    raise exception 'FAIL 126k: the portal would tell them they closed it themselves';
  end if;
  if got.reason is distinct from reason then
    raise exception 'FAIL 126l: the former owner cannot read why it was closed';
  end if;

  -- And they can then leave, which is the whole point of detaching them.
  perform auth.login_as(owner_);
  set local role authenticated;
  perform delete_my_account();
  reset role;

  -- Guarantee 26 still holds for the new column: the person goes, the salon
  -- keeps its record of the work it did.
  if not exists (select 1 from salons where id = salon and closed_at is not null) then
    raise exception 'FAIL 126m: the salon went with the account that used to own it';
  end if;
  if (select closed_owner_id from salons where id = salon) is not null then
    raise exception 'FAIL 126n: a deleted account is still named on a salon';
  end if;

  raise notice 'PASS 126: Saloni closes a salon, its owner is told why, and can then leave';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 127. What a salon owes is Saloni's to set, and still not the salon's to read.
--
--      0018 put commission_bps in no grant at all, which left the Supabase
--      dashboard as the only way to agree different terms with one salon. The
--      back office ends that, and the thing to prove is that it ends only
--      that: an owner still cannot read their own rate, set it to zero, or
--      learn a rival's.
-- ---------------------------------------------------------------------------

do $$
declare
  admin_ uuid := 'ad000000-0000-0000-0000-0000000000a1';
  owner_ uuid := 'ad000000-0000-0000-0000-0000000000d1';
  salon  uuid := 'ff000000-0000-0000-0000-0000000000f6';
  seen   integer;
  silly  boolean := false;
begin
  perform auth.login_as(admin_);
  set local role authenticated;

  perform admin_set_commission(salon, 300);

  begin
    perform admin_set_commission(salon, 10001);
  exception when sqlstate 'SL033' then
    silly := true;
  end;

  select a.commission_bps into seen from admin_salons() a where a.id = salon;
  reset role;

  if not silly then
    raise exception 'FAIL 127a: a commission rate above 100 per cent was accepted';
  end if;
  if seen <> 300 then
    raise exception 'FAIL 127b: the rate did not change, or the register reports it wrong (%)', seen;
  end if;
  if (select commission_bps from salons where id = salon) <> 300 then
    raise exception 'FAIL 127c: the register disagrees with the row';
  end if;

  -- Unchanged from 0018: the salon can neither see this nor touch it. As with
  -- 122b, assertion 113 states this and runs first, so it is 113 that reports
  -- a re-granted column. What is new here, and only checked here, is that the
  -- setter works at all and is bounded.
  if has_column_privilege('anon', 'salons', 'commission_bps', 'SELECT')
     or has_column_privilege('authenticated', 'salons', 'commission_bps', 'SELECT') then
    raise exception 'FAIL 127d: a salon can read what it is charged, and what a rival is';
  end if;
  if has_column_privilege('authenticated', 'salons', 'commission_bps', 'UPDATE')
     or has_column_privilege('authenticated', 'salons', 'commission_bps', 'INSERT') then
    raise exception 'FAIL 127e: a salon can set its own commission rate';
  end if;

  -- The owner is still the owner; nothing about them changed.
  perform auth.login_as(owner_);
  set local role authenticated;
  if not is_salon_owner(salon) then
    raise exception 'FAIL 127f: setting a rate detached the salon from its owner';
  end if;
  reset role;

  raise notice 'PASS 127: Saloni sets what a salon owes; the salon still cannot read or change it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 128. An anonymous visitor reaches the catalogue and nothing else.
--
--      Both halves matter and they pull against each other, which is why they
--      are one assertion. Supabase's Security Advisor flags every
--      `security definer` function as "callable without signing in" and
--      recommends revoking EXECUTE. Doing that to the three policy helpers
--      takes the customer side of the app down: row policies are evaluated as
--      the querying role, so `anon` must be able to execute what they call, and
--      `salons_select_published` calls is_admin(). This pins the line so the
--      next person reading that screen cannot tidy the catalogue into
--      darkness — and cannot loosen the other side either.
--
--      HONEST ABOUT ITS OWN WEIGHT. Each half was broken and each break IS
--      caught, but by an EARLIER assertion: revoking is_admin() from anon
--      trips the first check that reads as a visitor, and removing
--      salon_stats' owner guard trips 46b. So this rarely reports first, and
--      its value is not redundancy — it is that the two requirements pull in
--      opposite directions and are stated together here, where somebody
--      acting on a Security Advisor warning meets both at once. 84a is the
--      check that genuinely fires alone, on the grant itself.
-- ---------------------------------------------------------------------------

do $$
declare
  salon   uuid := 'ee000000-0000-0000-0000-0000000000e5';
  seen    integer;
  refused integer := 0;
begin
  -- Half one: browsing works with no account at all. The unpublished salons
  -- these tests have created are what force is_admin() to be evaluated, which
  -- is the branch that breaks if its grant is removed.
  perform set_config('request.jwt.claims', null, true);
  set local role anon;

  begin
    select count(*) into seen from salons;
  exception when others then
    raise exception 'FAIL 128a: a signed-out visitor cannot read the catalogue: % %', sqlstate, sqlerrm;
  end;

  if seen = 0 then
    raise exception 'FAIL 128b: the catalogue is empty to a signed-out visitor';
  end if;

  -- And only the published ones, which is the policy still doing its job
  -- rather than the grant having been widened.
  if seen <> (select count(*) from salons where is_published) then
    raise exception 'FAIL 128c: a signed-out visitor sees unpublished salons';
  end if;

  -- Half two: everything that needs a session refuses one that has none. Each
  -- of these is a function the advisor called "callable without signing in".
  begin perform count(*) from salon_stats(salon, current_date);
    exception when others then refused := refused + 1; end;
  begin perform count(*) from salon_reviews(salon);
    exception when others then refused := refused + 1; end;
  begin perform count(*) from salon_waitlist(salon);
    exception when others then refused := refused + 1; end;
  begin perform count(*) from my_waitlist();
    exception when others then refused := refused + 1; end;
  begin perform reply_to_review(gen_random_uuid(), 'hello');
    exception when others then refused := refused + 1; end;
  begin perform handle_new_user();
    exception when others then refused := refused + 1; end;

  reset role;

  if refused <> 6 then
    raise exception 'FAIL 128d: % of 6 session-only functions answered an anonymous caller', 6 - refused;
  end if;

  raise notice 'PASS 128: a signed-out visitor reads the catalogue and reaches nothing else';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 129. A salon's cities and map link are its owner's to write, and nobody
--      else's — and the link can only point at Google Maps.
--
--      The link is opened from inside the app on a customer's tap, which
--      lends it the app's trust. If any URL were accepted, an owner could
--      send every customer who wants directions to a page of their choosing.
-- ---------------------------------------------------------------------------

do $$
declare
  owner_ uuid := 'c1290000-0000-0000-0000-000000000001';
  rival  uuid := 'c1290000-0000-0000-0000-000000000002';
  salon  uuid := 'c1290000-0000-0000-0000-0000000000a1';
  seen   record;
  n      integer;
begin
  -- Its own salon, because earlier assertions close the shared fixtures.
  insert into auth.users (id) values (owner_), (rival);
  insert into salons (id, owner_id, slug, name_en, name_ar, is_verified, is_published)
  values (salon, owner_, 'map-test', 'Map Test', 'اختبار', true, true);

  perform auth.login_as(owner_);
  set local role authenticated;
  update salons
     set cities = array['Riyadh', 'Jeddah'],
         maps_url = 'https://maps.app.goo.gl/abc123',
         latitude = 24.7136, longitude = 46.6753
   where id = salon;
  reset role;

  select cities, maps_url into seen from salons where id = salon;
  if seen.cities <> array['Riyadh', 'Jeddah'] or seen.maps_url is null then
    raise exception 'FAIL 129a: the owner could not set their cities and map link';
  end if;

  -- Any other host is refused, including one dressed up to look like Google.
  perform auth.login_as(owner_);
  set local role authenticated;
  begin
    update salons set maps_url = 'https://maps.google.com.evil.example/x' where id = salon;
    raise exception 'FAIL 129b: a map link to another site was accepted';
  exception when check_violation then null;
  end;
  begin
    update salons set maps_url = 'https://evil.example/maps' where id = salon;
    raise exception 'FAIL 129c: a map link to another site was accepted';
  exception when check_violation then null;
  end;
  reset role;

  -- A rival owner's update reaches no rows.
  perform auth.login_as(rival);
  set local role authenticated;
  update salons set cities = array['Dammam'] where id = salon;
  get diagnostics n = row_count;
  reset role;
  if n <> 0 then
    raise exception 'FAIL 129d: another salon''s owner rewrote this salon''s cities';
  end if;

  -- And a signed-out visitor can read both, because the catalogue needs them.
  perform set_config('request.jwt.claims', null, true);
  set local role anon;
  begin
    select cities, maps_url into seen from salons where id = salon;
  exception when others then
    raise exception 'FAIL 129e: a signed-out visitor cannot read a salon''s cities: %', sqlerrm;
  end;
  reset role;

  raise notice 'PASS 129: cities and the map link are the owner''s, and the link is Google Maps only';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 130. A salon's page shows its reviews with a short name and nothing else
--      about the reviewer — and a customer can write one only about a visit
--      the salon has completed.
--
--      public_reviews() is open to anybody, because browsing is. It reads
--      profiles, which nobody else may, so what it returns is the boundary:
--      a full surname or an id here is a leak to every visitor.
-- ---------------------------------------------------------------------------

do $$
declare
  owner_   uuid := 'c1300000-0000-0000-0000-000000000001';
  cust     uuid := 'c1300000-0000-0000-0000-000000000002';
  salon    uuid := 'c1300000-0000-0000-0000-0000000000a1';
  hidden   uuid := 'c1300000-0000-0000-0000-0000000000a2';
  staff_   uuid := 'c1300000-0000-0000-0000-0000000000b1';
  done_    uuid := 'c1300000-0000-0000-0000-0000000000d1';
  upcoming uuid := 'c1300000-0000-0000-0000-0000000000d2';
  seen     record;
  n        integer;
begin
  insert into auth.users (id) values (owner_), (cust);
  update profiles set full_name = 'Nora Al-Qahtani' where id = cust;
  insert into salons (id, owner_id, slug, name_en, name_ar, is_verified, is_published)
  values (salon, owner_, 'review-test', 'Review Test', 'اختبار', true, true),
         (hidden, owner_, 'review-hidden', 'Hidden', 'مخفي', false, false);
  insert into staff (id, salon_id, name_en, name_ar) values (staff_, salon, 'S', 'س');
  insert into bookings (id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
                        subtotal_halalas, total_halalas)
  values (done_, 'SL-R1300001', cust, salon, staff_, now() - interval '2 days',
          now() - interval '2 days' + interval '45 minutes', 'completed', 15000, 17250),
         (upcoming, 'SL-R1300002', cust, salon, staff_, now() + interval '2 days',
          now() + interval '2 days' + interval '45 minutes', 'confirmed', 15000, 17250);
  insert into booking_items (booking_id, name_en, name_ar, duration_minutes, unit_price_halalas)
  values (done_, 'Signature Haircut', 'قص شعر', 45, 15000);

  -- The customer reviews the visit they had...
  perform auth.login_as(cust);
  set local role authenticated;
  insert into reviews (booking_id, salon_id, customer_id, rating, body)
  values (done_, salon, cust, 4, 'Lovely');

  -- ...and not the one they have not.
  begin
    insert into reviews (booking_id, salon_id, customer_id, rating, body)
    values (upcoming, salon, cust, 5, 'Will be great');
    raise exception 'FAIL 130a: a booking that has not happened was reviewed';
  exception when insufficient_privilege then null;
  end;
  reset role;

  -- A signed-out visitor reads it, with a short name and what it was for.
  perform set_config('request.jwt.claims', null, true);
  set local role anon;
  select * into seen from public_reviews(salon);
  reset role;

  if seen.review_id is null or seen.body <> 'Lovely' then
    raise exception 'FAIL 130b: a published review is not on the salon''s page';
  end if;
  if seen.author <> 'Nora A.' then
    raise exception 'FAIL 130c: the reviewer is shown as "%", not first name and initial', seen.author;
  end if;
  if seen.services_en <> 'Signature Haircut' then
    raise exception 'FAIL 130d: the review does not say what the visit was for';
  end if;

  -- Nothing about an unpublished review, or a salon that is not public.
  update reviews set is_published = false where booking_id = done_;
  perform set_config('request.jwt.claims', null, true);
  set local role anon;
  select count(*) into n from public_reviews(salon);
  reset role;
  if n <> 0 then
    raise exception 'FAIL 130e: a review the salon page hides was handed to a visitor';
  end if;

  update reviews set is_published = true, salon_id = salon where booking_id = done_;
  update salons set is_published = false where id = salon;
  perform set_config('request.jwt.claims', null, true);
  set local role anon;
  select count(*) into n from public_reviews(salon);
  reset role;
  if n <> 0 then
    raise exception 'FAIL 130f: an unpublished salon''s reviews were handed to a visitor';
  end if;

  raise notice 'PASS 130: reviews show a short name to visitors, and only a completed visit can be reviewed';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- Conversations (0025). Shared fixtures for 131–136: a salon with an owner,
-- a rival salon's owner, two customers and an administrator.
-- ---------------------------------------------------------------------------

insert into auth.users (id) values
  ('c1310000-0000-0000-0000-000000000001'),  -- owner
  ('c1310000-0000-0000-0000-000000000002'),  -- rival owner
  ('c1310000-0000-0000-0000-000000000003'),  -- customer
  ('c1310000-0000-0000-0000-000000000004'),  -- another customer
  ('c1310000-0000-0000-0000-000000000005');  -- administrator
update profiles set full_name = 'Nora Al-Qahtani', phone = '+966500001310',
                    locale = 'ar'
 where id = 'c1310000-0000-0000-0000-000000000003';
update profiles set role = 'admin' where id = 'c1310000-0000-0000-0000-000000000005';
insert into salons (id, owner_id, slug, name_en, name_ar, is_verified, is_published) values
  ('c1310000-0000-0000-0000-0000000000a1', 'c1310000-0000-0000-0000-000000000001',
   'chat-test', 'Chat Test', 'صالون المحادثة', true, true),
  ('c1310000-0000-0000-0000-0000000000a2', 'c1310000-0000-0000-0000-000000000002',
   'chat-rival', 'Chat Rival', 'المنافس', true, true),
  ('c1310000-0000-0000-0000-0000000000a3', 'c1310000-0000-0000-0000-000000000002',
   'chat-hidden', 'Chat Hidden', 'مخفي', false, false);

-- ---------------------------------------------------------------------------
-- 131. A conversation belongs to the customer and that salon, and nobody else
--      reads it or writes in it.
-- ---------------------------------------------------------------------------

do $$
declare
  owner_ uuid := 'c1310000-0000-0000-0000-000000000001';
  rival  uuid := 'c1310000-0000-0000-0000-000000000002';
  cust   uuid := 'c1310000-0000-0000-0000-000000000003';
  other  uuid := 'c1310000-0000-0000-0000-000000000004';
  admin_ uuid := 'c1310000-0000-0000-0000-000000000005';
  salon  uuid := 'c1310000-0000-0000-0000-0000000000a1';
  conv   uuid;
  again  uuid;
  n      integer;
  seen   record;
begin
  perform auth.login_as(cust);
  set local role authenticated;
  conv := start_conversation(salon, 'Do you have parking?');
  -- Asking again continues the same thread.
  again := start_conversation(salon, 'And is it free?');
  reset role;
  if conv is null or again <> conv then
    raise exception 'FAIL 131a: a second question opened a second thread';
  end if;

  -- The owner sees it, unread, with the customer's name...
  perform auth.login_as(owner_);
  set local role authenticated;
  select * into seen from staff_inbox(false);
  reset role;
  if seen.conversation_id <> conv or not seen.unread or seen.customer_name <> 'Nora Al-Qahtani' then
    raise exception 'FAIL 131b: the salon''s inbox does not show the new conversation';
  end if;

  -- ...reads it, and answers as the salon.
  perform auth.login_as(owner_);
  set local role authenticated;
  select count(*) into n from conversation_messages(conv) where not mine;
  perform post_message(conv, 'Yes, behind the building.');
  select count(*) filter (where unread) into n from staff_inbox(false);
  reset role;
  if n <> 0 then
    raise exception 'FAIL 131c: reading the conversation did not mark it read for the salon';
  end if;
  if (select side from messages where conversation_id = conv order by created_at desc, id desc limit 1) <> 'salon' then
    raise exception 'FAIL 131d: the owner''s reply was not written as the salon';
  end if;

  -- The customer sees the reply as unread, and as not theirs.
  perform auth.login_as(cust);
  set local role authenticated;
  select count(*) into n from my_conversations() where unread and conversation_id = conv;
  if n <> 1 then
    raise exception 'FAIL 131e: the customer is not told the salon answered';
  end if;
  select count(*) into n from conversation_messages(conv) where mine;
  reset role;
  if n <> 2 then
    raise exception 'FAIL 131f: the customer''s own messages are not marked as theirs (% of 2)', n;
  end if;

  -- A rival salon, another customer and an administrator: none of them reads
  -- it, writes in it, or finds it in their inbox.
  foreach again in array array[rival, other, admin_] loop
    perform auth.login_as(again);
    set local role authenticated;
    begin
      perform * from conversation_messages(conv);
      raise exception 'FAIL 131g: % read somebody else''s conversation', again;
    exception when insufficient_privilege then null;
    end;
    begin
      perform post_message(conv, 'hello');
      raise exception 'FAIL 131h: % wrote into somebody else''s conversation', again;
    exception when insufficient_privilege then null;
    end;
    select count(*) into n from staff_inbox(false) where conversation_id = conv;
    if n <> 0 then
      raise exception 'FAIL 131i: % has this salon''s conversation in their inbox', again;
    end if;
    reset role;
  end loop;

  raise notice 'PASS 131: a conversation is the customer''s and that salon''s, and nobody else''s';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 132. Neither table is reachable from the browser, and a visitor who is not
--      signed in reaches none of the functions.
--
--      A side taken from the request is a side the caller chose: a customer
--      who can insert into messages can write a reply "from the salon".
-- ---------------------------------------------------------------------------

do $$
declare
  cust uuid := 'c1310000-0000-0000-0000-000000000003';
  conv uuid := (select id from conversations where customer_id = cust limit 1);
begin
  perform auth.login_as(cust);
  set local role authenticated;
  begin
    insert into messages (conversation_id, sender_id, side, body)
    values (conv, cust, 'salon', 'We will refund you in full.');
    raise exception 'FAIL 132a: a customer wrote a message as the salon';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from messages;
    raise exception 'FAIL 132b: the messages table is readable from the browser';
  exception when insufficient_privilege then null;
  end;
  begin
    update conversations set customer_read_at = now();
    raise exception 'FAIL 132c: the conversations table is writable from the browser';
  exception when insufficient_privilege then null;
  end;
  reset role;

  perform set_config('request.jwt.claims', null, true);
  set local role anon;
  begin
    perform start_conversation(null, 'hi');
    raise exception 'FAIL 132d: a signed-out visitor started a conversation';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from my_conversations();
    raise exception 'FAIL 132e: a signed-out visitor listed conversations';
  exception when insufficient_privilege then null;
  end;
  reset role;

  raise notice 'PASS 132: conversations are reached through their functions only';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 133. The salon learns a customer's name and nothing else about them.
--      Guarantee 9, held for a new route to the same profile.
-- ---------------------------------------------------------------------------

do $$
declare
  shape text;
begin
  select string_agg(pg_get_function_result(p.oid), ' ') into shape
  from pg_proc p
  where p.proname in ('staff_inbox', 'conversation_messages', 'my_conversations');
  if shape ~* '(phone|email|customer_id|sender_id)' then
    raise exception 'FAIL 133: a conversation function returns contact details or an id: %', shape;
  end if;
  raise notice 'PASS 133: the inbox carries a name and no contact details';
end
$$;

-- ---------------------------------------------------------------------------
-- 134. Saloni's support threads reach an administrator and nobody else, and
--      an administrator does not read conversations between a customer and a
--      salon — those are the salon's, and the privacy policy says so.
-- ---------------------------------------------------------------------------

do $$
declare
  owner_ uuid := 'c1310000-0000-0000-0000-000000000001';
  cust   uuid := 'c1310000-0000-0000-0000-000000000003';
  admin_ uuid := 'c1310000-0000-0000-0000-000000000005';
  conv   uuid;
  n      integer;
begin
  perform auth.login_as(cust);
  set local role authenticated;
  conv := start_conversation(null, 'The app charged me twice');
  reset role;

  perform auth.login_as(admin_);
  set local role authenticated;
  select count(*) into n from staff_inbox(true) where conversation_id = conv and unread;
  if n <> 1 then
    raise exception 'FAIL 134a: the administrator does not see the support request';
  end if;
  perform post_message(conv, 'Sorry — looking into it now.');
  -- Nothing about salons' own conversations.
  create temp table salon_threads_134 on commit drop as
    select c.conversation_id from staff_inbox(true) c;
  reset role;
  select count(*) into n from salon_threads_134 t
   join conversations c on c.id = t.conversation_id where c.salon_id is not null;
  if n <> 0 then
    raise exception 'FAIL 134b: a salon''s conversation appears in Saloni''s support inbox';
  end if;
  if (select side from messages where conversation_id = conv order by created_at desc, id desc limit 1) <> 'saloni' then
    raise exception 'FAIL 134c: the administrator''s reply was not written as Saloni';
  end if;

  -- A salon owner is not an administrator.
  perform auth.login_as(owner_);
  set local role authenticated;
  begin
    perform * from staff_inbox(true);
    raise exception 'FAIL 134d: a salon owner opened Saloni''s support inbox';
  exception when insufficient_privilege then null;
  end;
  begin
    perform post_message(conv, 'hello');
    raise exception 'FAIL 134e: a salon owner answered as Saloni';
  exception when insufficient_privilege then null;
  end;
  reset role;

  raise notice 'PASS 134: support reaches administrators only, and they do not read salons'' threads';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 135. What cannot be messaged, and how much one account can send.
-- ---------------------------------------------------------------------------

do $$
declare
  owner_ uuid := 'c1310000-0000-0000-0000-000000000001';
  rival  uuid := 'c1310000-0000-0000-0000-000000000002';
  other  uuid := 'c1310000-0000-0000-0000-000000000004';
  salon  uuid := 'c1310000-0000-0000-0000-0000000000a1';
  hidden uuid := 'c1310000-0000-0000-0000-0000000000a3';
  conv   uuid;
  i      integer;
  extra  uuid;
begin
  -- An unpublished salon this customer has never visited.
  perform auth.login_as(other);
  set local role authenticated;
  begin
    perform start_conversation(hidden, 'hi');
    raise exception 'FAIL 135a: an unpublished salon was messaged by a stranger';
  exception when sqlstate 'SL040' then null;
  end;
  -- An empty message, and one that is too long.
  begin
    perform start_conversation(salon, '   ');
    raise exception 'FAIL 135b: an empty message was accepted';
  exception when sqlstate 'SL042' then null;
  end;
  begin
    perform start_conversation(salon, repeat('x', 1001));
    raise exception 'FAIL 135c: a 1001-character message was accepted';
  exception when sqlstate 'SL042' then null;
  end;
  reset role;

  -- An owner does not message their own salon.
  perform auth.login_as(owner_);
  set local role authenticated;
  begin
    perform start_conversation(salon, 'hi');
    raise exception 'FAIL 135d: an owner opened a conversation with their own salon';
  exception when sqlstate 'SL044' then null;
  end;
  reset role;

  -- Thirty messages in ten minutes, and the thirty-first is refused.
  perform auth.login_as(other);
  set local role authenticated;
  conv := start_conversation(salon, 'one');
  for i in 2..30 loop
    perform post_message(conv, 'again ' || i);
  end loop;
  begin
    perform post_message(conv, 'thirty-one');
    raise exception 'FAIL 135e: the 31st message in ten minutes was accepted';
  exception when sqlstate 'SL041' then null;
  end;
  reset role;

  -- Five new conversations a day: four more salons, then the sixth is refused.
  delete from messages where sender_id = other;
  for i in 1..4 loop
    extra := gen_random_uuid();
    insert into salons (id, owner_id, slug, name_en, name_ar, is_verified, is_published)
    values (extra, rival, 'chat-cap-' || i, 'Cap ' || i, 'حد ' || i, true, true);
    perform auth.login_as(other);
    set local role authenticated;
    perform start_conversation(extra, 'hi');
    reset role;
  end loop;
  insert into salons (id, owner_id, slug, name_en, name_ar, is_verified, is_published)
  values (gen_random_uuid(), rival, 'chat-cap-6', 'Cap 6', 'حد 6', true, true)
  returning id into extra;
  perform auth.login_as(other);
  set local role authenticated;
  begin
    perform start_conversation(extra, 'hi');
    raise exception 'FAIL 135f: a sixth new conversation in a day was accepted';
  exception when sqlstate 'SL041' then null;
  end;
  reset role;

  -- A closed salon keeps its thread for the customer, and nobody can write in it.
  update salons set is_published = false, owner_id = null where id = salon;
  perform auth.login_as(other);
  set local role authenticated;
  begin
    perform post_message(conv, 'hello?');
    raise exception 'FAIL 135g: a message was sent to a closed salon';
  exception when sqlstate 'SL040' then null;
  end;
  if not exists (select 1 from my_conversations() where conversation_id = conv and not can_reply) then
    raise exception 'FAIL 135h: the customer lost their thread with a closed salon, or is told they can reply';
  end if;
  reset role;
  update salons set owner_id = owner_, is_published = true where id = salon;

  raise notice 'PASS 135: unreachable salons, empty messages and floods are refused';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 136. A message tells the other side once, in their language, only when
--      switched on — and the conversation goes with the customer's account.
-- ---------------------------------------------------------------------------

do $$
declare
  owner_ uuid := 'c1310000-0000-0000-0000-000000000001';
  cust   uuid := 'c1310000-0000-0000-0000-000000000003';
  salon  uuid := 'c1310000-0000-0000-0000-0000000000a1';
  conv   uuid := (select id from conversations
                   where customer_id = 'c1310000-0000-0000-0000-000000000003'
                     and salon_id = 'c1310000-0000-0000-0000-0000000000a1');
  n      integer;
  row_   notifications%rowtype;
begin
  insert into push_subscriptions (profile_id, endpoint, p256dh, auth) values
    (owner_, 'https://fcm.googleapis.com/fcm/send/owner-1310', 'k', 'a'),
    (cust,   'https://fcm.googleapis.com/fcm/send/cust-1310',  'k', 'a');
  delete from notifications where template = 'new_message';

  -- Off by default: the deployed worker may not know what a message is yet.
  perform auth.login_as(cust);
  set local role authenticated;
  perform post_message(conv, 'Is 5pm ok?');
  reset role;
  if exists (select 1 from notifications where template = 'new_message') then
    raise exception 'FAIL 136a: a message push was queued while message_push is off';
  end if;

  update notification_settings set message_push = true;

  perform auth.login_as(cust);
  set local role authenticated;
  perform post_message(conv, 'Is 5pm ok?');
  perform post_message(conv, 'Or 6?');
  reset role;
  select count(*) into n from notifications where template = 'new_message' and profile_id = owner_;
  if n <> 1 then
    raise exception 'FAIL 136b: % pushes queued to the salon for two messages, expected one', n;
  end if;

  perform auth.login_as(owner_);
  set local role authenticated;
  perform post_message(conv, '6 is fine.');
  reset role;
  select * into row_ from notifications where template = 'new_message' and profile_id = cust;
  if row_.id is null or row_.locale <> 'ar' or row_.payload -> 'from' ->> 'ar' <> 'صالون المحادثة' then
    raise exception 'FAIL 136c: the customer is not told in Arabic which salon answered';
  end if;
  if row_.payload::text ~ '966500001310' then
    raise exception 'FAIL 136d: a phone number went into a queued message';
  end if;

  update notification_settings set message_push = false;

  -- Deleting the account takes the customer's conversations with it.
  delete from salons where owner_id = cust;
  perform auth.login_as(cust);
  set local role authenticated;
  perform delete_my_account();
  reset role;
  if exists (select 1 from conversations where customer_id = cust) then
    raise exception 'FAIL 136e: a deleted account''s conversations were kept';
  end if;

  raise notice 'PASS 136: one push per thread, in the reader''s language, and it all goes with the account';
end
$$;
reset role;


-- ---------------------------------------------------------------------------
-- 137. A photograph's description is its salon owner's to write, in both
--      languages, and nobody else's — and a visitor can read it.
-- ---------------------------------------------------------------------------

do $$
declare
  owner_ uuid := 'c1310000-0000-0000-0000-000000000002';  -- owns "Chat Rival"
  other  uuid := 'c1310000-0000-0000-0000-000000000004';
  salon  uuid := 'c1310000-0000-0000-0000-0000000000a2';
  photo  uuid;
  n      integer;
  seen   record;
begin
  insert into salon_media (salon_id, storage_path) values (salon, salon::text || '/gallery/x.jpg')
  returning id into photo;

  perform auth.login_as(owner_);
  set local role authenticated;
  update salon_media set alt_text = 'Two chairs by a window', alt_text_ar = 'كرسيان بجانب نافذة'
   where id = photo;
  get diagnostics n = row_count;
  reset role;
  if n <> 1 then
    raise exception 'FAIL 137a: the owner could not describe their own photograph';
  end if;

  perform auth.login_as(other);
  set local role authenticated;
  update salon_media set alt_text = 'spam', alt_text_ar = 'spam' where id = photo;
  get diagnostics n = row_count;
  reset role;
  if n <> 0 then
    raise exception 'FAIL 137b: somebody else rewrote a salon''s photograph description';
  end if;

  perform auth.login_as(owner_);
  set local role authenticated;
  begin
    update salon_media set alt_text_ar = repeat('x', 201) where id = photo;
    raise exception 'FAIL 137c: a 201-character description was accepted';
  exception when check_violation then null;
  end;
  reset role;

  perform set_config('request.jwt.claims', null, true);
  set local role anon;
  select alt_text, alt_text_ar into seen from salon_media where id = photo;
  reset role;
  if seen.alt_text_ar is distinct from 'كرسيان بجانب نافذة' then
    raise exception 'FAIL 137d: a visitor cannot read the Arabic description';
  end if;

  raise notice 'PASS 137: a photograph is described by its own salon, in both languages';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 138. Saved salons are the account's own: nobody else reads them, nobody
--      saves on another's behalf, an unpublished salon cannot be saved, and
--      they go with the account.
-- ---------------------------------------------------------------------------

do $$
declare
  me     uuid := 'c1380000-0000-0000-0000-000000000001';
  other  uuid := 'c1380000-0000-0000-0000-000000000002';
  public_ uuid := 'c1310000-0000-0000-0000-0000000000a2';  -- published
  hidden uuid := 'c1310000-0000-0000-0000-0000000000a3';   -- unpublished
  n      integer;
begin
  insert into auth.users (id) values (me), (other);

  perform auth.login_as(me);
  set local role authenticated;
  insert into saved_salons (profile_id, salon_id) values (me, public_);
  begin
    insert into saved_salons (profile_id, salon_id) values (other, public_);
    raise exception 'FAIL 138a: an account saved a salon on somebody else''s list';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into saved_salons (profile_id, salon_id) values (me, hidden);
    raise exception 'FAIL 138b: an unpublished salon was saved';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into saved_salons (profile_id, salon_id, created_at)
    values (me, 'c1310000-0000-0000-0000-0000000000a1', now() - interval '1 year');
    raise exception 'FAIL 138c: the saved time was written by the browser';
  exception when insufficient_privilege then null;
  end;
  reset role;

  perform auth.login_as(other);
  set local role authenticated;
  select count(*) into n from saved_salons;
  reset role;
  if n <> 0 then
    raise exception 'FAIL 138d: one account read another''s saved salons';
  end if;

  perform set_config('request.jwt.claims', null, true);
  set local role anon;
  begin
    perform 1 from saved_salons;
    raise exception 'FAIL 138e: a signed-out visitor read saved salons';
  exception when insufficient_privilege then null;
  end;
  reset role;

  perform auth.login_as(me);
  set local role authenticated;
  perform delete_my_account();
  reset role;
  if exists (select 1 from saved_salons where profile_id = me) then
    raise exception 'FAIL 138f: a deleted account''s saved salons were kept';
  end if;

  raise notice 'PASS 138: saved salons are private to their account and go with it';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 139–141. Booking confirmations, reminders and salon decisions (0028).
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('c1390000-0000-0000-0000-000000000001', 'owner139@example.com'),
  ('c1390000-0000-0000-0000-000000000002', 'cust139@example.com'),
  ('c1390000-0000-0000-0000-000000000003', 'admin139@example.com');
update profiles set role = 'admin' where id = 'c1390000-0000-0000-0000-000000000003';
update profiles set locale = 'ar' where id = 'c1390000-0000-0000-0000-000000000002';
insert into salons (id, owner_id, slug, name_en, name_ar, is_verified, is_published, cr_number)
values ('c1390000-0000-0000-0000-0000000000a1', 'c1390000-0000-0000-0000-000000000001',
        'notice-test', 'Notice Test', 'صالون التنبيه', true, true, '1010139139');
insert into staff (id, salon_id, name_en, name_ar)
values ('c1390000-0000-0000-0000-0000000000b1', 'c1390000-0000-0000-0000-0000000000a1', 'S', 'س');
insert into push_subscriptions (profile_id, endpoint, p256dh, auth) values
  ('c1390000-0000-0000-0000-000000000002', 'https://fcm.googleapis.com/fcm/send/cust-139', 'k', 'a'),
  ('c1390000-0000-0000-0000-000000000001', 'https://fcm.googleapis.com/fcm/send/owner-139', 'k', 'a');

-- 139. Off until switched on: the deployed worker would word these as offers.
do $$
declare
  n integer;
begin
  update notification_settings set notices_enabled = false, channels = '{push}';
  insert into bookings (id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
                        subtotal_halalas, total_halalas)
  values ('c1390000-0000-0000-0000-0000000000d0', 'SL-N1390000', 'c1390000-0000-0000-0000-000000000002',
          'c1390000-0000-0000-0000-0000000000a1', 'c1390000-0000-0000-0000-0000000000b1',
          now() + interval '3 days', now() + interval '3 days 45 minutes', 'confirmed', 15000, 17250);
  set constraints bookings_notify_created immediate;
  select count(*) into n from notifications where booking_id = 'c1390000-0000-0000-0000-0000000000d0';
  if n <> 0 then
    raise exception 'FAIL 139: % booking notices queued while notices are switched off', n;
  end if;
  raise notice 'PASS 139: booking and salon notices stay off until switched on';
end
$$;

-- 140. A booking is confirmed, reminded twice, moved and cancelled — by the
--      right channels, in the customer's language, and nothing stale is sent.
do $$
declare
  cust   uuid := 'c1390000-0000-0000-0000-000000000002';
  bk     uuid := 'c1390000-0000-0000-0000-0000000000d1';
  n      integer;
  r      notifications%rowtype;
begin
  update notification_settings set notices_enabled = true, channels = '{push,email}';

  insert into bookings (id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
                        subtotal_halalas, total_halalas)
  values (bk, 'SL-N1390001', cust, 'c1390000-0000-0000-0000-0000000000a1',
          'c1390000-0000-0000-0000-0000000000b1',
          now() + interval '5 days', now() + interval '5 days 45 minutes', 'confirmed', 15000, 17250);
  insert into booking_items (booking_id, name_en, name_ar, duration_minutes, unit_price_halalas)
  values (bk, 'Signature Haircut', 'قص شعر', 45, 15000);
  set constraints bookings_notify_created immediate;

  select * into r from notifications
   where booking_id = bk and template = 'booking_confirmed' and channel = 'push';
  if r.id is null or r.send_after > now() + interval '1 minute' then
    raise exception 'FAIL 140a: no immediate push confirmation was queued';
  end if;
  if r.locale <> 'ar' or r.payload -> 'services' ->> 'ar' <> 'قص شعر'
     or r.payload -> 'salon' ->> 'ar' <> 'صالون التنبيه' then
    raise exception 'FAIL 140b: the confirmation is not in the customer''s language with what was booked: %', r.payload;
  end if;
  select count(*) into n from notifications where booking_id = bk and channel::text = 'email';
  if n <> 3 then
    raise exception 'FAIL 140c: % e-mails queued, expected a confirmation and two reminders', n;
  end if;
  select count(*) into n from notifications
   where booking_id = bk and channel = 'push' and template in ('booking_reminder_24', 'booking_reminder_2')
     and send_after >= now() + interval '4 days';
  if n <> 2 then
    raise exception 'FAIL 140d: % push reminders scheduled, expected 24 hours and 2 hours before', n;
  end if;

  -- Moved: the old reminders go, new ones follow the new time, and a notice says so.
  update bookings set starts_at = now() + interval '6 days', ends_at = now() + interval '6 days 45 minutes'
   where id = bk;
  select count(*) into n from notifications
   where booking_id = bk and template like 'booking_reminder_%' and channel = 'push'
     and send_after < now() + interval '5 days';
  if n <> 0 then
    raise exception 'FAIL 140e: a reminder for the old time survived the move';
  end if;
  if not exists (select 1 from notifications where booking_id = bk and template = 'booking_moved') then
    raise exception 'FAIL 140f: moving a booking said nothing';
  end if;

  -- Cancelled by the customer: they know, so nothing is queued, and the
  -- reminders go.
  perform auth.login_as(cust);
  set local role authenticated;
  update bookings set status = 'cancelled', cancelled_at = now() where id = bk;
  reset role;
  if exists (select 1 from notifications where booking_id = bk and template = 'booking_cancelled') then
    raise exception 'FAIL 140g: a customer was told about a cancellation they made';
  end if;
  if exists (select 1 from notifications where booking_id = bk and sent_at is null
              and template like 'booking_reminder_%') then
    raise exception 'FAIL 140h: reminders for a cancelled appointment are still queued';
  end if;

  -- Cancelled by the salon: the customer is told.
  insert into bookings (id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
                        subtotal_halalas, total_halalas)
  values ('c1390000-0000-0000-0000-0000000000d2', 'SL-N1390002', cust,
          'c1390000-0000-0000-0000-0000000000a1', 'c1390000-0000-0000-0000-0000000000b1',
          now() + interval '8 days', now() + interval '8 days 45 minutes', 'confirmed', 15000, 17250);
  set constraints bookings_notify_created immediate;
  perform auth.login_as('c1390000-0000-0000-0000-000000000001');
  update bookings set status = 'cancelled', cancelled_at = now()
   where id = 'c1390000-0000-0000-0000-0000000000d2';
  if not exists (select 1 from notifications where booking_id = 'c1390000-0000-0000-0000-0000000000d2'
                  and template = 'booking_cancelled' and channel = 'push') then
    raise exception 'FAIL 140i: a customer was not told the salon cancelled their appointment';
  end if;

  -- Only the worker can read the queue with addresses in it.
  perform auth.login_as(cust);
  set local role authenticated;
  begin
    perform * from claim_pending_notifications(10);
    raise exception 'FAIL 140j: a customer called the sender''s claim function';
  exception when insufficient_privilege then null;
  end;
  reset role;

  -- Somebody with no registered device is e-mailed, and no push is queued
  -- that nothing could ever deliver.
  insert into bookings (id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
                        subtotal_halalas, total_halalas)
  values ('c1390000-0000-0000-0000-0000000000d3', 'SL-N1390003', 'c1390000-0000-0000-0000-000000000003',
          'c1390000-0000-0000-0000-0000000000a1', 'c1390000-0000-0000-0000-0000000000b1',
          now() + interval '9 days', now() + interval '9 days 45 minutes', 'confirmed', 15000, 17250);
  set constraints bookings_notify_created immediate;
  if exists (select 1 from notifications where booking_id = 'c1390000-0000-0000-0000-0000000000d3'
              and channel = 'push') then
    raise exception 'FAIL 140k: a push was queued for somebody with no device to receive it';
  end if;
  if not exists (select 1 from notifications where booking_id = 'c1390000-0000-0000-0000-0000000000d3'
                  and channel::text = 'email') then
    raise exception 'FAIL 140l: somebody with no device was not e-mailed either';
  end if;

  -- Allowing notifications after booking still brings that booking's reminders.
  insert into push_subscriptions (profile_id, endpoint, p256dh, auth)
  values ('c1390000-0000-0000-0000-000000000003', 'https://fcm.googleapis.com/fcm/send/admin-139', 'k', 'a');
  if (select count(*) from notifications where booking_id = 'c1390000-0000-0000-0000-0000000000d3'
       and channel = 'push' and template like 'booking_reminder_%') <> 2 then
    raise exception 'FAIL 140m: a device registered after booking got no reminders for it';
  end if;

  update notification_settings set notices_enabled = false, channels = '{push}';
  raise notice 'PASS 140: confirmed, reminded twice, moved and cancelled — and nothing stale';
end
$$;
reset role;

-- 141. A salon owner is told what Saloni decided, and not about what they did.
do $$
declare
  owner_ uuid := 'c1390000-0000-0000-0000-000000000001';
  admin_ uuid := 'c1390000-0000-0000-0000-000000000003';
  salon  uuid := 'c1390000-0000-0000-0000-0000000000a2';
  r      notifications%rowtype;
begin
  update notification_settings set notices_enabled = true, channels = '{push}';
  insert into salons (id, owner_id, slug, name_en, name_ar, cr_number)
  values (salon, owner_, 'notice-decide', 'Decide', 'قرار', '2020139139');

  perform auth.login_as(admin_);
  set local role authenticated;
  perform admin_reject_salon(salon, 'The registration number does not match the name.');
  reset role;
  select * into r from notifications where profile_id = owner_ and template = 'salon_rejected';
  if r.id is null or r.payload ->> 'reason' not like 'The registration number%' then
    raise exception 'FAIL 141a: a turned-down owner was not told why';
  end if;

  update salons set cr_number = '3030139139' where id = salon;  -- re-queues it (0021)
  perform auth.login_as(admin_);
  set local role authenticated;
  perform admin_verify_salon(salon, true);
  perform admin_publish_salon(salon, true);
  reset role;
  if not exists (select 1 from notifications where profile_id = owner_ and template = 'salon_approved')
     or not exists (select 1 from notifications where profile_id = owner_ and template = 'salon_live') then
    raise exception 'FAIL 141b: an owner was not told their salon was approved and is live';
  end if;

  -- Closed by its own owner: nothing.
  delete from notifications where profile_id = owner_;
  perform auth.login_as(owner_);
  set local role authenticated;
  perform close_my_salon(salon);
  reset role;
  if exists (select 1 from notifications where profile_id = owner_ and template = 'salon_closed') then
    raise exception 'FAIL 141c: an owner was notified about closing their own salon';
  end if;

  -- Closed by Saloni: the former owner is told, and why.
  insert into salons (id, owner_id, slug, name_en, name_ar, cr_number)
  values ('c1390000-0000-0000-0000-0000000000a3', owner_, 'notice-close', 'Shut', 'مغلق', '4040139139');
  perform auth.login_as(admin_);
  set local role authenticated;
  perform admin_close_salon('c1390000-0000-0000-0000-0000000000a3', 'Repeated complaints.');
  reset role;
  if not exists (select 1 from notifications where profile_id = owner_ and template = 'salon_closed'
                  and payload ->> 'reason' = 'Repeated complaints.') then
    raise exception 'FAIL 141d: an owner was not told Saloni closed their salon, or why';
  end if;

  update notification_settings set notices_enabled = false;
  raise notice 'PASS 141: an owner hears what Saloni decided about their salon';
end
$$;
reset role;


-- ---------------------------------------------------------------------------
-- 142-145. The third audit (0029). Each was demonstrated against the schema
--          before it was fixed, and each assertion fails against 0028.
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('c1420000-0000-0000-0000-0000000000a1', 'owner-142@example.test'),
  ('c1420000-0000-0000-0000-0000000000a2', 'rival-142@example.test'),
  ('c1420000-0000-0000-0000-0000000000a3', 'cust-142@example.test'),
  ('c1420000-0000-0000-0000-0000000000a4', 'admin-142@example.test');
update profiles set role = 'admin' where id = 'c1420000-0000-0000-0000-0000000000a4';

insert into salons (id, owner_id, slug, name_en, name_ar, cr_number) values
  ('c1420000-0000-0000-0000-0000000000b1', 'c1420000-0000-0000-0000-0000000000a1', 'audit-142', 'Audit', 'تدقيق', '1420142014'),
  ('c1420000-0000-0000-0000-0000000000b2', 'c1420000-0000-0000-0000-0000000000a2', 'rival-142', 'Rival', 'منافس', '1420142015');
update salons set is_verified = true where id = 'c1420000-0000-0000-0000-0000000000b1';
update salons set is_published = true where id = 'c1420000-0000-0000-0000-0000000000b1';
insert into staff (id, salon_id, name_en, name_ar, initials) values
  ('c1420000-0000-0000-0000-0000000000c1', 'c1420000-0000-0000-0000-0000000000b1', 'Fatima', 'فاطمة', 'F');

-- 142. M1 + M2: a web device is an address at a push service, and an account
--      keeps ten of them.
do $$
declare
  cust constant uuid := 'c1420000-0000-0000-0000-0000000000a3';
  n integer;
begin
  perform auth.login_as(cust);
  set local role authenticated;

  -- The demonstrated attack: an internal address, accepted and handed to the
  -- service-role worker.
  begin
    perform register_push_device('http://169.254.169.254/latest/meta-data/', 'k', 'a', 'web', '');
    raise exception 'FAIL 142a: registered a cloud metadata address as a push device';
  exception when sqlstate 'SL022' then null;
  end;
  begin
    perform register_push_device('https://10.0.0.5:6379/', 'k', 'a', 'web', '');
    raise exception 'FAIL 142b: registered a private address as a push device';
  exception when sqlstate 'SL022' then null;
  end;
  -- A look-alike host: the name has to END where the service's does.
  begin
    perform register_push_device('https://fcm.googleapis.com.evil.example/x', 'k', 'a', 'web', '');
    raise exception 'FAIL 142c: registered a look-alike of FCM';
  exception when sqlstate 'SL022' then null;
  end;

  -- Real ones still work.
  perform register_push_device('https://fcm.googleapis.com/fcm/send/real-142', 'k', 'a', 'web', 'Pixel');
  perform register_push_device('https://web.push.apple.com/QWxw-142', 'k2', 'a2', 'web', 'iPhone');
  perform register_push_device('https://wns2-par02p.notify.windows.com/w/?token=142', 'k3', 'a3', 'web', 'Edge');

  -- 2,000 was the demonstration; fifteen is enough to prove the cap.
  for i in 1..15 loop
    perform register_push_device('https://fcm.googleapis.com/fcm/send/flood-142-' || i, 'k' || i, 'a' || i, 'web', '');
  end loop;
  select count(*) into n from push_subscriptions;
  if n <> 10 then
    raise exception 'FAIL 142d: an account holds % devices, expected the cap of 10', n;
  end if;
  if not exists (select 1 from push_subscriptions where endpoint like '%flood-142-15') then
    raise exception 'FAIL 142e: the cap evicted the newest device rather than the oldest';
  end if;

  -- The worker's failure text is not the account's to read: that was the
  -- channel the scan results came back through.
  begin
    perform error from notifications limit 1;
    raise exception 'FAIL 142f: an account can read notifications.error';
  exception when insufficient_privilege then null;
  end;
  perform count(id) from notifications;  -- its own rows, still readable
  reset role;

  -- The constraint, not only the function: a row written by any other path
  -- (a future function, the dashboard) is refused too.
  begin
    insert into push_subscriptions (profile_id, platform, endpoint, p256dh, auth)
    values (cust, 'web', 'https://attacker.example/push', 'k', 'a');
    raise exception 'FAIL 142g: the table accepted a non-push-service endpoint';
  exception when check_violation then null;
  end;

  delete from push_subscriptions where profile_id = cust;
  raise notice 'PASS 142: a push device is a push service address, ten per account';
end
$$;
reset role;

-- 143. M2: a claimed message is not due again for five minutes, so a worker
--      killed mid-batch cannot spend everybody's retries in five ticks.
do $$
declare
  cust constant uuid := 'c1420000-0000-0000-0000-0000000000a3';
  v_id uuid;
  v_after timestamptz;
  again integer;
begin
  insert into push_subscriptions (profile_id, platform, endpoint, p256dh, auth)
  values (cust, 'web', 'https://fcm.googleapis.com/fcm/send/claim-143', 'k', 'a');
  insert into notifications (profile_id, channel, template, payload, locale, send_after)
  values (cust, 'push', 'new_message', '{"kind":"message"}', 'en', now() - interval '1 minute')
  returning id into v_id;

  set local role service_role;
  perform * from claim_pending_notifications(200);
  -- Killed here: neither marked sent nor failed. The next tick:
  select count(*) into again from claim_pending_notifications(200) c where c.id = v_id;
  reset role;

  select send_after into v_after from notifications where id = v_id;
  if v_after < now() + interval '4 minutes' then
    raise exception 'FAIL 143a: a claimed message is due again at %', v_after;
  end if;
  if again <> 0 then
    raise exception 'FAIL 143b: a message claimed a moment ago was claimed again';
  end if;

  delete from notifications where id = v_id;
  delete from push_subscriptions where profile_id = cust;
  raise notice 'PASS 143: a claimed message waits five minutes before it can be claimed again';
end
$$;
reset role;

-- 144. M3: a completed visit stays completed — the owner held the one switch
--      that decided what they owe.
do $$
declare
  owner_ constant uuid := 'c1420000-0000-0000-0000-0000000000a1';
  cust   constant uuid := 'c1420000-0000-0000-0000-0000000000a3';
  salon  constant uuid := 'c1420000-0000-0000-0000-0000000000b1';
  done_  constant uuid := 'c1420000-0000-0000-0000-0000000000d1';
  live_  constant uuid := 'c1420000-0000-0000-0000-0000000000d2';
  visits integer;
  st booking_status;
begin
  insert into bookings (id, reference, customer_id, salon_id, staff_id, starts_at, ends_at,
                        status, subtotal_halalas, total_halalas, commission_halalas) values
    (done_, 'SL-AUD144A', cust, salon, 'c1420000-0000-0000-0000-0000000000c1',
     now() - interval '3 days', now() - interval '3 days' + interval '1 hour', 'completed', 10000, 11500, 1000),
    (live_, 'SL-AUD144B', cust, salon, 'c1420000-0000-0000-0000-0000000000c1',
     now() - interval '2 days', now() - interval '2 days' + interval '1 hour', 'confirmed', 10000, 11500, 1000);
  insert into reviews (booking_id, salon_id, customer_id, rating, body)
  values (done_, salon, cust, 5, 'Lovely.');

  perform auth.login_as(owner_);
  set local role authenticated;

  -- The demonstrated attack: complete, collect the review, flip to no-show.
  foreach st in array array['no_show', 'cancelled', 'confirmed', 'pending']::booking_status[] loop
    begin
      update bookings set status = st where id = done_;
      raise exception 'FAIL 144a: an owner moved a completed visit to %', st;
    exception when insufficient_privilege then null;
    end;
  end loop;

  select bookings_count into visits
  from commission_statement(salon, now() - interval '30 days', now());
  if visits <> 1 then
    raise exception 'FAIL 144b: the statement counts % completed visits, expected 1', visits;
  end if;

  -- What the owner's screen does offer still works.
  update bookings set status = 'completed' where id = live_;
  reset role;

  -- A genuine mistake is corrected by Saloni in the Supabase dashboard's SQL
  -- editor, which runs with no JWT. No booking row policy names an
  -- administrator, so there is no in-app path, and this adds none.
  perform set_config('request.jwt.claims', '', true);
  update bookings set status = 'no_show' where id = live_;
  if (select status from bookings where id = live_) <> 'no_show' then
    raise exception 'FAIL 144c: the dashboard could not correct a completed visit';
  end if;

  raise notice 'PASS 144: a completed visit stays completed, unless Saloni corrects it in the dashboard';
end
$$;
reset role;

-- 145. M4: "Only you see this" is true — the reason for time off is the
--      owner's, and the table is readable by every visitor.
do $$
declare
  owner_ constant uuid := 'c1420000-0000-0000-0000-0000000000a1';
  rival  constant uuid := 'c1420000-0000-0000-0000-0000000000a2';
  salon  constant uuid := 'c1420000-0000-0000-0000-0000000000b1';
  got text;
  n integer;
begin
  insert into time_off (salon_id, staff_id, starts_at, ends_at, reason)
  values (salon, 'c1420000-0000-0000-0000-0000000000c1',
          now() + interval '1 day', now() + interval '1 day 2 hours', 'Hospital appointment');

  -- The demonstrated leak: a signed-out visitor read the reason.
  set local role anon;
  begin
    select reason into got from time_off where salon_id = salon;
    raise exception 'FAIL 145a: a visitor read a time-off reason: %', got;
  exception when insufficient_privilege then null;
  end;
  -- The period itself is not secret.
  select count(*) into n from time_off where salon_id = salon and ends_at > now();
  if n <> 1 then
    raise exception 'FAIL 145b: a visitor can no longer see that a period is blocked';
  end if;
  begin
    perform * from salon_time_off(salon, now(), now() + interval '7 days');
    raise exception 'FAIL 145c: a visitor called salon_time_off()';
  exception when insufficient_privilege then null;
  end;
  reset role;

  -- A signed-in customer or rival is no better placed.
  perform auth.login_as(rival);
  set local role authenticated;
  begin
    select reason into got from time_off where salon_id = salon;
    raise exception 'FAIL 145d: a signed-in account read another salon''s reason';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from salon_time_off(salon, now(), now() + interval '7 days');
    raise exception 'FAIL 145e: a rival read the salon''s time off through the function';
  exception when insufficient_privilege then null;
  end;
  reset role;

  -- The owner's calendar reads it.
  perform auth.login_as(owner_);
  set local role authenticated;
  select reason into got from salon_time_off(salon, now(), now() + interval '7 days');
  reset role;
  if got is distinct from 'Hospital appointment' then
    raise exception 'FAIL 145f: the owner cannot read their own reason (got %)', got;
  end if;

  raise notice 'PASS 145: a time-off reason is read by its own salon''s owner and nobody else';
end
$$;
reset role;


-- ---------------------------------------------------------------------------
-- 146-148. The rest of the third audit (0030). Each fails against 0029.
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('c1460000-0000-0000-0000-0000000000a1', 'owner-146@example.test'),
  ('c1460000-0000-0000-0000-0000000000a2', 'other-146@example.test');

-- 146. L1: nobody can link a reviewer across salons, or to the salon they own.
do $$
declare
  owner_ constant uuid := 'c1460000-0000-0000-0000-0000000000a1';
  other  constant uuid := 'c1460000-0000-0000-0000-0000000000a2';
  got uuid;
  n integer;
begin
  -- 145's fixtures: a published salon with a completed, reviewed visit.
  set local role anon;
  -- The demonstrated leak: a visitor read the reviewer's account id.
  begin
    select customer_id into got from reviews limit 1;
    raise exception 'FAIL 146a: a visitor read reviews.customer_id';
  exception when insufficient_privilege then null;
  end;
  begin
    select profile_id into got from staff limit 1;
    raise exception 'FAIL 146b: a visitor read staff.profile_id';
  exception when insufficient_privilege then null;
  end;
  -- What the pages need still reads: ratings, and the review text.
  select count(*) into n from salon_ratings;
  select count(*) into n from reviews where is_published;
  if n < 1 then
    raise exception 'FAIL 146c: a visitor can no longer read published reviews';
  end if;
  select count(*) into n from staff;
  reset role;

  perform auth.login_as(other);
  set local role authenticated;
  begin
    select owner_id into got from salons limit 1;
    raise exception 'FAIL 146d: a signed-in account read salons.owner_id';
  exception when insufficient_privilege then null;
  end;
  begin
    select customer_id into got from reviews limit 1;
    raise exception 'FAIL 146e: a signed-in account read reviews.customer_id';
  exception when insufficient_privilege then null;
  end;
  if my_salon_id() is not null then
    raise exception 'FAIL 146f: my_salon_id() named a salon for an account that owns none';
  end if;
  reset role;

  -- The owner still finds, reads and edits their own salon.
  insert into salons (id, owner_id, slug, name_en, name_ar, cr_number)
  values ('c1460000-0000-0000-0000-0000000000b1', owner_, 'mine-146', 'Mine', 'لي', '1460146014');
  perform auth.login_as(owner_);
  set local role authenticated;
  if my_salon_id() is distinct from 'c1460000-0000-0000-0000-0000000000b1' then
    raise exception 'FAIL 146g: my_salon_id() did not find the owner''s salon';
  end if;
  select count(*) into n from salons where id = 'c1460000-0000-0000-0000-0000000000b1';
  if n <> 1 then
    raise exception 'FAIL 146h: an owner can no longer read their own salon';
  end if;
  update salons set phone = '+966500000146' where id = 'c1460000-0000-0000-0000-0000000000b1';
  reset role;
  if (select phone from salons where id = 'c1460000-0000-0000-0000-0000000000b1') <> '+966500000146' then
    raise exception 'FAIL 146i: an owner can no longer edit their own salon';
  end if;

  raise notice 'PASS 146: reviewers, staff and owners cannot be linked by id';
end
$$;
reset role;

-- 147. L2: one salon per account, and a registration number is one live salon's.
do $$
declare
  owner_ constant uuid := 'c1460000-0000-0000-0000-0000000000a1';
  other  constant uuid := 'c1460000-0000-0000-0000-0000000000a2';
  theirs uuid;
begin
  -- The owner's one salon (146 makes it too; this stands on its own).
  insert into salons (id, owner_id, slug, name_en, name_ar, cr_number)
  values ('c1460000-0000-0000-0000-0000000000b1', owner_, 'mine-146', 'Mine', 'لي', '1460146014')
  on conflict (id) do nothing;

  -- The demonstrated flood: a second salon from an account that has one.
  perform auth.login_as(owner_);
  set local role authenticated;
  begin
    insert into salons (owner_id, slug, name_en, name_ar, cr_number)
    values (owner_, 'second-147', 'Second', 'ثان', '1470147014');
    raise exception 'FAIL 147a: an account registered a second salon';
  exception when sqlstate 'SL050' then null;
  end;
  reset role;

  -- Somebody else's number.
  perform auth.login_as(other);
  set local role authenticated;
  begin
    insert into salons (owner_id, slug, name_en, name_ar, cr_number)
    values (other, 'copy-147', 'Copy', 'نسخة', ' 1460146014 ');
    raise exception 'FAIL 147b: a salon registered with another salon''s CR number';
  exception when sqlstate 'SL051' then null;
  end;
  -- A number of its own is fine.
  insert into salons (owner_id, slug, name_en, name_ar, cr_number)
  values (other, 'own-147', 'Own', 'خاص', '1470147015')
  returning id into theirs;
  -- And it cannot change to a taken one afterwards either.
  begin
    update salons set cr_number = '1460146014' where id = theirs;
    raise exception 'FAIL 147c: a salon changed its CR number to another salon''s';
  exception when sqlstate 'SL051' then null;
  end;
  reset role;

  -- A closed salon frees its number, so the business can register again.
  perform auth.login_as(owner_);
  set local role authenticated;
  perform close_my_salon('c1460000-0000-0000-0000-0000000000b1');
  reset role;
  perform auth.login_as(other);
  set local role authenticated;
  update salons set cr_number = '1460146014' where id = theirs;
  reset role;
  if (select cr_number from salons where id = theirs) <> '1460146014' then
    raise exception 'FAIL 147d: a closed salon''s CR number was not freed';
  end if;

  -- The dashboard (no browser role) is not what is being limited.
  insert into salons (owner_id, slug, name_en, name_ar, cr_number)
  values (other, 'dash-147', 'Dash', 'لوحة', '1460146014');

  raise notice 'PASS 147: one salon per account, one live salon per CR number';
end
$$;
reset role;

-- 148. L6: a name is at most 60 characters, however it arrives.
do $$
declare
  other constant uuid := 'c1460000-0000-0000-0000-0000000000a2';
  n integer;
begin
  perform auth.login_as(other);
  set local role authenticated;
  begin
    update profiles set full_name = repeat('x', 61) where id = other;
    raise exception 'FAIL 148a: a 61-character name was stored';
  exception when check_violation then null;
  end;
  update profiles set full_name = repeat('x', 60) where id = other;
  reset role;

  -- Sign-up metadata is cut, not refused: the sign-up itself must not fail.
  insert into auth.users (id, email, raw_user_meta_data)
  values ('c1460000-0000-0000-0000-0000000000a3', 'long-148@example.test',
          jsonb_build_object('full_name', repeat('y', 5000)));
  select char_length(full_name) into n from profiles where id = 'c1460000-0000-0000-0000-0000000000a3';
  if n <> 60 then
    raise exception 'FAIL 148b: a sign-up name arrived % characters long', n;
  end if;

  raise notice 'PASS 148: a name is at most 60 characters, however it arrives';
end
$$;
reset role;


-- ---------------------------------------------------------------------------
-- 149. The reviewers' sign-in (0031): five wrong codes an hour, and nothing
--      about it reachable from the browser.
-- ---------------------------------------------------------------------------
do $$
declare
  n integer;
begin
  -- No browser role can see the count, reset it, or ask whether it is open.
  set local role anon;
  begin
    perform review_sign_in_allowed();
    raise exception 'FAIL 149a: a visitor asked whether the review sign-in is open';
  exception when insufficient_privilege then null;
  end;
  reset role;
  perform auth.login_as('11111111-1111-1111-1111-111111111111');
  set local role authenticated;
  begin
    perform review_sign_in_failed();
    raise exception 'FAIL 149b: a signed-in account could record a failed review sign-in';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from review_sign_in_failures;
    raise exception 'FAIL 149c: a signed-in account could clear the review sign-in lock';
  exception when insufficient_privilege then null;
  end;
  reset role;

  -- Each layer on its own, not only the two together: the functions run with
  -- the caller's rights, so a stray grant on one is still stopped by the
  -- table — and a stray grant on the table by the functions. Checked by name,
  -- so removing either layer fails here even while the other still holds.
  if has_function_privilege('anon', 'review_sign_in_allowed()', 'execute')
     or has_function_privilege('authenticated', 'review_sign_in_allowed()', 'execute')
     or has_function_privilege('anon', 'review_sign_in_failed()', 'execute')
     or has_function_privilege('authenticated', 'review_sign_in_failed()', 'execute') then
    raise exception 'FAIL 149h: a browser role can execute a review sign-in function';
  end if;
  if has_table_privilege('anon', 'review_sign_in_failures', 'select, insert, update, delete')
     or has_table_privilege('authenticated', 'review_sign_in_failures', 'select, insert, update, delete') then
    raise exception 'FAIL 149i: a browser role holds a privilege on review_sign_in_failures';
  end if;

  -- The worker's role: open, then locked after the fifth wrong code.
  delete from review_sign_in_failures;
  set local role service_role;
  if not review_sign_in_allowed() then
    raise exception 'FAIL 149d: the review sign-in was locked before anybody guessed';
  end if;
  for i in 1..4 loop perform review_sign_in_failed(); end loop;
  if not review_sign_in_allowed() then
    raise exception 'FAIL 149e: four wrong codes locked the review sign-in';
  end if;
  perform review_sign_in_failed();
  if review_sign_in_allowed() then
    raise exception 'FAIL 149f: five wrong codes in an hour did not lock the review sign-in';
  end if;
  reset role;

  -- An hour later it opens again.
  update review_sign_in_failures set at = now() - interval '61 minutes';
  set local role service_role;
  if not review_sign_in_allowed() then
    raise exception 'FAIL 149g: the review sign-in stayed locked after the hour';
  end if;
  reset role;
  delete from review_sign_in_failures;

  raise notice 'PASS 149: the reviewers'' sign-in locks after five wrong codes, and the browser cannot touch it';
end
$$;
reset role;


-- ---------------------------------------------------------------------------
-- 150. A phone registers a Firebase token, and only something shaped like one
--      (0032).
-- ---------------------------------------------------------------------------
do $$
declare
  cust constant uuid := 'c1420000-0000-0000-0000-0000000000a3';
  token constant text := 'dQw4w9WgXcQ:APA91bH' || repeat('x7_K-', 30);
  n integer;
begin
  perform auth.login_as(cust);
  set local role authenticated;
  perform register_push_device(token, '', '', 'android', 'Android app');
  perform register_push_device(token || 'ios', '', '', 'ios', 'iPhone app');
  select count(*) into n from push_subscriptions where endpoint like 'dQw4w9WgXcQ%';
  if n <> 2 then
    raise exception 'FAIL 150a: a real-shaped token was not registered (% rows)', n;
  end if;

  begin
    perform register_push_device('https://attacker.example/collect', '', '', 'android', '');
    raise exception 'FAIL 150b: a web address was registered as an Android token';
  exception when check_violation then null;
  end;
  begin
    perform register_push_device(repeat('a', 501), '', '', 'ios', '');
    raise exception 'FAIL 150c: a 501-character iPhone token was registered';
  exception when check_violation then null;
  end;
  begin
    perform register_push_device('<script>alert(1)</script>xxxxxxxx', '', '', 'android', '');
    raise exception 'FAIL 150d: markup was registered as an Android token';
  exception when check_violation then null;
  end;
  reset role;

  delete from push_subscriptions where profile_id = cust;
  raise notice 'PASS 150: a phone registers a Firebase token, and only something shaped like one';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 151. The salon is told when a customer books (0033) — and not about a
--      walk-in it typed itself, its owner's own booking, or anything while
--      the switch is off.
-- ---------------------------------------------------------------------------
do $$
declare
  owner_id constant uuid := 'c1510000-0000-0000-0000-000000000001';
  cust     constant uuid := 'c1510000-0000-0000-0000-000000000002';
  salon    constant uuid := 'c1510000-0000-0000-0000-0000000000a1';
  stylist  constant uuid := 'c1510000-0000-0000-0000-0000000000b1';
  svc      constant uuid := 'c1510000-0000-0000-0000-0000000000c1';
  made     record;
  r        notifications%rowtype;
  n        integer;
  day      date := test_day(3);
begin
  insert into auth.users (id, email) values (owner_id, 'owner151@example.com'), (cust, 'cust151@example.com');
  update profiles set locale = 'ar' where id = owner_id;
  update profiles set full_name = 'Huda A.' where id = cust;
  insert into salons (id, owner_id, slug, name_en, name_ar, is_verified, is_published, cr_number)
  values (salon, owner_id, 'alert-151', 'Alert Salon', 'صالون التنبيه ١٥١', true, true, '1010151151');
  insert into staff (id, salon_id, name_en, name_ar) values (stylist, salon, 'Reem S.', 'ريم س.');
  insert into services (id, salon_id, name_en, name_ar, duration_minutes, price_halalas)
  values (svc, salon, 'Blow-dry', 'تصفيف', 45, 10000);
  insert into working_hours (salon_id, day_of_week, opens_at, closes_at)
  select salon, d, time '10:00', time '23:00' from generate_series(0, 6) d;
  insert into push_subscriptions (profile_id, endpoint, p256dh, auth)
  values (owner_id, 'https://fcm.googleapis.com/fcm/send/owner-151', 'k', 'a');

  -- Off: a customer books and nothing is queued for the owner.
  update notification_settings set owner_booking_alerts = false, notices_enabled = false, channels = '{push}';
  set constraints bookings_notify_owner deferred;
  perform auth.login_as(cust);
  set local role authenticated;
  select * into made from create_booking(salon, null, array[svc], (day + time '12:00') at time zone 'Asia/Riyadh', 'cash');
  reset role;
  set constraints bookings_notify_owner immediate;
  select count(*) into n from notifications where booking_id = made.booking_id and profile_id = owner_id;
  if n <> 0 then
    raise exception 'FAIL 151a: % owner alerts queued while the switch is off', n;
  end if;

  -- On, and independent of 0028's customer notices, which stay off.
  update notification_settings set owner_booking_alerts = true;
  set constraints bookings_notify_owner deferred;
  perform auth.login_as(cust);
  set local role authenticated;
  select * into made from create_booking(salon, stylist, array[svc], (day + time '15:00') at time zone 'Asia/Riyadh', 'mada');
  reset role;
  set constraints bookings_notify_owner immediate;
  select * into r from notifications
   where booking_id = made.booking_id and profile_id = owner_id and template = 'salon_new_booking';
  if r.id is null or r.channel <> 'push' or r.send_after > now() + interval '1 minute' then
    raise exception 'FAIL 151b: no immediate push to the owner when a customer booked';
  end if;
  if r.locale <> 'ar' or r.payload ->> 'kind' <> 'salon_new_booking'
     or r.payload -> 'services' ->> 'ar' <> 'تصفيف'
     or r.payload -> 'staff' ->> 'en' <> 'Reem S.'
     or r.payload ->> 'customer' <> 'Huda A.'
     or r.payload ->> 'reference' is null then
    raise exception 'FAIL 151c: the alert does not say what, with whom and for whom, in the owner''s language: %', r.payload;
  end if;
  -- Guarantee 9: a display name and nothing else about the customer.
  if r.payload::text like '%cust151%' or r.payload ? 'email' or r.payload ? 'phone' then
    raise exception 'FAIL 151d: the alert carries the customer''s contact details: %', r.payload;
  end if;
  if exists (select 1 from notifications where booking_id = made.booking_id and profile_id = cust) then
    raise exception 'FAIL 151e: the customer was sent something although customer notices are off';
  end if;

  -- A walk-in the owner typed: nothing.
  set constraints bookings_notify_owner deferred;
  perform auth.login_as(owner_id);
  set local role authenticated;
  select * into made from create_walkin_booking(salon, null, array[svc], (day + time '18:00') at time zone 'Asia/Riyadh', 'Sara', null);
  reset role;
  set constraints bookings_notify_owner immediate;
  if exists (select 1 from notifications where booking_id = made.booking_id) then
    raise exception 'FAIL 151f: the owner was alerted about a walk-in they wrote down themselves';
  end if;

  -- The owner booking at their own salon: nothing.
  set constraints bookings_notify_owner deferred;
  perform auth.login_as(owner_id);
  set local role authenticated;
  select * into made from create_booking(salon, null, array[svc], (day + time '20:00') at time zone 'Asia/Riyadh', 'cash');
  reset role;
  set constraints bookings_notify_owner immediate;
  if exists (select 1 from notifications where booking_id = made.booking_id and template = 'salon_new_booking') then
    raise exception 'FAIL 151g: the owner was alerted about their own booking';
  end if;

  -- An owner with no device and no e-mail channel: nothing undeliverable queued.
  delete from push_subscriptions where profile_id = owner_id;
  set constraints bookings_notify_owner deferred;
  perform auth.login_as(cust);
  set local role authenticated;
  select * into made from create_booking(salon, null, array[svc], (day + time '13:00') at time zone 'Asia/Riyadh', 'cash');
  reset role;
  set constraints bookings_notify_owner immediate;
  if exists (select 1 from notifications where booking_id = made.booking_id and profile_id = owner_id) then
    raise exception 'FAIL 151h: an alert was queued for an owner with nothing to receive it';
  end if;

  -- Nobody in the browser can queue one for somebody else's salon.
  perform auth.login_as(cust);
  set local role authenticated;
  begin
    perform enqueue_owner_booking_alert(made.booking_id);
    raise exception 'FAIL 151i: a customer called the owner-alert function directly';
  exception when insufficient_privilege then null;
  end;
  reset role;

  update notification_settings set owner_booking_alerts = false;
  raise notice 'PASS 151: the salon is told when a customer books, and not otherwise';
end
$$;
reset role;

-- ---------------------------------------------------------------------------
-- 152. A visit completes itself when it is over (0034) — and only then, only
--      by the function, and an automatic one can be called a no-show for 48
--      hours, while nobody has reviewed it.
-- ---------------------------------------------------------------------------
do $$
declare
  owner_id constant uuid := 'c1520000-0000-0000-0000-000000000001';
  cust     constant uuid := 'c1520000-0000-0000-0000-000000000002';
  other    constant uuid := 'c1520000-0000-0000-0000-000000000003';
  salon    constant uuid := 'c1520000-0000-0000-0000-0000000000a1';
  stylist  constant uuid := 'c1520000-0000-0000-0000-0000000000b1';
  done1    constant uuid := 'c1520000-0000-0000-0000-0000000000d1';
  done2    constant uuid := 'c1520000-0000-0000-0000-0000000000d2';
  ahead    constant uuid := 'c1520000-0000-0000-0000-0000000000d3';
  manual   constant uuid := 'c1520000-0000-0000-0000-0000000000d4';
  old_one  constant uuid := 'c1520000-0000-0000-0000-0000000000d5';
  rival    constant uuid := 'c1520000-0000-0000-0000-0000000000d6';
  st       booking_status;
  n        integer;
begin
  perform auth.login_as(null);
  insert into auth.users (id, email) values
    (owner_id, 'owner152@example.com'), (cust, 'cust152@example.com'), (other, 'other152@example.com');
  insert into salons (id, owner_id, slug, name_en, name_ar, is_verified, is_published, cr_number)
  values (salon, owner_id, 'auto-152', 'Auto Salon', 'صالون ١٥٢', true, true, '1010152152');
  insert into staff (id, salon_id, name_en, name_ar) values (stylist, salon, 'S', 'س');
  -- Written as the dashboard would (no JWT), in the past and the future.
  insert into bookings (id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
                        subtotal_halalas, total_halalas) values
    (done1, 'SL-A1520001', cust, salon, stylist, now() - interval '3 hours', now() - interval '2 hours', 'confirmed', 10000, 11500),
    (done2, 'SL-A1520002', cust, salon, stylist, now() - interval '6 hours', now() - interval '5 hours', 'in_progress', 10000, 11500),
    (ahead, 'SL-A1520003', cust, salon, stylist, now() + interval '1 day', now() + interval '1 day 1 hour', 'confirmed', 10000, 11500),
    (manual, 'SL-A1520004', cust, salon, stylist, now() - interval '9 hours', now() - interval '8 hours', 'completed', 10000, 11500),
    (old_one, 'SL-A1520005', cust, salon, stylist, now() - interval '4 days', now() - interval '4 days' + interval '1 hour', 'confirmed', 10000, 11500);

  -- A customer cannot complete their own booking by writing the status.
  perform auth.login_as(cust);
  set local role authenticated;
  begin
    update bookings set status = 'completed' where id = done1;
    raise exception 'FAIL 152a: a customer marked their own booking completed';
  exception when insufficient_privilege then null;
  end;
  -- Nor fake the automatic stamp, which is in no grant.
  begin
    update bookings set auto_completed_at = now(), status = 'completed' where id = done1;
    raise exception 'FAIL 152b: a customer wrote auto_completed_at';
  exception when insufficient_privilege then null;
  end;
  reset role;

  -- Somebody unrelated completes nothing of this salon's.
  perform auth.login_as(other);
  set local role authenticated;
  select complete_finished_bookings() into n;
  reset role;
  if n <> 0 or (select status from bookings where id = done1) <> 'confirmed' then
    raise exception 'FAIL 152c: an unrelated account completed % of somebody else''s visits', n;
  end if;

  -- The customer's own call completes their finished visits, not the future one.
  perform auth.login_as(cust);
  set local role authenticated;
  select complete_finished_bookings() into n;
  reset role;
  if n <> 3 then
    raise exception 'FAIL 152d: % visits completed, expected the three that are over', n;
  end if;
  if exists (select 1 from bookings where id in (done1, done2, old_one)
              and (status <> 'completed' or auto_completed_at is null)) then
    raise exception 'FAIL 152e: a finished visit was not completed and stamped';
  end if;
  if (select status from bookings where id = ahead) <> 'confirmed' then
    raise exception 'FAIL 152f: a visit still to come was completed';
  end if;

  -- The owner's day completes too, and says which were automatic.
  perform auth.login_as(null);
  update bookings set status = 'confirmed', auto_completed_at = null where id = done1;
  perform auth.login_as(owner_id);
  set local role authenticated;
  if not exists (select 1 from salon_day(salon, ((now() - interval '2 hours') at time zone 'Asia/Riyadh')::date)
                  where booking_id = done1 and status = 'completed' and auto_completed) then
    raise exception 'FAIL 152g: reading the owner''s day did not complete a finished visit';
  end if;

  -- An automatic completion can be a no-show, soon after...
  update bookings set status = 'no_show' where id = done1;
  select status into st from bookings where id = done1;
  if st <> 'no_show' then
    raise exception 'FAIL 152h: the owner could not call an automatic completion a no-show';
  end if;
  -- ...but not one the owner completed by hand (0029 still holds)...
  begin
    update bookings set status = 'no_show' where id = manual;
    raise exception 'FAIL 152i: a hand-completed visit was turned into a no-show';
  exception when insufficient_privilege then null;
  end;
  -- ...nor after 48 hours...
  begin
    update bookings set status = 'no_show' where id = old_one;
    raise exception 'FAIL 152j: a visit completed four days ago was turned into a no-show';
  exception when insufficient_privilege then null;
  end;
  reset role;
  -- ...nor once it has been reviewed.
  insert into reviews (booking_id, salon_id, customer_id, rating, body)
  values (done2, salon, cust, 5, 'Lovely');
  perform auth.login_as(owner_id);
  set local role authenticated;
  begin
    update bookings set status = 'no_show' where id = done2;
    raise exception 'FAIL 152k: a reviewed visit was turned into a no-show';
  exception when insufficient_privilege then null;
  end;
  reset role;

  -- A rival owner's call completes nothing here.
  insert into bookings (id, reference, customer_id, salon_id, staff_id, starts_at, ends_at, status,
                        subtotal_halalas, total_halalas)
  values (rival, 'SL-A1520006', other, salon, stylist, now() - interval '12 hours', now() - interval '11 hours',
          'confirmed', 10000, 11500);
  perform auth.login_as('c1390000-0000-0000-0000-000000000001');
  set local role authenticated;
  perform complete_finished_bookings();
  reset role;
  if (select status from bookings where id = rival) <> 'confirmed' then
    raise exception 'FAIL 152l: another salon''s owner completed this salon''s visit';
  end if;

  -- With no JWT (the scheduled job) everybody's are completed.
  perform auth.login_as(null);
  perform complete_finished_bookings();
  if (select status from bookings where id = rival) <> 'completed' then
    raise exception 'FAIL 152m: the scheduled sweep left a finished visit open';
  end if;

  -- Nobody signed out can run it.
  set local role anon;
  begin
    perform complete_finished_bookings();
    raise exception 'FAIL 152n: an anonymous visitor ran the sweep';
  exception when insufficient_privilege then null;
  end;
  reset role;

  raise notice 'PASS 152: a visit completes itself when it is over, and the owner keeps the no-show';
end
$$;
reset role;

select 'ALL DATABASE TESTS PASSED' as result;
