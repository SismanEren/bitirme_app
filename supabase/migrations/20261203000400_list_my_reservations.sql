begin;

create index reservations_customer_list_idx
on private.reservations(customer_user_id, starts_at, id) where source = 'APP';

create function public.list_my_reservations(
  p_request_id uuid,
  p_view text default 'ALL',
  p_limit integer default 20,
  p_offset integer default 0
)
returns jsonb
language plpgsql stable security definer set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_user_id uuid := private.require_reservation_user();
  v_now timestamptz := statement_timestamp();
  v_ascending boolean := p_view in ('UPCOMING', 'ONGOING');
  v_items jsonb;
  v_has_more boolean;
begin
  if p_request_id is null or p_view is null
     or p_view not in ('ALL', 'UPCOMING', 'ONGOING', 'PAST', 'CANCELLED')
     or p_limit is null or p_limit not between 1 and 50
     or p_offset is null or p_offset < 0 then
    raise exception using errcode = '22023', message = 'invalid_customer_reservation_list_parameters';
  end if;

  with owner_reservations as (
    select reservation.id, reservation.source, reservation.status,
           reservation.starts_at, reservation.ends_at, reservation.cleaning_ends_at,
           reservation.people_count, reservation.total_kurus,
           reservation.selection_snapshot->>'venueName' as venue_name,
           reservation.selection_snapshot->>'sectionName' as section_name,
           case
             when reservation.status <> 'CONFIRMED' then 'CANCELLED'
             when v_now < reservation.starts_at then 'UPCOMING'
             when v_now < reservation.ends_at then 'ONGOING'
             else 'PAST'
           end as time_phase
    from private.reservations as reservation
    where reservation.customer_user_id = v_user_id and reservation.source = 'APP'
  ), page as (
    select reservation.*,
           row_number() over (order by
             case when v_ascending then starts_at end asc,
             case when not v_ascending then starts_at end desc,
             id asc
           ) as position
    from owner_reservations as reservation
    where p_view = 'ALL' or reservation.time_phase = p_view
    order by position
    limit p_limit + 1 offset p_offset
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'reservationId', id, 'source', source, 'status', status, 'timePhase', time_phase,
           'venueName', venue_name, 'sectionName', section_name, 'startsAt', starts_at,
           'endsAt', ends_at, 'cleanupEndsAt', cleaning_ends_at, 'peopleCount', people_count,
           'currency', 'TRY', 'totalKurus', total_kurus
         ) order by position) filter (where position <= p_offset::bigint + p_limit), '[]'::jsonb),
         count(*) > p_limit
  into v_items, v_has_more
  from page;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'timeZone', 'Europe/Istanbul', 'evaluatedAt', v_now,
    'items', v_items, 'page', jsonb_build_object('limit', p_limit, 'offset', p_offset, 'hasMore', v_has_more)
  );
end;
$function$;

revoke all on function public.list_my_reservations(uuid, text, integer, integer)
from public, anon, authenticated, service_role;
grant execute on function public.list_my_reservations(uuid, text, integer, integer)
to authenticated;

notify pgrst, 'reload schema';

commit;
