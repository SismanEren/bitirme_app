-- Disposable local database only. Load after migrations.
begin;
do $$
begin
  if to_regclass('auth.reservation_test_stub') is null then
    raise exception 'The local Auth stub must be installed first';
  end if;
end;
$$;

insert into auth.users (id, phone, phone_confirmed_at) values
  ('b1000000-0000-4000-8000-000000000001', '+12025550123', clock_timestamp()),
  ('b1000000-0000-4000-8000-000000000002', '12025550124', clock_timestamp()),
  ('b1000000-0000-4000-8000-000000000003', '12025550125', null),
  ('b1000000-0000-4000-8000-000000000004', '12025550126', clock_timestamp());

insert into private.profiles (user_id, first_name, last_name) values
  ('b1000000-0000-4000-8000-000000000001', 'Örnek', 'Katılımcı'),
  ('b1000000-0000-4000-8000-000000000002', 'Deneme', 'Katılımcı'),
  ('b1000000-0000-4000-8000-000000000003', 'Onaysız', 'Katılımcı');

insert into private.venues (id, name, description, district, is_published, offers_food_service)
values ('b2000000-0000-4000-8000-000000000001', 'Örnek Mekân', 'Kurgusal mekân', 'IZMIT', true, true);
insert into private.sections (id, venue_id, name, min_people, max_people)
values ('b3000000-0000-4000-8000-000000000001', 'b2000000-0000-4000-8000-000000000001', 'Örnek Bölüm', 10, 40);
insert into private.section_open_windows (section_id, starts_at, ends_at)
select 'b3000000-0000-4000-8000-000000000001', anchor_at + interval '1 hour', anchor_at + interval '8 days'
from auth.reservation_test_stub;
insert into private.section_weekly_rates (section_id, weekday, hourly_price_kurus)
select 'b3000000-0000-4000-8000-000000000001', day, 125000 from generate_series(1, 7) as day;
insert into private.meal_packages (id, venue_id, name, description, unit_price_kurus, is_offered)
values ('b4000000-0000-4000-8000-000000000001', 'b2000000-0000-4000-8000-000000000001',
  'Örnek Menü', 'İlk yemek açıklaması', 2500, true);
insert into private.venue_extra_services (id, venue_id, service_type, name, description, price_kurus, is_offered)
values ('b5000000-0000-4000-8000-000000000001', 'b2000000-0000-4000-8000-000000000001',
  'DECORATION', 'Örnek Süsleme', 'Kurgusal süsleme', 12000, true);
insert into private.venue_assignments (user_id, venue_id) values
  ('b1000000-0000-4000-8000-000000000002', 'b2000000-0000-4000-8000-000000000001'),
  ('b1000000-0000-4000-8000-000000000004', 'b2000000-0000-4000-8000-000000000001');
commit;
