-- Fictional entries for local development and the test project.
insert into private.venues (id, name, description, district, is_published)
values
  ('2668b5e3-8c2b-43be-9b7c-83b745123001', 'Akasya Avlu', 'Açık avlulu bir doğum günü mekânı.', 'IZMIT', true),
  ('2668b5e3-8c2b-43be-9b7c-83b745123002', 'Bulut Köşkü', 'Aydınlık iç mekânı olan bir kutlama salonu.', 'IZMIT', true),
  ('2668b5e3-8c2b-43be-9b7c-83b745123003', 'Çamlık Bahçe', 'Çam ağaçlarıyla çevrili bir bahçe.', 'IZMIT', true),
  ('2668b5e3-8c2b-43be-9b7c-83b745123004', 'Deniz Feneri Salonu', 'Deniz temalı kapalı bir kutlama salonu.', 'IZMIT', true),
  ('2668b5e3-8c2b-43be-9b7c-83b745123005', 'Funda Teras', 'Açık havada kutlama için bir teras.', 'IZMIT', true),
  ('2668b5e3-8c2b-43be-9b7c-83b745123006', 'Gün Işığı Atölyesi', 'Küçük gruplar için atölye tarzında bir mekân.', 'IZMIT', true),
  ('2668b5e3-8c2b-43be-9b7c-83b745123007', 'Ihlamur Evi', 'Aile kutlamalarına uygun, ev düzeninde bir salon.', 'IZMIT', true),
  ('2668b5e3-8c2b-43be-9b7c-83b745123008', 'Kâğıt Uçak Salonu', 'Çocuk doğum günleri için tasarlanmış bir salon.', 'IZMIT', true),
  ('2668b5e3-8c2b-43be-9b7c-83b745123009', 'Mavi Merdiven', 'Bir iç avluya açılan kapalı kutlama alanı.', 'IZMIT', true),
  ('2668b5e3-8c2b-43be-9b7c-83b745123010', 'Yelken Bahçesi', 'Bahçe ve kapalı oturma alanı olan bir mekân.', 'IZMIT', true)
on conflict (id) do nothing;

-- Fictional sections for testing lower and upper capacity limits.
insert into private.sections (id, venue_id, name, min_people, max_people)
values
  ('4910d172-3d41-4cd0-9960-231045678001', '2668b5e3-8c2b-43be-9b7c-83b745123001', 'Küçük Avlu', null, 12),
  ('4910d172-3d41-4cd0-9960-231045678002', '2668b5e3-8c2b-43be-9b7c-83b745123001', 'Büyük Avlu', 30, 60),
  ('4910d172-3d41-4cd0-9960-231045678003', '2668b5e3-8c2b-43be-9b7c-83b745123002', 'Köşk Salonu', 12, 30),
  ('4910d172-3d41-4cd0-9960-231045678004', '2668b5e3-8c2b-43be-9b7c-83b745123003', 'Çamlık Alanı', 20, 65),
  ('4910d172-3d41-4cd0-9960-231045678005', '2668b5e3-8c2b-43be-9b7c-83b745123004', 'Fener Salonu', 30, 100),
  ('4910d172-3d41-4cd0-9960-231045678006', '2668b5e3-8c2b-43be-9b7c-83b745123005', 'Açık Teras', null, 25),
  ('4910d172-3d41-4cd0-9960-231045678007', '2668b5e3-8c2b-43be-9b7c-83b745123006', 'Atölye', null, 18),
  ('4910d172-3d41-4cd0-9960-231045678008', '2668b5e3-8c2b-43be-9b7c-83b745123007', 'Ev Salonu', 8, 24),
  ('4910d172-3d41-4cd0-9960-231045678009', '2668b5e3-8c2b-43be-9b7c-83b745123008', 'Uçak Salonu', 10, 35),
  ('4910d172-3d41-4cd0-9960-231045678010', '2668b5e3-8c2b-43be-9b7c-83b745123008', 'Oyun Alanı', 12, 28),
  ('4910d172-3d41-4cd0-9960-231045678011', '2668b5e3-8c2b-43be-9b7c-83b745123009', 'Avlu Salonu', 16, 40),
  ('4910d172-3d41-4cd0-9960-231045678012', '2668b5e3-8c2b-43be-9b7c-83b745123010', 'Yelken Bahçe Alanı', 40, 120)
on conflict (id) do nothing;
