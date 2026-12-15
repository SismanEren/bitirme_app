begin;

alter table private.calendar_blocks
  drop constraint calendar_blocks_starts_at_check,
  drop constraint calendar_blocks_ends_at_check;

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
    and receipt.operation_type in ('ADD_SECTION_OPEN_WINDOW', 'CREATE_MANUAL_CALENDAR_BLOCK');
  if not found then
    return private.unknown_reservation_operation(p_client_request_id);
  end if;

  if v_receipt.result_calendar_block_id is not null then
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

    case when v_receipt.operation_type = 'ADD_SECTION_OPEN_WINDOW' then 'openWindow' else 'calendarBlock' end, v_target,
    'nextAction', case
      when v_receipt.outcome = 'REJECTED' then 'REVIEW_INTERVAL'
      when v_receipt.operation_type = 'ADD_SECTION_OPEN_WINDOW' then 'SHOW_OPEN_WINDOW'
      else 'SHOW_CALENDAR_BLOCK'
    end
  );
end;
$function$;

create function private.create_venue_interval(
  p_operation_type text, p_client_request_id uuid, p_section_id uuid,
  p_starts_at timestamptz, p_ends_at timestamptz
)
returns jsonb
language plpgsql volatile
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_actor_id uuid := private.require_reservation_user();
  v_venue_id uuid;
  v_request jsonb;
  v_receipt private.operation_receipts%rowtype;
  v_open_window_id uuid;
  v_block_id uuid;
  v_is_block boolean := p_operation_type = 'CREATE_MANUAL_CALENDAR_BLOCK';
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_operation_type is null
     or p_operation_type not in ('ADD_SECTION_OPEN_WINDOW', 'CREATE_MANUAL_CALENDAR_BLOCK')
     or p_client_request_id is null or p_section_id is null
     or p_starts_at is null or p_ends_at is null
     or not isfinite(p_starts_at) or not isfinite(p_ends_at) then
    raise exception using errcode = '22023', message = case when v_is_block
      then 'INVALID_CALENDAR_BLOCK_REQUEST' else 'INVALID_OPEN_WINDOW_REQUEST' end;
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

  v_request := jsonb_build_object(
    'operationType', p_operation_type, 'sectionId', p_section_id,
    'startsAt', p_starts_at, 'endsAt', p_ends_at
  );
  select receipt.* into v_receipt from private.operation_receipts as receipt
  where receipt.actor_user_id = v_actor_id and receipt.client_request_id = p_client_request_id;
  if found then
    if v_receipt.operation_type <> p_operation_type
       or v_receipt.normalized_request is distinct from v_request then
      raise exception using errcode = 'P0001', message = 'REQUEST_CONTENT_MISMATCH';
    end if;
    return public.get_venue_operation_result(p_client_request_id);
  end if;

  if p_starts_at < p_ends_at then
    if v_is_block then
      insert into private.calendar_blocks (section_id, reason_type, starts_at, ends_at)
      values (p_section_id, 'MANUAL', p_starts_at, p_ends_at)
      returning id into v_block_id;
    else
      insert into private.section_open_windows (section_id, starts_at, ends_at)
      values (p_section_id, p_starts_at, p_ends_at)
      returning id into v_open_window_id;
    end if;
  end if;

  insert into private.operation_receipts (
    actor_user_id, client_request_id, operation_type, section_id, normalized_request,
    outcome, result_code, recorded_at, result_open_window_id, result_calendar_block_id
  ) values (
    v_actor_id, p_client_request_id, p_operation_type, p_section_id, v_request,
    case when coalesce(v_open_window_id, v_block_id) is null then 'REJECTED' else 'SUCCEEDED' end,
    case
      when v_open_window_id is not null then 'OPEN_WINDOW_RECORDED'
      when v_block_id is not null then 'CALENDAR_BLOCK_RECORDED'
      else 'INVALID_INTERVAL'
    end,
    clock_timestamp(), v_open_window_id, v_block_id
  );
  return public.get_venue_operation_result(p_client_request_id);
end;
$function$;

revoke all on function private.create_venue_interval(text, uuid, uuid, timestamptz, timestamptz)
from public, anon, authenticated, service_role;

create or replace function public.add_section_open_window(
  p_client_request_id uuid, p_section_id uuid,
  p_starts_at timestamptz, p_ends_at timestamptz
)
returns jsonb
language sql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
  select private.create_venue_interval(
    'ADD_SECTION_OPEN_WINDOW', p_client_request_id, p_section_id, p_starts_at, p_ends_at
  );
$function$;

create function public.create_manual_calendar_block(
  p_client_request_id uuid, p_section_id uuid,
  p_starts_at timestamptz, p_ends_at timestamptz
)
returns jsonb
language sql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
  select private.create_venue_interval(
    'CREATE_MANUAL_CALENDAR_BLOCK', p_client_request_id, p_section_id, p_starts_at, p_ends_at
  );
$function$;

revoke all on function public.create_manual_calendar_block(uuid, uuid, timestamptz, timestamptz)
from public, anon, authenticated, service_role;
grant execute on function public.create_manual_calendar_block(uuid, uuid, timestamptz, timestamptz)
to authenticated;

notify pgrst, 'reload schema';
commit;
