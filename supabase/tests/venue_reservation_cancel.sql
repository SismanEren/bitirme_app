-- Run after reservation_test_fixture.sql in a disposable local database.
begin;
do $test$
declare
  v_manager constant uuid := 'b1000000-0000-4000-8000-000000000002';
  v_customer constant uuid := 'b1000000-0000-4000-8000-000000000001';
  v_section constant uuid := 'b3000000-0000-4000-8000-000000000001';
  v_create uuid := gen_random_uuid();
  v_start timestamptz;
  v_near_start timestamptz;
  v_id uuid;
  v_app uuid;
  v_quote uuid;
  v_block uuid;
  v_result jsonb;
  v_first jsonb;
  v_denied text;
begin
  select anchor_at+interval '2 days', anchor_at+interval '3 hours'
  into strict v_start,v_near_start from auth.reservation_test_stub;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',v_manager::text,true);
  v_id := (public.create_external_reservation(v_create,v_section,v_start,v_start+interval '1 hour',20)
    #>>'{reservation,reservationId}')::uuid;

  perform set_config('request.jwt.claim.sub',v_customer::text,true);
  begin
    perform public.cancel_venue_reservation(gen_random_uuid(),v_id,'NORMAL','Bakım',true);
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'RESERVATION_NOT_ACCESSIBLE' then
    raise exception 'Unassigned customer could cancel an external reservation';
  end if;

  perform set_config('request.jwt.claim.sub',v_manager::text,true);
  v_denied := null;
  begin
    perform public.cancel_venue_reservation(gen_random_uuid(),v_id,'NORMAL',E' \t\n ',true);
  exception when invalid_parameter_value then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'REASON_REQUIRED' then
    raise exception 'A whitespace-only reason was accepted';
  end if;

  v_first := public.cancel_venue_reservation(gen_random_uuid(),v_id,'NORMAL','  Bakım  ',true);
  v_result := public.get_reservation_detail(gen_random_uuid(),v_id,'VENUE');
  if v_first->>'effect' is distinct from 'CANCELLED'
     or v_result#>>'{reservation,cancellation,reason}' is distinct from 'Bakım'
     or v_result#>>'{reservation,cancellation,kind}' is distinct from 'NORMAL'
     or public.get_venue_operation_result(v_create)#>>'{reservation,status}' is distinct from 'CANCELLED_BY_VENUE' then
    raise exception 'Cancellation and detail or creation receipt failed to converge';
  end if;
  reset role;

  select id into strict v_block from private.calendar_blocks where source_reservation_id=v_id;
  if private.section_calendar_is_clear(v_section,tstzrange(v_start+interval '1 hour',v_start+interval '2 hours','[)'))
     or exists(select 1 from private.notification_jobs where reservation_id=v_id) then
    raise exception 'External cancellation must retain cleanup and have no customer notification';
  end if;

  set local role authenticated;
  perform public.reopen_calendar_block(gen_random_uuid(),v_block);
  v_result := public.cancel_venue_reservation(gen_random_uuid(),v_id,'NORMAL','Başka gerekçe',true);
  if v_result->>'effect' is distinct from 'ALREADY_CANCELLED'
     or v_result->'reservation' is distinct from v_first->'reservation' then
    raise exception 'Cancellation replay changed the first decision';
  end if;

  perform set_config('request.jwt.claim.sub',v_customer::text,true);
  v_quote := (public.prepare_reservation_quote(gen_random_uuid(),v_section,v_near_start,
    v_near_start+interval '1 hour',20,null,'{}')->>'quoteId')::uuid;
  v_app := (public.confirm_reservation(gen_random_uuid(),'CONFIRM_RESERVATION',v_quote,true,true)
    #>>'{reservation,reservationId}')::uuid;
  perform set_config('request.jwt.claim.sub',v_manager::text,true);
  v_denied := null;
  begin
    perform public.cancel_venue_reservation(gen_random_uuid(),v_app,'NORMAL','Bakım',true);
  exception when raise_exception then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'NORMAL_VENUE_CANCELLATION_WINDOW_CLOSED' then
    raise exception 'Late normal cancellation was accepted';
  end if;

  v_result := public.cancel_venue_reservation(gen_random_uuid(),v_app,'EXCEPTIONAL_SERVICE_UNAVAILABLE','Elektrik arızası',true);
  if v_result#>>'{reservation,cancellation,kind}' is distinct from 'EXCEPTIONAL_SERVICE_UNAVAILABLE' then
    raise exception 'Exceptional cancellation did not retain its kind';
  end if;
  perform set_config('request.jwt.claim.sub',v_customer::text,true);
  v_result := public.cancel_my_reservation(gen_random_uuid(),v_app,true);
  if v_result#>>'{reservation,cancellation,actorRole}' is distinct from 'VENUE' then
    raise exception 'A customer replay relabelled a venue cancellation';
  end if;
  reset role;
  if (select count(*) from private.calendar_blocks where source_reservation_id=v_id) <> 1
     or not private.section_calendar_is_clear(v_section,tstzrange(v_start,v_start+interval '2 hours','[)'))
     or (select count(*) from private.notification_jobs where reservation_id=v_app and event_type='RESERVATION_CANCELLED_BY_VENUE_EXCEPTIONAL' and recipient_user_id=v_customer) <> 1 then
    raise exception 'Reopening replay or the exceptional customer notification job is incorrect';
  end if;
  raise notice 'Passed: business cancellation, required reason, cleanup hold, replay, late rules and notification scope';
end;
$test$;
rollback;
