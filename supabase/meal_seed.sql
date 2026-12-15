-- Fictional meal package for the existing paper airplane venue. Test project only.
begin;

update private.venues
set offers_food_service = true
where id = '2668b5e3-8c2b-43be-9b7c-83b745123008';

insert into private.meal_packages (
  id, venue_id, name, description, unit_price_kurus, minimum_lead_minutes, is_offered
)
values (
  'a47774c5-b3cd-41be-aba2-54c0bce10001',
  '2668b5e3-8c2b-43be-9b7c-83b745123008',
  'Doğum Günü Menüsü', 'Mini sandviç, meyve ve içecek.', 10000, 60, true
)
on conflict (id) do nothing;

commit;
