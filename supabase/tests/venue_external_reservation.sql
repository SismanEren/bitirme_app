-- Run after reservation_test_fixture.sql in a disposable local database.
begin;
do $test$
declare
  v_manager constant uuid := 'b1000000-0000-4000-8000-000000000002';
  v_customer constant uuid := 'b1000000-0000-4000-8000-000000000001';
  v_section constant uuid := 'b3000000-0000-4000-8000-000000000001';
  v_request uuid := gen_random_uuid();
  v_start timestamptz;
  v_result jsonb;
  v_denied text;
  v_id uuid;
begin
  select anchor_at + interval '2 days' into strict v_start from auth.reservation_test_stub;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_customer::text, true);
  begin
    perform public.create_external_reservation(v_request, v_section, v_start, v_start + interval '1 hour');
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'SECTION_NOT_ACCESSIBLE' then
    raise exception 'An unassigned customer could book externally';
  end if;

  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  v_result := public.create_external_reservation(v_request, v_section, v_start, v_start + interval '1 hour');
  v_id := (v_result#>>'{reservation,reservationId}')::uuid;
  if v_result#>>'{operation,outcome}' is distinct from 'SUCCEEDED'
     or v_result#>>'{reservation,source}' is distinct from 'EXTERNAL'
     or (v_result#>>'{reservation,cleanupEndsAt}')::timestamptz is distinct from v_start + interval '2 hours'
     or v_result#>>'{reservation,peopleCount}' is not null
     or public.get_venue_operation_result(v_request) is distinct from v_result
     or public.create_external_reservation(v_request, v_section, v_start, v_start + interval '1 hour') is distinct from v_result then
    raise exception 'External booking, cleanup and replay must converge on one reservation';
  end if;

  if public.create_external_reservation(gen_random_uuid(), v_section, v_start + interval '1 hour', v_start + interval '2 hours')
       #>>'{operation,reasonCode}' is distinct from 'TIME_CONFLICT'
     or public.create_external_reservation(gen_random_uuid(), v_section, v_start + interval '2 hours', v_start + interval '3 hours', 41)
       #>>'{operation,reasonCode}' is distinct from 'CAPACITY_NOT_SATISFIED'
     or public.create_external_reservation(gen_random_uuid(), v_section, v_start + interval '15 minutes', v_start + interval '2 hours')
       #>>'{operation,reasonCode}' is distinct from 'INVALID_INTERVAL'
     or public.create_external_reservation(gen_random_uuid(), v_section, v_start + interval '5 days 23 hours', v_start + interval '6 days')
       #>>'{operation,reasonCode}' is distinct from 'OPEN_COVERAGE_REQUIRED'
     or public.create_external_reservation(gen_random_uuid(), v_section, v_start + interval '2 hours', v_start + interval '3 hours', 10)
       #>>'{reservation,peopleCount}' is distinct from '10' then
    raise exception 'Capacity, booking time, cleanup conflict or missing opening check failed';
  end if;

  reset role;
  if (select count(*) from private.reservations where section_id=v_section) <> 2
     or exists (select 1 from private.reservations where id=v_id and (customer_user_id is not null or total_kurus is not null or created_by_user_id <> v_manager))
     or exists (select 1 from private.notification_jobs where reservation_id=v_id) then
    raise exception 'Unexpected duplicate, customer, price or notification on an external booking';
  end if;
  raise notice 'Passed: external booking access, cleanup, count, conflict, opening coverage, receipt and duplicate guard';
end;
$test$;
rollback;
