-- Local only. All changes in these checks roll back.
begin;

create function pg_temp.check_booking(p_ok boolean, p_name text)
returns void language plpgsql
as $$
begin
  if p_ok is distinct from true then raise exception 'Failed: %', p_name; end if;
  raise notice 'Passed: %', p_name;
end;
$$;

do $$
declare
  a constant uuid := 'b1000000-0000-4000-8000-000000000001';
  b constant uuid := 'b1000000-0000-4000-8000-000000000002';
  unverified constant uuid := 'b1000000-0000-4000-8000-000000000003';
  no_profile constant uuid := 'b1000000-0000-4000-8000-000000000004';
  section_id constant uuid := 'b3000000-0000-4000-8000-000000000001';
  meal_id constant uuid := 'b4000000-0000-4000-8000-000000000001';
  extra_id constant uuid := 'b5000000-0000-4000-8000-000000000001';
  request_id constant uuid := 'b6000000-0000-4000-8000-000000000001';
  actor uuid;
  anchor timestamptz;
  far_start timestamptz;
  far_end timestamptz;
  near_start timestamptz;
  quote jsonb;
  quote_id uuid;
  competing_quote_id uuid;
  result jsonb;
  replay jsonb;
  booked_id uuid;
  v_first_cancelled_at timestamptz;
  denied text;
begin
  if to_regclass('auth.reservation_test_stub') is null then
    raise exception 'Run only against the disposable local Auth stub';
  end if;
  select anchor_at into strict anchor from auth.reservation_test_stub;
  far_start := anchor + interval '2 days';
  far_end := far_start + interval '2 hours';
  near_start := anchor + interval '3 hours';

  perform pg_temp.check_booking(
    not has_function_privilege('anon','public.prepare_reservation_quote(uuid,uuid,timestamptz,timestamptz,integer,uuid,uuid[])','EXECUTE')
    and not has_function_privilege('anon','public.confirm_reservation(uuid,text,uuid,boolean,boolean)','EXECUTE')
    and not has_function_privilege('service_role','public.get_reservation_operation_result(uuid)','EXECUTE')
    and not has_function_privilege('anon','public.cancel_my_reservation(uuid,uuid,boolean)','EXECUTE')
    and not has_table_privilege('authenticated','private.reservation_quotes','SELECT')
    and not has_table_privilege('authenticated','private.reservations','INSERT')
    and not has_any_column_privilege('authenticated','auth.users','UPDATE'),
    'restricted RPC and table grants'
  );

  set local role authenticated;
  foreach actor in array array[unverified, no_profile] loop
    perform set_config('request.jwt.claim.sub', actor::text, true);
    denied := null;
    begin
      perform public.prepare_reservation_quote(gen_random_uuid(), section_id, far_start, far_end, 20, meal_id, array[extra_id]);
    exception when raise_exception then denied := sqlerrm;
    end;
    perform pg_temp.check_booking(denied = case when actor = unverified then
      'verified_phone_required' else 'profile_incomplete' end, 'quote requires a complete account');
  end loop;

  perform set_config('request.jwt.claim.sub', a::text, true);
  quote := public.prepare_reservation_quote(gen_random_uuid(), section_id, far_start, far_end, 20, meal_id, array[extra_id]);
  quote_id := (quote->>'quoteId')::uuid;
  perform pg_temp.check_booking(
    (quote->>'validUntil')::timestamptz - (quote->>'createdAt')::timestamptz = interval '10 minutes'
    and quote#>>'{contactSnapshot,phone}' = '+12025550123'
    and quote#>>'{priceBreakdown,totalKurus}' = '312000'
    and jsonb_array_length(quote#>'{priceBreakdown,items}') = 4,
    'quote has active contact, itemized price and ten-minute validity'
  );
  reset role;
  perform pg_temp.check_booking(not exists(
    select 1 from private.reservations where source_quote_id = quote_id), 'quote does not occupy the slot');

  update private.meal_packages set description = 'Güncellenen yemek açıklaması' where id = meal_id;
  set local role authenticated;
  result := public.confirm_reservation(gen_random_uuid(),'CONFIRM_RESERVATION',quote_id,true,false);
  perform pg_temp.check_booking(result#>>'{operation,reasonCode}' = 'PRICE_OR_CONTENT_CHANGED',
    'changed menu description requires a new quote even at the same price');

  quote_id := (public.prepare_reservation_quote(gen_random_uuid(),section_id,far_start,far_end,20,meal_id,array[extra_id])->>'quoteId')::uuid;
  perform public.update_my_profile('Güncel','Katılımcı');
  result := public.confirm_reservation(gen_random_uuid(),'CONFIRM_RESERVATION',quote_id,true,false);
  perform pg_temp.check_booking(result#>>'{operation,reasonCode}' = 'CONTACT_CHANGED',
    'a changed name requires a new quote');

  quote_id := (public.prepare_reservation_quote(gen_random_uuid(),section_id,far_start,far_end,20,meal_id,array[extra_id])->>'quoteId')::uuid;
  perform set_config('request.jwt.claim.sub', b::text, true);
  competing_quote_id := (public.prepare_reservation_quote(gen_random_uuid(),section_id,far_start,far_end,20,null,'{}')->>'quoteId')::uuid;
  denied := null;
  begin
    perform public.confirm_reservation(request_id,'CONFIRM_RESERVATION',quote_id,true,false);
  exception when insufficient_privilege then denied := sqlerrm;
  end;
  perform pg_temp.check_booking(denied = 'quote_not_accessible', 'another account cannot use a private quote');

  perform set_config('request.jwt.claim.sub', a::text, true);
  result := public.confirm_reservation(request_id,'CONFIRM_RESERVATION',quote_id,true,false);
  booked_id := (result#>>'{reservation,reservationId}')::uuid;
  perform pg_temp.check_booking(
    result#>>'{operation,outcome}' = 'SUCCEEDED' and result#>>'{reservation,totalKurus}' = '312000'
    and public.get_reservation_operation_result(request_id) = result,
    'confirmation and result lookup agree');
  perform pg_temp.check_booking(
    public.confirm_reservation(request_id,'CONFIRM_RESERVATION',quote_id,true,false) = result,
    'same request gets the original receipt');

  denied := null;
  begin
    perform public.confirm_reservation(request_id,'CONFIRM_RESERVATION',quote_id,true,true);
  exception when raise_exception then denied := sqlerrm;
  end;
  perform pg_temp.check_booking(denied = 'request_content_mismatch', 'same key with different request is rejected');

  perform set_config('request.jwt.claim.sub', b::text, true);
  perform pg_temp.check_booking(public.get_reservation_operation_result(request_id)->>'resultState' = 'NOT_YET_KNOWN',
    'another account cannot read the receipt');
  result := public.confirm_reservation(gen_random_uuid(),'CONFIRM_RESERVATION',competing_quote_id,true,false);
  perform pg_temp.check_booking(result#>>'{operation,reasonCode}' = 'SELECTION_UNAVAILABLE', 'a taken slot cannot be booked again');
  denied := null;
  begin
    perform public.cancel_my_reservation(gen_random_uuid(), booked_id, true);
  exception when raise_exception then denied := sqlerrm;
  end;
  perform pg_temp.check_booking(denied = 'RESERVATION_NOT_ACCESSIBLE',
    'another account cannot cancel the booking');

  reset role;
  perform pg_temp.check_booking(
    (select count(*) = 4 and sum(total_kurus) = 312000 from private.reservation_price_items where reservation_id = booked_id)
    and (select count(*) = 2 and count(distinct event_id) = 1 from private.notification_jobs where reservation_id = booked_id),
    'four price lines and one event with two assigned recipients');
  update auth.users set phone_confirmed_at = null where id = a;
  insert into private.calendar_blocks (section_id, reason_type, starts_at, ends_at)
  values (section_id, 'MANUAL', far_start, far_start + interval '1 hour');

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', a::text, true);
  denied := null;
  begin
    perform public.cancel_my_reservation(gen_random_uuid(), booked_id, false);
  exception when invalid_parameter_value then denied := sqlerrm;
  end;
  perform pg_temp.check_booking(denied = 'INVALID_CANCEL_REQUEST', 'explicit cancellation confirmation is required');
  result := public.cancel_my_reservation(gen_random_uuid(), booked_id, true);
  v_first_cancelled_at := (result#>>'{reservation,cancellation,cancelledAt}')::timestamptz;
  replay := public.cancel_my_reservation(gen_random_uuid(), booked_id, true);
  perform pg_temp.check_booking(
    result->>'effect' = 'CANCELLED' and result#>>'{reservation,status}' = 'CANCELLED_BY_CUSTOMER'
    and replay->>'effect' = 'ALREADY_CANCELLED' and replay->'reservation' = result->'reservation'
    and public.list_my_reservations(gen_random_uuid(), 'CANCELLED')#>>'{items,0,reservationId}' = booked_id::text,
    'owner cancellation and repeat converge on the same visible record');

  reset role;
  perform pg_temp.check_booking(
    (select r.cancelled_by_user_id = a and r.cancelled_at = v_first_cancelled_at
      from private.reservations r where r.id = booked_id)
    and (select count(*) = 2 and count(distinct event_id) = 1
      from private.notification_jobs where reservation_id = booked_id
        and event_type = 'RESERVATION_CANCELLED_BY_CUSTOMER'),
    'cancellation records the first actor and one event for both managers');
  perform pg_temp.check_booking(
    not private.section_calendar_is_clear(section_id, tstzrange(far_start, far_start + interval '1 hour', '[)'))
    and private.section_calendar_is_clear(section_id, tstzrange(far_start + interval '1 hour', far_end + interval '1 hour', '[)')),
    'cancellation releases the booking and cleanup without removing an independent block');

  set local role authenticated;
  replay := public.confirm_reservation(gen_random_uuid(),'CONFIRM_RESERVATION',quote_id,true,false);
  perform pg_temp.check_booking(
    replay#>>'{operation,outcome}' = 'SUCCEEDED'
    and replay#>>'{reservation,reservationId}' = booked_id::text
    and replay#>>'{reservation,status}' = 'CANCELLED_BY_CUSTOMER',
    'a used quote returns the current cancelled booking even if its former phone is unverified');

  perform set_config('request.jwt.claim.sub', b::text, true);
  quote := public.prepare_reservation_quote(gen_random_uuid(),section_id,near_start,near_start + interval '1 hour',20,null,'{}');
  quote_id := (quote->>'quoteId')::uuid;
  result := public.confirm_reservation(gen_random_uuid(),'CONFIRM_RESERVATION',quote_id,true,false);
  perform pg_temp.check_booking(
    quote#>>'{customerCancellation,requiresNoCancellationAcknowledgement}' = 'true'
    and result#>>'{operation,reasonCode}' = 'ACKNOWLEDGEMENT_REQUIRED',
    'inside twelve hours, a booking requires acknowledgement');
  result := public.confirm_reservation(gen_random_uuid(),'CONFIRM_RESERVATION',quote_id,true,true);
  perform pg_temp.check_booking(result#>>'{operation,outcome}' = 'SUCCEEDED', 'explicit acknowledgement permits confirmation');
  result := public.cancel_my_reservation(
    gen_random_uuid(), (result#>>'{reservation,reservationId}')::uuid, true);
  perform pg_temp.check_booking(result->>'code' = 'CUSTOMER_CANCELLATION_WINDOW_CLOSED',
    'owner cannot cancel inside twelve hours');

  quote_id := (public.prepare_reservation_quote(gen_random_uuid(),section_id,far_start + interval '4 hours',
    far_start + interval '5 hours',20,null,'{}')->>'quoteId')::uuid;
  reset role;
  update private.reservation_quotes set created_at = created_at - interval '11 minutes',
    valid_until = valid_until - interval '11 minutes' where id = quote_id;
  set local role authenticated;
  result := public.confirm_reservation(gen_random_uuid(),'CONFIRM_RESERVATION',quote_id,true,false);
  perform pg_temp.check_booking(result#>>'{operation,reasonCode}' = 'QUOTE_EXPIRED', 'an expired quote is rejected');

  reset role;
  perform pg_temp.check_booking(
    (select count(*) = 2 from private.reservations where source='APP')
    and (select count(*) = 6 from private.notification_jobs),
    'retries and denied requests do not create extra bookings or jobs');
end;
$$;

rollback;
