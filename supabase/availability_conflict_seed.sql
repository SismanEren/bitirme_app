-- Run only in the test project. These fixed fictional IDs do not change existing fixtures.
begin;

with test_day as (
  select greatest(
    (transaction_timestamp() at time zone 'Europe/Istanbul')::date + 7,
    (
      select max((starts_at at time zone 'Europe/Istanbul')::date) + 1
      from private.section_open_windows
      where id = '6afdf52c-a797-4927-a993-0bdab9a0c001'
    )
  ) as date
),
windows(id, section_id) as (
  values
    ('c347b426-5562-4933-8c2d-0fdab2010001'::uuid, '4910d172-3d41-4cd0-9960-231045678003'::uuid),
    ('c347b426-5562-4933-8c2d-0fdab2010002', '4910d172-3d41-4cd0-9960-231045678004'),
    ('c347b426-5562-4933-8c2d-0fdab2010003', '4910d172-3d41-4cd0-9960-231045678006')
)
insert into private.section_open_windows (id, section_id, starts_at, ends_at)
select
  windows.id,
  windows.section_id,
  (test_day.date + time '13:00') at time zone 'Europe/Istanbul',
  (test_day.date + time '20:00') at time zone 'Europe/Istanbul'
from windows cross join test_day
on conflict (id) do update
set starts_at = excluded.starts_at,
    ends_at = excluded.ends_at,
    removed_at = null;

with fixtures(id, window_id, status) as (
  values
    ('8963634b-85b9-4d7d-9856-19dd580d0001'::uuid, 'c347b426-5562-4933-8c2d-0fdab2010001'::uuid, 'CONFIRMED'),
    ('8963634b-85b9-4d7d-9856-19dd580d0002', 'c347b426-5562-4933-8c2d-0fdab2010003', 'CANCELLED_BY_VENUE')
)
insert into private.reservations (
  id, section_id, source, status, starts_at, ends_at, cleaning_ends_at
)
select
  fixture.id, opening.section_id, 'EXTERNAL', fixture.status,
  opening.starts_at + interval '1 hour',
  opening.starts_at + interval '2 hours',
  opening.starts_at + interval '3 hours'
from fixtures as fixture
join private.section_open_windows as opening on opening.id = fixture.window_id
on conflict (id) do update
set status = excluded.status,
    starts_at = excluded.starts_at,
    ends_at = excluded.ends_at,
    cleaning_ends_at = excluded.cleaning_ends_at;

insert into private.calendar_blocks (id, section_id, reason_type, starts_at, ends_at)
select
  '409014be-af83-4da4-adbb-d05ee21a0001', section_id, 'MANUAL',
  starts_at + interval '4 hours', starts_at + interval '5 hours'
from private.section_open_windows
where id = 'c347b426-5562-4933-8c2d-0fdab2010002'
on conflict (id) do update
set starts_at = excluded.starts_at,
    ends_at = excluded.ends_at,
    removed_at = null;

insert into private.calendar_blocks (
  id, section_id, reason_type, source_reservation_id, starts_at, ends_at, removed_at
)
select
  '409014be-af83-4da4-adbb-d05ee21a0002', section_id, 'VENUE_CANCELLATION',
  id, starts_at, cleaning_ends_at, transaction_timestamp()
from private.reservations
where id = '8963634b-85b9-4d7d-9856-19dd580d0002'
on conflict (id) do update
set starts_at = excluded.starts_at,
    ends_at = excluded.ends_at,
    removed_at = excluded.removed_at;

commit;

select (starts_at at time zone 'Europe/Istanbul')::date as deneme_tarihi
from private.section_open_windows
where id = 'c347b426-5562-4933-8c2d-0fdab2010001';
