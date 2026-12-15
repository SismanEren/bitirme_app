-- Test project only. Re-running moves these fixed fictional windows to a fresh test date.
with test_day as (
  select (statement_timestamp() at time zone 'Europe/Istanbul')::date + 7 as date
),
windows(id, section_id, starts_hour, ends_hour) as (
  values
    ('6afdf52c-a797-4927-a993-0bdab9a0c001'::uuid, '4910d172-3d41-4cd0-9960-231045678003'::uuid, 14, 16),
    ('6afdf52c-a797-4927-a993-0bdab9a0c002', '4910d172-3d41-4cd0-9960-231045678003', 16, 18),
    ('6afdf52c-a797-4927-a993-0bdab9a0c003', '4910d172-3d41-4cd0-9960-231045678004', 14, 16),
    ('6afdf52c-a797-4927-a993-0bdab9a0c004', '4910d172-3d41-4cd0-9960-231045678004', 17, 20),
    ('6afdf52c-a797-4927-a993-0bdab9a0c005', '4910d172-3d41-4cd0-9960-231045678001', 14, 21),
    ('6afdf52c-a797-4927-a993-0bdab9a0c006', '4910d172-3d41-4cd0-9960-231045678002', 18, 21),
    ('6afdf52c-a797-4927-a993-0bdab9a0c007', '4910d172-3d41-4cd0-9960-231045678006', 16, 19),
    ('6afdf52c-a797-4927-a993-0bdab9a0c008', '4910d172-3d41-4cd0-9960-231045678009', 22, 27)
)
insert into private.section_open_windows (id, section_id, starts_at, ends_at)
select
  windows.id,
  windows.section_id,
  (test_day.date + make_interval(hours => windows.starts_hour)) at time zone 'Europe/Istanbul',
  (test_day.date + make_interval(hours => windows.ends_hour)) at time zone 'Europe/Istanbul'
from windows cross join test_day
on conflict (id) do update
set starts_at = excluded.starts_at,
    ends_at = excluded.ends_at,
    removed_at = null;

select (starts_at at time zone 'Europe/Istanbul')::date as deneme_tarihi
from private.section_open_windows
where id = '6afdf52c-a797-4927-a993-0bdab9a0c001';
