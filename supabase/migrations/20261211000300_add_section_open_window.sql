begin;

-- An opening can start or end between full hours. Booking rules still apply
-- to the event itself and the existing availability queries add cleanup.
alter table private.section_open_windows
  drop constraint section_open_windows_starts_at_check,
  drop constraint section_open_windows_ends_at_check;

create function public.get_venue_operation_result(p_client_request_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_actor_id uuid := private.require_reservation_user();
  v_receipt private.operation_receipts%rowtype;
  v_open_window jsonb;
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
    and receipt.operation_type = 'ADD_SECTION_OPEN_WINDOW';
  if not found then
    return private.unknown_reservation_operation(p_client_request_id);
  end if;

  if v_receipt.outcome = 'SUCCEEDED' then
    select jsonb_build_object(
      'openWindowId', opening.id, 'sectionId', opening.section_id,
      'startsAt', opening.starts_at, 'endsAt', opening.ends_at,
      'active', opening.removed_at is null
    ) into strict v_open_window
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
    'openWindow', v_open_window,
    'nextAction', case when v_receipt.outcome = 'SUCCEEDED' then 'SHOW_OPEN_WINDOW' else 'REVIEW_INTERVAL' end
  );
end;
$function$;

create function public.add_section_open_window(
  p_client_request_id uuid, p_section_id uuid,
  p_starts_at timestamptz, p_ends_at timestamptz
)
returns jsonb
language plpgsql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_actor_id uuid := private.require_reservation_user();
  v_venue_id uuid;
  v_request jsonb;
  v_receipt private.operation_receipts%rowtype;
  v_open_window_id uuid;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_client_request_id is null or p_section_id is null
     or p_starts_at is null or p_ends_at is null
     or not isfinite(p_starts_at) or not isfinite(p_ends_at) then
    raise exception using errcode = '22023', message = 'INVALID_OPEN_WINDOW_REQUEST';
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
    'operationType', 'ADD_SECTION_OPEN_WINDOW', 'sectionId', p_section_id,
    'startsAt', p_starts_at, 'endsAt', p_ends_at
  );
  select receipt.* into v_receipt from private.operation_receipts as receipt
  where receipt.actor_user_id = v_actor_id and receipt.client_request_id = p_client_request_id;
  if found then
    if v_receipt.operation_type <> 'ADD_SECTION_OPEN_WINDOW'
       or v_receipt.normalized_request is distinct from v_request then
      raise exception using errcode = 'P0001', message = 'REQUEST_CONTENT_MISMATCH';
    end if;
    return public.get_venue_operation_result(p_client_request_id);
  end if;

  if p_starts_at < p_ends_at then
    insert into private.section_open_windows (section_id, starts_at, ends_at)
    values (p_section_id, p_starts_at, p_ends_at)
    returning id into v_open_window_id;
  end if;

  insert into private.operation_receipts (
    actor_user_id, client_request_id, operation_type, section_id, normalized_request,
    outcome, result_code, recorded_at, result_open_window_id
  ) values (
    v_actor_id, p_client_request_id, 'ADD_SECTION_OPEN_WINDOW', p_section_id, v_request,
    case when v_open_window_id is null then 'REJECTED' else 'SUCCEEDED' end,
    case when v_open_window_id is null then 'INVALID_INTERVAL' else 'OPEN_WINDOW_RECORDED' end,
    clock_timestamp(), v_open_window_id
  );
  return public.get_venue_operation_result(p_client_request_id);
end;
$function$;

revoke all on function public.get_venue_operation_result(uuid),
  public.add_section_open_window(uuid, uuid, timestamptz, timestamptz)
from public, anon, authenticated, service_role;
grant execute on function public.get_venue_operation_result(uuid),
  public.add_section_open_window(uuid, uuid, timestamptz, timestamptz)
to authenticated;
notify pgrst, 'reload schema';

commit;
