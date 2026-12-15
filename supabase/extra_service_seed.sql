-- Fictional extras for the existing test venue. Test project only.
begin;

insert into private.venue_extra_services (
  id, venue_id, service_type, name, description, price_kurus, minimum_lead_minutes, is_offered
)
values
  (
    'f160af6e-3802-4467-8732-b4f32fd10001',
    '2668b5e3-8c2b-43be-9b7c-83b745123008',
    'DECORATION', 'Süsleme', 'Balon ve doğum günü masası süslemesi.', 60000, 60, true
  ),
  (
    'f160af6e-3802-4467-8732-b4f32fd10002',
    '2668b5e3-8c2b-43be-9b7c-83b745123008',
    'PHOTOGRAPHY', 'Fotoğraf', 'Etkinlik boyunca temel fotoğraf çekimi.', 100000, 120, true
  )
on conflict (venue_id, service_type) do nothing;

commit;
