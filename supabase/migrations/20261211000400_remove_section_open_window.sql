begin;

create function public.remove_section_open_window(p_request_id uuid, p_open_window_id uuid)
returns jsonb
language plpgsql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_actor_id uuid := private.require_reservation_user();
  v_section_id uuid;
  v_venue_id uuid;
  v_opening private.section_open_windows%rowtype;
  v_effect text := 'ALREADY_REMOVED';
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_request_id is null or p_open_window_id is null then
    raise exception using errcode = '22023', message = 'INVALID_OPEN_WINDOW_REQUEST';
  end if;

  select opening.section_id into v_section_id
  from private.section_open_windows as opening
  join private.sections as section on section.id = opening.section_id
  join private.venue_assignments as assignment on assignment.venue_id = section.venue_id
  where opening.id = p_open_window_id and assignment.user_id = v_actor_id;
  if not found then
    raise exception using errcode = '42501', message = 'OPEN_WINDOW_NOT_ACCESSIBLE';
  end if;

  v_venue_id := private.lock_venue_for_reservation(v_section_id);

  perform 1 from private.venue_assignments as assignment
  where assignment.user_id = v_actor_id and assignment.venue_id = v_venue_id
  for share;
  if not found then
    raise exception using errcode = '42501', message = 'OPEN_WINDOW_NOT_ACCESSIBLE';
  end if;

  select opening.* into v_opening from private.section_open_windows as opening
  where opening.id = p_open_window_id and opening.section_id = v_section_id
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'OPEN_WINDOW_NOT_ACCESSIBLE';
  end if;

  if v_opening.removed_at is null then
    update private.section_open_windows set removed_at = clock_timestamp()
    where id = v_opening.id
    returning * into v_opening;
    v_effect := 'REMOVED';
  end if;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'effect', v_effect,
    'openWindow', jsonb_build_object('openWindowId', v_opening.id, 'removedAt', v_opening.removed_at)
  );
end;
$function$;

revoke all on function public.remove_section_open_window(uuid, uuid)
from public, anon, authenticated, service_role;
grant execute on function public.remove_section_open_window(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
