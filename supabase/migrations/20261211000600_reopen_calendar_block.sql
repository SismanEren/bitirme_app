begin;

create function public.reopen_calendar_block(p_request_id uuid, p_block_id uuid)
returns jsonb
language plpgsql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_actor_id uuid := private.require_reservation_user();
  v_section_id uuid;
  v_venue_id uuid;
  v_block private.calendar_blocks%rowtype;
  v_effect text := 'ALREADY_REOPENED';
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_request_id is null or p_block_id is null then
    raise exception using errcode = '22023', message = 'INVALID_REOPEN_REQUEST';
  end if;

  select block.section_id into v_section_id
  from private.calendar_blocks as block
  join private.sections as section on section.id = block.section_id
  join private.venue_assignments as assignment on assignment.venue_id = section.venue_id
  where block.id = p_block_id and assignment.user_id = v_actor_id;
  if not found then
    raise exception using errcode = '42501', message = 'CALENDAR_BLOCK_NOT_ACCESSIBLE';
  end if;

  v_venue_id := private.lock_venue_for_reservation(v_section_id);

  perform 1 from private.venue_assignments as assignment
  where assignment.user_id = v_actor_id and assignment.venue_id = v_venue_id
  for share;
  if not found then
    raise exception using errcode = '42501', message = 'CALENDAR_BLOCK_NOT_ACCESSIBLE';
  end if;

  select block.* into v_block from private.calendar_blocks as block
  where block.id = p_block_id and block.section_id = v_section_id
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'CALENDAR_BLOCK_NOT_ACCESSIBLE';
  end if;

  if v_block.removed_at is null then
    update private.calendar_blocks set removed_at = clock_timestamp()
    where id = v_block.id
    returning * into v_block;
    v_effect := 'REOPENED';
  end if;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'effect', v_effect,
    'calendarBlock', jsonb_build_object('blockId', v_block.id, 'reopenedAt', v_block.removed_at)
  );
end;
$function$;

revoke all on function public.reopen_calendar_block(uuid, uuid)
from public, anon, authenticated, service_role;
grant execute on function public.reopen_calendar_block(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
