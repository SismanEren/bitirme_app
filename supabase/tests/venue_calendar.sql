-- Run after reservation_test_fixture.sql in the disposable local database.
begin;

do $test$
declare
  v_manager constant uuid := 'b1000000-0000-4000-8000-000000000002';
  v_customer constant uuid := 'b1000000-0000-4000-8000-000000000001';
  v_venue constant uuid := 'b2000000-0000-4000-8000-000000000001';
  v_section constant uuid := 'b3000000-0000-4000-8000-000000000001';
  v_other_venue constant uuid := 'b2000000-0000-4000-8000-000000000002';
  v_other_section constant uuid := 'b3000000-0000-4000-8000-000000000002';
  v_night timestamptz;
  v_result jsonb;
  v_denied text;
begin
  select anchor_at + interval '2 days' into strict v_night from auth.reservation_test_stub;
  insert into private.venues(id, name, description, district)
  values (v_other_venue, 'Diğer mekân', 'Kurgusal mekân', 'IZMIT');
  insert into private.sections(id, venue_id, name, min_people, max_people)
  values (v_other_section, v_other_venue, 'Diğer bölüm', 10, 40);

  insert into private.reservations(section_id, source, status, starts_at, ends_at, cleaning_ends_at)
  values (v_section, 'EXTERNAL', 'CONFIRMED', v_night - interval '2 hours',
          v_night, v_night + interval '1 hour');
  insert into private.calendar_blocks(section_id, reason_type, starts_at, ends_at, removed_at)
  values
    (v_section, 'MANUAL', v_night + interval '2 hours', v_night + interval '3 hours', null),
    (v_section, 'MANUAL', v_night + interval '3 hours', v_night + interval '4 hours', now()),
    (v_other_section, 'MANUAL', v_night, v_night + interval '3 hours', null);

  if has_function_privilege('anon', 'public.get_venue_calendar(uuid,timestamptz,timestamptz,uuid)', 'EXECUTE') then
    raise exception 'Anonymous access is exposed';
  end if;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_customer::text, true);
  if public.get_my_venue_assignment() is not null then
    raise exception 'Customer received a venue assignment';
  end if;
  begin
    perform public.get_venue_calendar(gen_random_uuid(), v_night, v_night + interval '1 day');
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'VENUE_ASSIGNMENT_REQUIRED' then
    raise exception 'Customer calendar access was not rejected';
  end if;

  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  if public.get_my_venue_assignment()->>'venueId' is distinct from v_venue::text then
    raise exception 'Wrong assigned venue';
  end if;
  v_result := public.get_venue_calendar(gen_random_uuid(), v_night, v_night + interval '1 day');
  if v_result#>>'{venue,venueId}' is distinct from v_venue::text
     or jsonb_array_length(v_result->'openWindows') is distinct from 1
     or jsonb_array_length(v_result->'reservations') is distinct from 1
     or (v_result#>>'{reservations,0,endsAt}')::timestamptz is distinct from v_night
     or jsonb_array_length(v_result->'calendarBlocks') is distinct from 1
     or v_result->'reservations'->0 ?| array['phone', 'customerUserId', 'contactSnapshot'] then
    raise exception 'Calendar groups, cleanup overlap, or private fields are incorrect';
  end if;
  v_denied := null;
  begin
    perform public.get_venue_calendar(gen_random_uuid(), v_night, v_night + interval '1 day', v_other_section);
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'SECTION_NOT_ACCESSIBLE' then
    raise exception 'Cross-venue section access was not rejected';
  end if;
  raise notice 'Passed: venue assignment, private calendar, calendar groups and overnight cleanup';
end;
$test$;

rollback;
