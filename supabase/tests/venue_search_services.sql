-- Local disposable PostgreSQL only. Run after reservation_test_fixture.sql.
begin;

do $service_cases$
declare
  v_full constant uuid := 'b2020000-0000-4000-8000-000000000001';
  v_partial constant uuid := 'b2020000-0000-4000-8000-000000000002';
  v_without_food constant uuid := 'b2020000-0000-4000-8000-000000000003';
  v_without_extras constant uuid := 'b2020000-0000-4000-8000-000000000004';
  v_day date;
  v_photo_lead integer;
  v_ids uuid[];
  v_hour integer;
  v_estimate bigint;
  v_base bigint;
  v_missing text[];
  v_wanted constant text[] := array['FOOD_SERVICE', 'DECORATION', 'PHOTOGRAPHY'];
begin
  if to_regclass('auth.reservation_test_stub') is null then
    raise exception 'The local Auth fixture is required';
  end if;
  select ((anchor_at + interval '2 days') at time zone 'Europe/Istanbul')::date
  into strict v_day from auth.reservation_test_stub;

  v_photo_lead := floor(extract(epoch from (
    ((v_day + time '15:30') at time zone 'Europe/Istanbul') - clock_timestamp()
  )) / 60)::int;

  insert into private.venues (id, name, description, district, is_published, offers_food_service)
  values
    (v_full, 'Tam Eşleşme', 'Hizmet kurgusu', 'IZMIT', true, true),
    (v_partial, 'Kısmi Eşleşme', 'Hizmet kurgusu', 'IZMIT', true, true),
    (v_without_food, 'Yemeksiz', 'Hizmet kurgusu', 'IZMIT', true, false),
    (v_without_extras, 'Hizmetsiz', 'Hizmet kurgusu', 'IZMIT', true, false);

  insert into private.sections (id, venue_id, name, max_people)
  select ('b3020000-0000-4000-8000-' || right(venue.id::text,12))::uuid,
         venue.id, 'Deneme bölümü', 25
  from private.venues venue where venue.id in (v_full,v_partial,v_without_food,v_without_extras);

  insert into private.section_open_windows (section_id, starts_at, ends_at)
  select section.id, (v_day + time '14:00') at time zone 'Europe/Istanbul',
         (v_day + time '19:00') at time zone 'Europe/Istanbul'
  from private.sections section where section.venue_id in (v_full,v_partial,v_without_food,v_without_extras);

  insert into private.section_weekly_rates (section_id, weekday, hourly_price_kurus)
  select section.id, weekday, case when section.venue_id = v_full then 100000 else 60000 end
  from private.sections section cross join generate_series(1,7) weekday
  where section.venue_id in (v_full,v_partial,v_without_food,v_without_extras);

  insert into private.venue_extra_services (venue_id, service_type, name, description,
      price_kurus, minimum_lead_minutes, is_offered)
  values
    (v_full, 'DECORATION', 'Süsleme', 'Kurgusal paket', 15000, 0, true),
    (v_full, 'PHOTOGRAPHY', 'Fotoğraf', 'Kurgusal paket', 20000, v_photo_lead, true),
    (v_partial, 'DECORATION', 'Süsleme', 'Kurgusal paket', 15000, 0, true),
    (v_partial, 'PHOTOGRAPHY', 'Kapalı fotoğraf', 'Kurgusal paket', 20000, 0, false),
    (v_without_food, 'DECORATION', 'Süsleme', 'Kurgusal paket', 15000, 0, true),
    (v_without_food, 'PHOTOGRAPHY', 'Fotoğraf', 'Kurgusal paket', 20000, 0, true);

  set local role anon;
  select array_agg(card.venue_id order by card.ordinality) into v_ids
  from public.search_izmit_venues_with_services(
    p_people_count=>20, p_date=>v_day, p_duration_hours=>1,
    p_sort=>'PRICE_ASC', p_wanted=>v_wanted
  ) with ordinality as card
  where card.venue_id in (v_full,v_partial,v_without_food,v_without_extras);

  if v_ids is distinct from array[v_full,v_partial] then
    raise exception 'Full match must lead cheaper alternatives; unwanted matches cannot skip required food';
  end if;

  select card.start_hour, card.preview_total_kurus, card.section_price_kurus, card.missing_services
  into strict v_hour, v_estimate, v_base, v_missing
  from public.search_izmit_venues_with_services(
    p_people_count=>20, p_date=>v_day, p_duration_hours=>1, p_wanted=>v_wanted
  ) as card where card.venue_id=v_full;
  if v_hour<>16 or v_estimate<>135000 or v_base<>100000 or cardinality(v_missing)<>0 then
    raise exception 'The concrete full candidate, lead time, or service price is incorrect';
  end if;

  select card.start_hour, card.preview_total_kurus, card.missing_services
  into strict v_hour, v_estimate, v_missing
  from public.search_izmit_venues_with_services(
    p_people_count=>20, p_date=>v_day, p_duration_hours=>1,
    p_max_budget_kurus=>120000,p_wanted=>v_wanted
  ) as card where card.venue_id=v_full;
  if v_hour<>14 or v_estimate<>115000 or v_missing is distinct from array['PHOTOGRAPHY'] then
    raise exception 'An over-budget full estimate was not replaced with a valid partial slot';
  end if;

  select candidate.start_hour, candidate.preview_total_kurus, candidate.missing_services
  into strict v_hour, v_estimate, v_missing
  from public.get_venue_service_candidates(
    v_full, 20, v_day, 14, 1, null, 115000, v_wanted
  ) as candidate;
  if v_hour<>14 or v_estimate<>115000 or v_missing is distinct from array['PHOTOGRAPHY'] then
    raise exception 'The venue screen does not reproduce the candidate price and missing services';
  end if;
  if exists (
    select 1 from public.get_venue_service_candidates(v_full, 20, v_day, 14, 1, null, 114999, v_wanted)
  ) then
    raise exception 'A budget below the estimate still passed';
  end if;

  if exists (
    select 1 from public.search_izmit_venues_with_services(
      p_people_count=>20,p_date=>v_day,p_start_hour=>14,p_duration_hours=>1,
      p_wanted=>array['DECORATION','PHOTOGRAPHY']
    ) where venue_id=v_without_extras
  ) then
    raise exception 'A venue matching none of the requested services was included';
  end if;

  if not exists (
    select 1 from public.search_izmit_venues_with_services(
      p_people_count=>20,p_date=>v_day,p_start_hour=>14,p_duration_hours=>1
    ) where venue_id=v_without_extras and preview_total_kurus=60000
  ) then
    raise exception 'A search with no requested services incorrectly excluded a valid venue';
  end if;

  begin
    perform public.search_izmit_venues_with_services(
      p_people_count=>20,p_date=>v_day,p_start_hour=>14,p_duration_hours=>1,
      p_wanted=>array['DECORATION','DECORATION']
    );
    raise exception 'Duplicate service input was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'INVALID_SEARCH_SERVICES' then raise; end if;
  end;

  reset role;
  raise notice 'Passed: service groups, required food, open and closed services, lead time, exact budget and detail parity';
end;
$service_cases$;

rollback;
