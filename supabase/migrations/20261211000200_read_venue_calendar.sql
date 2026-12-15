begin;

create function public.get_my_venue_assignment()
returns jsonb
language sql stable security definer set search_path = ''
as $function$
  select jsonb_build_object('venueId', venue.id, 'name', venue.name)
  from private.venue_assignments as assignment
  join private.venues as venue on venue.id = assignment.venue_id
  where assignment.user_id = private.require_reservation_user();
$function$;

create function public.get_venue_calendar(
  p_request_id uuid,
  p_range_start timestamptz,
  p_range_end timestamptz,
  p_section_id uuid default null
)
returns jsonb
language plpgsql stable security definer
set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_venue jsonb := public.get_my_venue_assignment();
  v_venue_id uuid := (v_venue->>'venueId')::uuid;
  v_sections jsonb;
  v_openings jsonb;
  v_reservations jsonb;
  v_blocks jsonb;
begin
  if v_venue_id is null then
    raise exception using errcode = '42501', message = 'VENUE_ASSIGNMENT_REQUIRED';
  end if;
  if p_request_id is null or p_range_start is null or p_range_end is null
     or not isfinite(p_range_start) or not isfinite(p_range_end)
     or p_range_start >= p_range_end then
    raise exception using errcode = '22023', message = 'INVALID_INTERVAL';
  end if;
  if p_range_end - p_range_start > interval '31 days' then
    raise exception using errcode = '22023', message = 'RANGE_TOO_LARGE';
  end if;

  if p_section_id is not null and not exists (
    select 1 from private.sections as section
    where section.id = p_section_id and section.venue_id = v_venue_id
  ) then
    raise exception using errcode = '42501', message = 'SECTION_NOT_ACCESSIBLE';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object('sectionId', section.id, 'name', section.name)
    order by section.name, section.id
  ), '[]'::jsonb) into v_sections
  from private.sections as section
  where section.venue_id = v_venue_id;

  select coalesce(jsonb_agg(
    jsonb_build_object('openWindowId', item.id, 'sectionId', item.section_id,
                       'startsAt', item.starts_at, 'endsAt', item.ends_at)
    order by item.starts_at, item.id
  ), '[]'::jsonb) into v_openings
  from (
    select opening.id, opening.section_id, opening.starts_at, opening.ends_at
    from private.section_open_windows as opening
    join private.sections as section on section.id = opening.section_id
    where section.venue_id = v_venue_id and (p_section_id is null or section.id = p_section_id)
      and opening.removed_at is null
      and opening.starts_at < p_range_end and opening.ends_at > p_range_start
    order by opening.starts_at, opening.id limit 501
  ) as item;

  select coalesce(jsonb_agg(
    jsonb_build_object('reservationId', item.id, 'sectionId', item.section_id,
                       'source', item.source, 'status', item.status,
                       'startsAt', item.starts_at, 'endsAt', item.ends_at,
                       'cleanupEndsAt', item.cleaning_ends_at)
    order by item.starts_at, item.id
  ), '[]'::jsonb) into v_reservations
  from (
    select reservation.id, reservation.section_id, reservation.source, reservation.status,
           reservation.starts_at, reservation.ends_at, reservation.cleaning_ends_at
    from private.reservations as reservation
    join private.sections as section on section.id = reservation.section_id
    where section.venue_id = v_venue_id and (p_section_id is null or section.id = p_section_id)
      and reservation.starts_at < p_range_end and reservation.cleaning_ends_at > p_range_start
    order by reservation.starts_at, reservation.id limit 501
  ) as item;

  select coalesce(jsonb_agg(
    jsonb_build_object('blockId', item.id, 'sectionId', item.section_id, 'reasonType', item.reason_type,
                       'startsAt', item.starts_at, 'endsAt', item.ends_at)
    order by item.starts_at, item.id
  ), '[]'::jsonb) into v_blocks
  from (
    select block.id, block.section_id, block.reason_type, block.starts_at, block.ends_at
    from private.calendar_blocks as block
    join private.sections as section on section.id = block.section_id
    where section.venue_id = v_venue_id and (p_section_id is null or section.id = p_section_id)
      and block.removed_at is null
      and block.starts_at < p_range_end and block.ends_at > p_range_start
    order by block.starts_at, block.id limit 501
  ) as item;

  if jsonb_array_length(v_openings) + jsonb_array_length(v_reservations)
     + jsonb_array_length(v_blocks) > 500 then
    raise exception using errcode = '22023', message = 'CALENDAR_RESULT_TOO_LARGE';
  end if;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'evaluatedAt', statement_timestamp(),
    'timeZone', 'Europe/Istanbul', 'venue', v_venue, 'sections', v_sections,
    'openWindows', v_openings, 'reservations', v_reservations, 'calendarBlocks', v_blocks
  );
end;
$function$;

revoke all on function public.get_my_venue_assignment(),
  public.get_venue_calendar(uuid, timestamptz, timestamptz, uuid)
from public, anon, authenticated, service_role;
grant execute on function public.get_my_venue_assignment(),
  public.get_venue_calendar(uuid, timestamptz, timestamptz, uuid)
to authenticated;

notify pgrst, 'reload schema';
commit;
