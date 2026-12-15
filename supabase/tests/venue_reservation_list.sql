-- Run after reservation_test_fixture.sql in a disposable local database.
begin;
do $test$
declare
  v_manager constant uuid := 'b1000000-0000-4000-8000-000000000002';
  v_customer constant uuid := 'b1000000-0000-4000-8000-000000000001';
  v_section constant uuid := 'b3000000-0000-4000-8000-000000000001';
  v_other_venue constant uuid := 'b2000000-0000-4000-8000-000000000002';
  v_other_section constant uuid := 'b3000000-0000-4000-8000-000000000002';
  v_a constant uuid := 'ba000000-0000-4000-8000-000000000101';
  v_b constant uuid := 'ba000000-0000-4000-8000-000000000102';
  v_c constant uuid := 'ba000000-0000-4000-8000-000000000103';
  v_request uuid := gen_random_uuid();
  v_start timestamptz;
  v_result jsonb;
  v_denied text;
begin
  select anchor_at + interval '2 days' into strict v_start from auth.reservation_test_stub;
  insert into private.venues(id, name, description, district)
  values (v_other_venue, 'Diğer mekân', 'Kurgusal mekân', 'IZMIT');
  insert into private.sections(id, venue_id, name, min_people, max_people)
  values (v_other_section, v_other_venue, 'Diğer bölüm', 10, 40);

  insert into private.reservations(id,section_id,source,status,starts_at,ends_at,cleaning_ends_at,people_count)
  values
    (v_a,v_section,'EXTERNAL','CONFIRMED',v_start,v_start+interval '1 hour',v_start+interval '2 hours',20),
    (v_b,v_section,'EXTERNAL','CONFIRMED',v_start+interval '2 hours',v_start+interval '3 hours',v_start+interval '4 hours',null),
    (v_c,v_section,'EXTERNAL','CANCELLED_BY_VENUE',v_start+interval '4 hours',v_start+interval '5 hours',v_start+interval '6 hours',null),
    (gen_random_uuid(),v_other_section,'EXTERNAL','CONFIRMED',v_start,v_start+interval '1 hour',v_start+interval '2 hours',null);

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_customer::text, true);
  begin
    perform public.list_venue_reservations(v_request);
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'VENUE_ASSIGNMENT_REQUIRED' then
    raise exception 'Unassigned caller could list business reservations';
  end if;

  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  v_result := public.list_venue_reservations(v_request,'UPCOMING',1,0);
  if v_result#>>'{items,0,reservationId}' is distinct from v_a::text
     or v_result#>>'{items,0,peopleCount}' is distinct from '20'
     or v_result#>>'{items,0,totalKurus}' is not null
     or v_result#>>'{page,hasMore}' is distinct from 'true'
     or v_result->'items'->0 ?| array['customerUserId','contactSnapshot','phone','reason'] then
    raise exception 'First page included the wrong booking or private data';
  end if;

  v_result := public.list_venue_reservations(v_request,'UPCOMING',1,1);
  if v_result#>>'{items,0,reservationId}' is distinct from v_b::text
     or v_result#>>'{page,hasMore}' is distinct from 'false'
     or v_result#>>'{items,0,peopleCount}' is not null then
    raise exception 'Second page included the wrong booking';
  end if;

  v_result := public.list_venue_reservations(v_request,'ALL',20,0,v_section,'EXTERNAL',v_start+interval '1 hour',v_start+interval '2 hours');
  if jsonb_array_length(v_result->'items') <> 1
     or v_result#>>'{items,0,reservationId}' is distinct from v_a::text then
    raise exception 'Date filtering missed cleanup-only overlap or included a boundary';
  end if;

  if public.list_venue_reservations(v_request,'CANCELLED')#>>'{items,0,reservationId}' is distinct from v_c::text
     or jsonb_array_length(public.list_venue_reservations(v_request,p_source=>'APP')->'items') <> 0 then
    raise exception 'Status or source filter failed';
  end if;
  v_denied := null;
  begin
    perform public.list_venue_reservations(v_request,p_section_id=>v_other_section);
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'SECTION_NOT_ACCESSIBLE' then
    raise exception 'Another venue section was accessible';
  end if;
  raise notice 'Passed: business listing scope, private fields, pagination, phases, source and cleanup overlap';
end;
$test$;
rollback;
