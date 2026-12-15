-- Test project only. Adds a Saturday-to-Sunday fixture with two eligible sections.
begin;

with base_date as (
  select greatest(
    (transaction_timestamp() at time zone 'Europe/Istanbul')::date + 7,
    (select max((starts_at at time zone 'Europe/Istanbul')::date) + 1
     from private.section_open_windows
     where id in ('c347b426-5562-4933-8c2d-0fdab2010001', '6afdf52c-a797-4927-a993-0bdab9a0c001'))
  ) as date
),
test_day as (
  select date + ((13 - extract(isodow from date)::int) % 7) as date
  from base_date
),
windows(id, section_id) as (
  values
    ('0478ca83-75de-4f10-aa7e-485fa1210001'::uuid, '4910d172-3d41-4cd0-9960-231045678009'::uuid),
    ('0478ca83-75de-4f10-aa7e-485fa1210002', '4910d172-3d41-4cd0-9960-231045678010')
)
insert into private.section_open_windows (id, section_id, starts_at, ends_at)
select windows.id, windows.section_id,
       (test_day.date + time '22:00') at time zone 'Europe/Istanbul',
       (test_day.date + 1 + time '03:00') at time zone 'Europe/Istanbul'
from test_day cross join windows
on conflict (id) do update
set starts_at = excluded.starts_at, ends_at = excluded.ends_at, removed_at = null;

with demo_sections as (
  select ('4910d172-3d41-4cd0-9960-231045678' || lpad(index::text, 3, '0'))::uuid as id,
         index
  from generate_series(1, 12) as demo(index)
)
insert into private.section_weekly_rates (section_id, weekday, hourly_price_kurus)
select section.id, day,
  case when demo.index = 9 and day = 6 then 70000
       when demo.index = 9 and day = 7 then 50000
       when demo.index = 10 then 80000
       else 60000 end
from demo_sections as demo
join private.sections as section on section.id = demo.id
cross join generate_series(1, 7) as week(day)
on conflict (section_id, weekday) do nothing;

commit;

select (starts_at at time zone 'Europe/Istanbul')::date as deneme_tarihi
from private.section_open_windows
where id = '0478ca83-75de-4f10-aa7e-485fa1210001';
