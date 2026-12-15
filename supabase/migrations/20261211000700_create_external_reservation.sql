begin;

create or replace function public.get_venue_operation_result(p_client_request_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_actor_id uuid := private.require_reservation_user();
  v_receipt private.operation_receipts%rowtype;
  v_target jsonb;
begin
  if p_client_request_id is null then
    raise exception using errcode = '22023', message = 'INVALID_CLIENT_REQUEST_ID';
  end if;

  select receipt.* into v_receipt
  from private.operation_receipts as receipt
  join private.sections as section on section.id = receipt.section_id
  join private.venue_assignments as assignment
    on assignment.venue_id = section.venue_id and assignment.user_id = v_actor_id
  where receipt.actor_user_id = v_actor_id and receipt.client_request_id = p_client_request_id
    and receipt.operation_type in ('ADD_SECTION_OPEN_WINDOW', 'CREATE_MANUAL_CALENDAR_BLOCK', 'CREATE_EXTERNAL_RESERVATION');
  if not found then
    return private.unknown_reservation_operation(p_client_request_id);
  end if;

  if v_receipt.result_reservation_id is not null then
    select jsonb_build_object(
      'reservationId', reservation.id, 'sectionId', reservation.section_id,
      'source', reservation.source, 'status', reservation.status,
      'startsAt', reservation.starts_at, 'endsAt', reservation.ends_at,
      'cleanupEndsAt', reservation.cleaning_ends_at, 'peopleCount', reservation.people_count,
      'customerUserId', reservation.customer_user_id, 'totalKurus', reservation.total_kurus,
      'active', reservation.status = 'CONFIRMED'
    ) into strict v_target
    from private.reservations as reservation
    where reservation.id = v_receipt.result_reservation_id;
  elsif v_receipt.result_calendar_block_id is not null then
    select jsonb_build_object(
      'blockId', block.id, 'sectionId', block.section_id, 'reasonType', block.reason_type,
      'startsAt', block.starts_at, 'endsAt', block.ends_at,
      'active', block.removed_at is null
    ) into strict v_target
    from private.calendar_blocks as block
    where block.id = v_receipt.result_calendar_block_id;
  elsif v_receipt.result_open_window_id is not null then
    select jsonb_build_object(
      'openWindowId', opening.id, 'sectionId', opening.section_id,
      'startsAt', opening.starts_at, 'endsAt', opening.ends_at,
      'active', opening.removed_at is null
    ) into strict v_target
    from private.section_open_windows as opening
    where opening.id = v_receipt.result_open_window_id;
  end if;

  return jsonb_build_object(
    'ok', true, 'clientRequestId', p_client_request_id, 'resultState', 'KNOWN',
    'operation', jsonb_build_object(
      'type', v_receipt.operation_type, 'outcome', v_receipt.outcome,
      'recordedAt', v_receipt.recorded_at,
      'reasonCode', case when v_receipt.outcome = 'REJECTED' then v_receipt.result_code end
    ),
    case v_receipt.operation_type
      when 'ADD_SECTION_OPEN_WINDOW' then 'openWindow'
      when 'CREATE_MANUAL_CALENDAR_BLOCK' then 'calendarBlock'
      else 'reservation'
    end, v_target,
    'nextAction', case
      when v_receipt.outcome = 'REJECTED' then 'REVIEW_INTERVAL'
      when v_receipt.operation_type = 'ADD_SECTION_OPEN_WINDOW' then 'SHOW_OPEN_WINDOW'
      when v_receipt.operation_type = 'CREATE_MANUAL_CALENDAR_BLOCK' then 'SHOW_CALENDAR_BLOCK'
      else 'SHOW_RESERVATION'
    end
  );
end;
$function$;

create function public.create_external_reservation(
  p_client_request_id uuid, p_section_id uuid, p_starts_at timestamptz,
  p_ends_at timestamptz, p_people_count integer default null
)
returns jsonb
language plpgsql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_actor_id uuid := private.require_reservation_user();
  v_venue_id uuid;
  v_min_people integer;
  v_max_people integer;
  v_request jsonb;
  v_receipt private.operation_receipts%rowtype;
  v_reservation_id uuid;
  v_now timestamptz;
  v_required tstzrange;
  v_reason text;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_client_request_id is null or p_section_id is null
     or p_starts_at is null or p_ends_at is null
     or not isfinite(p_starts_at) or not isfinite(p_ends_at) then
    raise exception using errcode = '22023', message = 'INVALID_EXTERNAL_RESERVATION_REQUEST';
  end if;

  if not exists (
    select 1 from private.sections as section
    join private.venue_assignments as assignment on assignment.venue_id = section.venue_id
    where section.id = p_section_id and assignment.user_id = v_actor_id
  ) then
    raise exception using errcode = '42501', message = 'SECTION_NOT_ACCESSIBLE';
  end if;

  if not pg_try_advisory_xact_lock(private.reservation_request_lock_key(v_actor_id, p_client_request_id)) then
    return private.unknown_reservation_operation(p_client_request_id);
  end if;

  v_venue_id := private.lock_venue_for_reservation(p_section_id);
  perform 1 from private.venue_assignments as assignment
  where assignment.user_id = v_actor_id and assignment.venue_id = v_venue_id
  for share;
  if not found then
    raise exception using errcode = '42501', message = 'SECTION_NOT_ACCESSIBLE';
  end if;

  select section.min_people, section.max_people into strict v_min_people, v_max_people
  from private.sections as section
  where section.id = p_section_id and section.venue_id = v_venue_id;

  v_request := jsonb_build_object(
    'operationType', 'CREATE_EXTERNAL_RESERVATION', 'sectionId', p_section_id,
    'startsAt', p_starts_at, 'endsAt', p_ends_at, 'peopleCount', p_people_count
  );
  select receipt.* into v_receipt from private.operation_receipts as receipt
  where receipt.actor_user_id = v_actor_id and receipt.client_request_id = p_client_request_id;
  if found then
    if v_receipt.operation_type <> 'CREATE_EXTERNAL_RESERVATION'
       or v_receipt.normalized_request is distinct from v_request then
      raise exception using errcode = 'P0001', message = 'REQUEST_CONTENT_MISMATCH';
    end if;
    return public.get_venue_operation_result(p_client_request_id);
  end if;

  v_now := clock_timestamp();
  if p_starts_at <= v_now or p_ends_at - p_starts_at < interval '1 hour'
     or date_trunc('hour', p_starts_at at time zone 'Europe/Istanbul') <> p_starts_at at time zone 'Europe/Istanbul'
     or date_trunc('hour', p_ends_at at time zone 'Europe/Istanbul') <> p_ends_at at time zone 'Europe/Istanbul' then
    v_reason := 'INVALID_INTERVAL';
  elsif p_people_count is not null
     and p_people_count not between coalesce(v_min_people, 1) and v_max_people then
    v_reason := 'CAPACITY_NOT_SATISFIED';
  else
    v_required := tstzrange(p_starts_at, p_ends_at + interval '1 hour', '[)');
    if not coalesce((
      select range_agg(tstzrange(opening.starts_at, opening.ends_at, '[)')) @> v_required
      from private.section_open_windows as opening
      where opening.section_id = p_section_id and opening.removed_at is null
        and tstzrange(opening.starts_at, opening.ends_at, '[)') && v_required
    ), false) then
      v_reason := 'OPEN_COVERAGE_REQUIRED';
    elsif not private.section_calendar_is_clear(p_section_id, v_required) then
      v_reason := 'TIME_CONFLICT';
    else
      insert into private.reservations (
        section_id, source, status, starts_at, ends_at, cleaning_ends_at,
        created_by_user_id, people_count, confirmed_at
      ) values (
        p_section_id, 'EXTERNAL', 'CONFIRMED', p_starts_at, p_ends_at, upper(v_required),
        v_actor_id, p_people_count, v_now
      ) returning id into v_reservation_id;
    end if;
  end if;

  insert into private.operation_receipts (
    actor_user_id, client_request_id, operation_type, section_id, normalized_request,
    outcome, result_code, recorded_at, result_reservation_id
  ) values (
    v_actor_id, p_client_request_id, 'CREATE_EXTERNAL_RESERVATION', p_section_id, v_request,
    case when v_reason is null then 'SUCCEEDED' else 'REJECTED' end,
    coalesce(v_reason, 'EXTERNAL_RESERVATION_RECORDED'), v_now, v_reservation_id
  );
  return public.get_venue_operation_result(p_client_request_id);
end;
$function$;

revoke all on function public.create_external_reservation(uuid, uuid, timestamptz, timestamptz, integer)
from public, anon, authenticated, service_role;
grant execute on function public.create_external_reservation(uuid, uuid, timestamptz, timestamptz, integer)
to authenticated;

notify pgrst, 'reload schema';
commit;
