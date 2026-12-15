-- Run in the disposable fixture after reservation_concurrency.sh.
begin;

do $$
declare
  account_a constant uuid := 'b1000000-0000-4000-8000-000000000001';
  account_b constant uuid := 'b1000000-0000-4000-8000-000000000002';
  request_id constant uuid := 'b6200000-0000-4000-8000-000000000001';
  anchor timestamptz;
  v_booking_ids uuid[];
  result jsonb;
  view_name text;
begin
  if to_regclass('auth.reservation_test_stub') is null then
    raise exception 'Run only against the disposable local Auth stub';
  end if;
  select anchor_at into strict anchor from auth.reservation_test_stub;
  select array_agg(id order by starts_at) into v_booking_ids
  from private.reservations where source='APP' and customer_user_id=account_a;
  if cardinality(v_booking_ids) is distinct from 4 then
    raise exception 'Expected all four concurrency fixtures';
  end if;

  update private.reservations set status='CANCELLED_BY_CUSTOMER' where id=v_booking_ids[1];
  update private.reservations set starts_at=anchor-interval '3 hours',
    ends_at=anchor-interval '2 hours', cleaning_ends_at=anchor-interval '1 hour'
    where id=v_booking_ids[2];
  update private.reservations set starts_at=anchor-interval '1 hour',
    ends_at=anchor+interval '1 hour', cleaning_ends_at=anchor+interval '2 hours'
    where id=v_booking_ids[3];

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', account_a::text, true);
  result := public.list_my_reservations(request_id, 'ALL', 2, 0);
  if jsonb_array_length(result->'items') <> 2
     or result#>>'{page,hasMore}' <> 'true'
     or result#>>'{items,0,reservationId}' is distinct from v_booking_ids[4]::text
     or result#>>'{items,1,reservationId}' is distinct from v_booking_ids[1]::text
     or result->>'requestId' <> request_id::text
     or exists(select 1 from jsonb_array_elements(result->'items') as item
       where item ?| array['contactSnapshot','phone','customerUserId']) then
    raise exception 'First page returned incorrect fields or order';
  end if;
  result := public.list_my_reservations(request_id, 'ALL', 2, 2);
  if result#>>'{page,hasMore}' <> 'false'
     or result#>>'{items,0,reservationId}' is distinct from v_booking_ids[3]::text
     or result#>>'{items,1,reservationId}' is distinct from v_booking_ids[2]::text then
    raise exception 'Second page returned incorrect rows';
  end if;
  foreach view_name in array array['UPCOMING','ONGOING','PAST','CANCELLED'] loop
    result := public.list_my_reservations(request_id, view_name);
    if jsonb_array_length(result->'items') <> 1
       or result#>>'{items,0,timePhase}' is distinct from view_name then
      raise exception 'Incorrect list phase: %', view_name;
    end if;
  end loop;
  perform set_config('request.jwt.claim.sub', account_b::text, true);
  result := public.list_my_reservations(request_id);
  if jsonb_array_length(result->'items') <> 0 then
    raise exception 'Another customer saw the booking';
  end if;
  begin
    perform public.list_my_reservations(request_id, 'ALL', 51, 0);
    raise exception 'Unexpectedly accepted out-of-range page size';
  exception when invalid_parameter_value then null;
  end;
  raise notice 'Passed: reservation ownership, private fields, four time phases, stable pages and page limit';
end;
$$;

rollback;
