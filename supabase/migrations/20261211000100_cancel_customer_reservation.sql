begin;

alter table private.reservations
  add column cancelled_at timestamptz,
  add column cancelled_by_user_id uuid references auth.users(id) on delete restrict,
  add constraint customer_cancellation_actor_check check (
    (cancelled_at is null and cancelled_by_user_id is null)
    or (source = 'APP' and status = 'CANCELLED_BY_CUSTOMER'
        and cancelled_at is not null and cancelled_by_user_id is not null
        and customer_user_id is not null and cancelled_by_user_id = customer_user_id)
  );

create function public.cancel_my_reservation(
  p_request_id uuid,
  p_reservation_id uuid,
  p_confirm_cancellation boolean
)
returns jsonb
language plpgsql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_user_id uuid := private.require_reservation_user();
  v_section_id uuid;
  v_venue_id uuid;
  v_now timestamptz;
  v_reservation private.reservations%rowtype;
  v_effect text := 'ALREADY_CANCELLED';
  v_event_id uuid;
begin
  if p_request_id is null or p_reservation_id is null
     or p_confirm_cancellation is distinct from true then
    raise exception using errcode = '22023', message = 'INVALID_CANCEL_REQUEST';
  end if;

  select reservation.section_id into v_section_id
  from private.reservations as reservation
  where reservation.id = p_reservation_id and reservation.source = 'APP'
    and reservation.customer_user_id = v_user_id;

  if not found then
    raise exception using errcode = 'P0001', message = 'RESERVATION_NOT_ACCESSIBLE';
  end if;

  v_venue_id := private.lock_venue_for_reservation(v_section_id);

  select reservation.* into v_reservation
  from private.reservations as reservation
  where reservation.id = p_reservation_id and reservation.source = 'APP'
    and reservation.customer_user_id = v_user_id and reservation.section_id = v_section_id
  for update;

  if not found then
    raise exception using errcode = 'P0001', message = 'RESERVATION_NOT_ACCESSIBLE';
  end if;

  v_now := clock_timestamp();
  if v_reservation.status = 'CONFIRMED' then
    if v_now > v_reservation.starts_at - interval '12 hours' then
      return jsonb_build_object(
        'ok', false, 'requestId', p_request_id, 'evaluatedAt', v_now,
        'code', 'CUSTOMER_CANCELLATION_WINDOW_CLOSED'
      );
    end if;

    update private.reservations
    set status = 'CANCELLED_BY_CUSTOMER',
        cancelled_at = v_now,
        cancelled_by_user_id = v_user_id
    where id = p_reservation_id
    returning * into v_reservation;

    v_event_id := gen_random_uuid();
    insert into private.notification_jobs (
      event_id, reservation_id, recipient_user_id, event_type, created_at, send_deadline
    )
    select v_event_id, p_reservation_id, assignment.user_id,
           'RESERVATION_CANCELLED_BY_CUSTOMER', v_now, v_now + interval '24 hours'
    from private.venue_assignments as assignment
    where assignment.venue_id = v_venue_id
    order by assignment.user_id;

    v_effect := 'CANCELLED';
  end if;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'evaluatedAt', v_now, 'effect', v_effect,
    'reservation', jsonb_build_object(
      'reservationId', v_reservation.id, 'status', v_reservation.status,
      'startsAt', v_reservation.starts_at, 'endsAt', v_reservation.ends_at,
      'cleanupEndsAt', v_reservation.cleaning_ends_at,
      'cancellation', case when v_reservation.cancelled_at is not null then
        jsonb_build_object('actorRole', 'CUSTOMER', 'kind', 'NORMAL',
                           'cancelledAt', v_reservation.cancelled_at)
      end
    )
  );
end;
$function$;

revoke all on function public.cancel_my_reservation(uuid, uuid, boolean)
from public, anon, authenticated, service_role;
grant execute on function public.cancel_my_reservation(uuid, uuid, boolean)
to authenticated;

notify pgrst, 'reload schema';

commit;
