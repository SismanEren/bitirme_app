-- Run after reservation_test_fixture.sql in a disposable local database.
begin;
do $test$
declare
  v_manager constant uuid := 'b1000000-0000-4000-8000-000000000002';
  v_customer constant uuid := 'b1000000-0000-4000-8000-000000000001';
  v_section constant uuid := 'b3000000-0000-4000-8000-000000000001';
  v_request uuid := gen_random_uuid();
  v_start timestamptz;
  v_end timestamptz;
  v_result jsonb;
  v_removed jsonb;
  v_opening_id uuid;
  v_replacement_id uuid;
  v_denied text;
begin
  select anchor_at + interval '50 hours 15 minutes' into strict v_start from auth.reservation_test_stub;
  v_end := v_start + interval '45 minutes';
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  if public.get_venue_operation_result(v_request)->>'resultState' is distinct from 'NOT_YET_KNOWN' then
    raise exception 'An untouched request must have an unknown result';
  end if;
  v_result := public.add_section_open_window(v_request, v_section, v_start, v_end);
  v_opening_id := (v_result#>>'{openWindow,openWindowId}')::uuid;
  if v_result#>>'{operation,outcome}' is distinct from 'SUCCEEDED'
     or (v_result#>>'{openWindow,startsAt}')::timestamptz is distinct from v_start
     or public.add_section_open_window(v_request, v_section, v_start, v_end) is distinct from v_result
     or public.get_venue_operation_result(v_request) is distinct from v_result then
    raise exception 'Minute-level opening and operation recovery must converge';
  end if;
  begin
    perform public.add_section_open_window(v_request, v_section, v_start, v_end + interval '1 minute');
  exception when raise_exception then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'REQUEST_CONTENT_MISMATCH' then
    raise exception 'Changed payload reused an existing receipt';
  end if;
  if public.add_section_open_window(gen_random_uuid(), v_section, v_end, v_start)
       #>>'{operation,reasonCode}' is distinct from 'INVALID_INTERVAL' then
    raise exception 'Reversed interval was not rejected';
  end if;
  perform set_config('request.jwt.claim.sub', v_customer::text, true);
  if public.get_venue_operation_result(v_request)->>'resultState' is distinct from 'NOT_YET_KNOWN' then
    raise exception 'A different account found the result';
  end if;
  v_denied := null;
  begin
    perform public.add_section_open_window(gen_random_uuid(), v_section, v_start, v_end);
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'SECTION_NOT_ACCESSIBLE' then
    raise exception 'An unassigned account could add an opening';
  end if;
  v_denied := null;
  begin
    perform public.remove_section_open_window(gen_random_uuid(), v_opening_id);
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'OPEN_WINDOW_NOT_ACCESSIBLE' then
    raise exception 'An unassigned account could remove an opening';
  end if;
  reset role;
  if (select count(*) from private.section_open_windows s where s.starts_at=v_start and s.ends_at=v_end) <> 1 then
    raise exception 'Duplicate or missing opening';
  end if;
  insert into private.reservations (section_id, source, status, starts_at, ends_at, cleaning_ends_at)
  values (v_section,'EXTERNAL','CONFIRMED',v_end - interval '1 hour',v_end,v_end + interval '1 hour');
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  v_removed := public.remove_section_open_window(gen_random_uuid(), v_opening_id);
  if v_removed->>'effect' is distinct from 'REMOVED'
     or v_removed#>>'{openWindow,removedAt}' is null then
    raise exception 'The selected opening was not removed';
  end if;
  v_replacement_id := (public.add_section_open_window(gen_random_uuid(), v_section, v_start, v_end)
    #>>'{openWindow,openWindowId}')::uuid;
  v_result := public.remove_section_open_window(gen_random_uuid(), v_opening_id);
  if v_result->>'effect' is distinct from 'ALREADY_REMOVED'
     or v_result->'openWindow' is distinct from v_removed->'openWindow' then
    raise exception 'Repeated removal changed the original result';
  end if;
  if public.add_section_open_window(v_request, v_section, v_start, v_end)
       #>>'{openWindow,active}' is distinct from 'false' then
    raise exception 'Replaying the creation reactivated a removed opening';
  end if;
  reset role;
  if (select count(*) from private.section_open_windows where section_id=v_section and removed_at is null) <> 2
     or not exists (select 1 from private.section_open_windows where id=v_replacement_id and removed_at is null)
     or not exists (select 1 from private.reservations where section_id=v_section and status='CONFIRMED') then
    raise exception 'Removal changed another opening or a confirmed reservation';
  end if;
  delete from private.venue_assignments where user_id=v_manager;
  set local role authenticated;
  if public.get_venue_operation_result(v_request)->>'resultState'
       is distinct from 'NOT_YET_KNOWN' then
    raise exception 'A former manager can still read an opening receipt';
  end if;
  v_denied := null;
  begin
    perform public.remove_section_open_window(gen_random_uuid(), v_replacement_id);
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'OPEN_WINDOW_NOT_ACCESSIBLE' then
    raise exception 'A former manager could remove an opening';
  end if;
  raise notice 'Passed: minute input, scoped removal, repeated requests, confirmed reservations and revoked assignments';
end;
$test$;
rollback;
