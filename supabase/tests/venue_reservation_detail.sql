-- Run after reservation_test_fixture.sql in a disposable local database.
begin;
do $test$
declare
  v_customer constant uuid := 'b1000000-0000-4000-8000-000000000001';
  v_manager constant uuid := 'b1000000-0000-4000-8000-000000000002';
  v_section constant uuid := 'b3000000-0000-4000-8000-000000000001';
  v_start timestamptz;
  v_quote uuid;
  v_app uuid;
  v_external uuid;
  v_result jsonb;
  v_message text;
begin
  select anchor_at + interval '2 days' into strict v_start from auth.reservation_test_stub;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_customer::text, true);
  v_quote := (public.prepare_reservation_quote(
    gen_random_uuid(),v_section,v_start,v_start+interval '1 hour',20,null,'{}'
  )->>'quoteId')::uuid;
  v_app := (public.confirm_reservation(gen_random_uuid(),'CONFIRM_RESERVATION',v_quote,true,false)
    #>>'{reservation,reservationId}')::uuid;

  begin
    perform public.get_reservation_detail(gen_random_uuid(),v_app,'VENUE');
  exception when insufficient_privilege then v_message := sqlerrm;
  end;
  if v_message is distinct from 'RESERVATION_NOT_ACCESSIBLE' then
    raise exception 'Customer accessed the same booking in an unauthorized business context';
  end if;

  reset role;
  update auth.users set phone='12025550129' where id=v_customer;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  v_result := public.get_reservation_detail(gen_random_uuid(),v_app,'VENUE');
  if v_result#>>'{reservation,contactSnapshot,phone}' is distinct from '+12025550123'
     or v_result#>>'{reservation,currentVerifiedPhone}' is distinct from '+12025550129'
     or jsonb_array_length(v_result#>'{reservation,priceItems}') is distinct from 1
     or v_result#>>'{actions,venueCancellationMode}' is distinct from 'NORMAL'
     or v_result->'reservation' ?| array['customerUserId','createdByUserId'] then
    raise exception 'Private active app booking details are incorrect';
  end if;

  v_external := (public.create_external_reservation(
    gen_random_uuid(),v_section,v_start+interval '2 hours',v_start+interval '3 hours',20
  )#>>'{reservation,reservationId}')::uuid;
  v_result := public.get_reservation_detail(gen_random_uuid(),v_external,'VENUE');
  if v_result#>>'{reservation,peopleCount}' is distinct from '20'
     or v_result#>>'{reservation,source}' is distinct from 'EXTERNAL'
     or v_result#>>'{reservation,contactSnapshot}' is not null
     or v_result#>>'{reservation,totalKurus}' is not null then
     raise exception 'External booking details are incorrect';
  end if;

  reset role;
  update private.reservations set status='CANCELLED_BY_CUSTOMER' where id=v_app;
  set local role authenticated;
  v_result := public.get_reservation_detail(gen_random_uuid(),v_app,'VENUE');
  if v_result#>>'{reservation,currentVerifiedPhone}' is not null
     or v_result#>>'{reservation,contactSnapshot,phone}' is distinct from '+12025550123'
     or v_result#>>'{actions,venueCancellationMode}' is not null then
    raise exception 'Cancelled booking revealed current contact or an action';
  end if;

  reset role;
  if private.venue_cancellation_mode('CONFIRMED',v_start,v_start-interval '12 hours') is distinct from 'NORMAL'
     or private.venue_cancellation_mode('CONFIRMED',v_start,v_start-interval '12 hours'+interval '1 microsecond')
          is distinct from 'EXCEPTIONAL_SERVICE_UNAVAILABLE'
     or private.venue_cancellation_mode('CONFIRMED',v_start,v_start) is not null then
    raise exception 'Time boundaries for business cancellations are incorrect';
  end if;
  raise notice 'Passed: detail scope, app and external data, contact privacy and cancellation boundaries';
end;
$test$;
rollback;
