begin;

create index reservations_section_list_idx
on private.reservations(section_id, starts_at, id);

create function public.list_venue_reservations(
  p_request_id uuid,
  p_view text default 'ALL',
  p_limit integer default 20,
  p_offset integer default 0,
  p_section_id uuid default null,
  p_source text default null,
  p_range_start timestamptz default null,
  p_range_end timestamptz default null
)
returns jsonb
language plpgsql stable security definer set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_venue jsonb := public.get_my_venue_assignment();
  v_venue_id uuid := (v_venue->>'venueId')::uuid;
  v_now timestamptz := statement_timestamp();
  v_ascending boolean := p_view in ('UPCOMING','ONGOING');
  v_sections jsonb;
  v_items jsonb;
  v_has_more boolean;
begin
  if v_venue_id is null then
    raise exception using errcode = '42501', message = 'VENUE_ASSIGNMENT_REQUIRED';
  end if;
  if p_request_id is null or p_view is null
     or p_view not in ('ALL','UPCOMING','ONGOING','PAST','CANCELLED')
     or p_limit is null or p_limit not between 1 and 50
     or p_offset is null or p_offset < 0
     or (p_source is not null and p_source not in ('APP','EXTERNAL'))
     or (p_range_start is null) <> (p_range_end is null)
     or (p_range_start is not null and (
       not isfinite(p_range_start) or not isfinite(p_range_end) or p_range_start >= p_range_end
     )) then
    raise exception using errcode = '22023', message = 'INVALID_VENUE_RESERVATION_LIST_PARAMETERS';
  end if;
  if p_section_id is not null and not exists (
    select 1 from private.sections where id=p_section_id and venue_id=v_venue_id
  ) then
    raise exception using errcode = '42501', message = 'SECTION_NOT_ACCESSIBLE';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('sectionId', section.id, 'name', section.name)
                            order by section.name, section.id), '[]'::jsonb)
  into v_sections
  from private.sections as section where section.venue_id = v_venue_id;

  with venue_reservations as (
    select reservation.id, reservation.source, reservation.status,
           reservation.starts_at, reservation.ends_at, reservation.cleaning_ends_at,
           reservation.people_count, reservation.total_kurus,
           section.id as section_id,
           coalesce(reservation.selection_snapshot->>'sectionName', section.name) as section_name,
           coalesce(reservation.selection_snapshot->>'venueName', v_venue->>'name') as venue_name,
           case
             when reservation.status <> 'CONFIRMED' then 'CANCELLED'
             when v_now < reservation.starts_at then 'UPCOMING'
             when v_now < reservation.ends_at then 'ONGOING'
             else 'PAST'
           end as time_phase
    from private.reservations as reservation
    join private.sections as section on section.id = reservation.section_id
    where section.venue_id = v_venue_id
      and (p_section_id is null or section.id = p_section_id)
      and (p_source is null or reservation.source = p_source)
      and (p_range_start is null or (
        reservation.starts_at < p_range_end and reservation.cleaning_ends_at > p_range_start
      ))
  ), page as (
    select reservation.*, row_number() over (order by
      case when v_ascending then starts_at end asc,
      case when not v_ascending then starts_at end desc,
      id asc
    ) as position
    from venue_reservations as reservation
    where p_view = 'ALL' or reservation.time_phase = p_view
    order by position
    limit p_limit + 1 offset p_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'reservationId', id, 'source', source, 'status', status, 'timePhase', time_phase,
    'venueName', venue_name, 'sectionId', section_id, 'sectionName', section_name,
    'startsAt', starts_at, 'endsAt', ends_at, 'cleanupEndsAt', cleaning_ends_at,
    'peopleCount', people_count, 'currency', case when total_kurus is not null then 'TRY' end,
    'totalKurus', total_kurus
  ) order by position) filter (where position <= p_offset::bigint + p_limit), '[]'::jsonb),
  count(*) > p_limit
  into v_items, v_has_more
  from page;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'timeZone', 'Europe/Istanbul', 'evaluatedAt', v_now,
    'venue', v_venue, 'sections', v_sections, 'items', v_items,
    'page', jsonb_build_object('limit', p_limit, 'offset', p_offset, 'hasMore', v_has_more)
  );
end;
$function$;

revoke all on function public.list_venue_reservations(uuid, text, integer, integer, uuid, text, timestamptz, timestamptz)
from public, anon, authenticated, service_role;
grant execute on function public.list_venue_reservations(uuid, text, integer, integer, uuid, text, timestamptz, timestamptz)
to authenticated;

notify pgrst, 'reload schema';
commit;
