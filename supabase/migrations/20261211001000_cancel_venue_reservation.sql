begin;

-- Legacy fixtures with only a cancellation status remain readable.
alter table private.reservations
  add column cancellation_kind text,
  add column cancellation_reason text,
  drop constraint customer_cancellation_actor_check,
  add constraint reservation_cancellation_detail_check check (
    (cancelled_at is null and cancelled_by_user_id is null
      and cancellation_kind is null and cancellation_reason is null)
    or (status = 'CANCELLED_BY_CUSTOMER' and source = 'APP'
      and cancelled_at is not null and cancelled_by_user_id is not null
      and customer_user_id is not null and cancelled_by_user_id = customer_user_id
      and cancellation_kind is null and cancellation_reason is null)
    or (status = 'CANCELLED_BY_VENUE' and cancelled_at is not null
      and cancelled_by_user_id is not null and cancellation_kind is not null
      and cancellation_kind in ('NORMAL', 'EXCEPTIONAL_SERVICE_UNAVAILABLE')
      and cancellation_reason is not null and cancellation_reason ~ '[^[:space:]]'
      and char_length(cancellation_reason) <= 500)
  );

create function private.reservation_cancellation_detail(
  p_status text, p_cancelled_at timestamptz, p_kind text, p_reason text
)
returns jsonb
language sql stable set search_path = ''
as $function$
  select case p_status
    when 'CANCELLED_BY_CUSTOMER' then
      jsonb_build_object('actorRole', 'CUSTOMER', 'kind', 'NORMAL', 'cancelledAt', p_cancelled_at)
    when 'CANCELLED_BY_VENUE' then
      jsonb_build_object('actorRole', 'VENUE', 'kind', p_kind, 'reason', p_reason, 'cancelledAt', p_cancelled_at)
  end;
$function$;

create or replace function public.get_reservation_detail(
  p_request_id uuid, p_reservation_id uuid, p_access_context text
)
returns jsonb
language plpgsql stable security definer set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_actor uuid := private.require_reservation_user();
  v_now timestamptz := statement_timestamp();
  v_booking record;
  v_contact jsonb;
  v_current_phone text;
  v_prices jsonb := '[]'::jsonb;
begin
  if p_request_id is null or p_reservation_id is null or p_access_context is null
     or p_access_context not in ('VENUE', 'CUSTOMER') then
    raise exception using errcode = '22023', message = 'INVALID_RESERVATION_DETAIL_REQUEST';
  end if;

  select reservation.*,
         coalesce(reservation.selection_snapshot->>'sectionName', section.name) as section_name,
         coalesce(reservation.selection_snapshot->>'venueName', venue.name) as venue_name
  into v_booking
  from private.reservations as reservation
  join private.sections as section on section.id = reservation.section_id
  join private.venues as venue on venue.id = section.venue_id
  where reservation.id = p_reservation_id
    and case p_access_context
      when 'CUSTOMER' then reservation.source = 'APP' and reservation.customer_user_id = v_actor
      when 'VENUE' then exists (
        select 1 from private.venue_assignments as assignment
        where assignment.user_id = v_actor and assignment.venue_id = venue.id
      )
    end;
  if not found then
    raise exception using errcode = '42501', message = 'RESERVATION_NOT_ACCESSIBLE';
  end if;

  if v_booking.source = 'APP' then
    v_contact := jsonb_build_object(
      'firstName', v_booking.contact_snapshot->>'firstName',
      'lastName', v_booking.contact_snapshot->>'lastName',
      'phone', v_booking.contact_snapshot->>'phone'
    );
    if v_booking.status = 'CONFIRMED' and v_now < v_booking.ends_at then
      select '+' || ltrim(account.phone, '+') into v_current_phone
      from auth.users as account
      where account.id = v_booking.customer_user_id
        and account.phone_confirmed_at is not null
        and account.phone ~ '^[+]?[1-9][0-9]{1,14}$';
      v_current_phone := nullif(v_current_phone, v_contact->>'phone');
    end if;

    select coalesce(jsonb_agg(jsonb_build_object(
      'name', price.name, 'quantity', price.quantity, 'totalKurus', price.total_kurus
    ) order by price.line_number), '[]'::jsonb) into v_prices
    from private.reservation_price_items as price
    where price.reservation_id = v_booking.id;
  end if;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'accessContext', p_access_context,
    'evaluatedAt', v_now, 'timeZone', 'Europe/Istanbul',
    'reservation', jsonb_build_object(
      'reservationId', v_booking.id, 'source', v_booking.source, 'status', v_booking.status,
      'venueName', v_booking.venue_name, 'sectionName', v_booking.section_name,
      'startsAt', v_booking.starts_at, 'endsAt', v_booking.ends_at,
      'cleanupEndsAt', v_booking.cleaning_ends_at,
      'timePhase', case
        when v_booking.status <> 'CONFIRMED' then 'CANCELLED'
        when v_now < v_booking.starts_at then 'UPCOMING'
        when v_now < v_booking.ends_at then 'ONGOING'
        else 'PAST'
      end,
      'peopleCount', v_booking.people_count, 'totalKurus', v_booking.total_kurus,
      'currency', case when v_booking.total_kurus is not null then 'TRY' end,
      'priceItems', v_prices, 'contactSnapshot', v_contact, 'currentVerifiedPhone', v_current_phone,
      'cancellation', private.reservation_cancellation_detail(
        v_booking.status, v_booking.cancelled_at, v_booking.cancellation_kind, v_booking.cancellation_reason
      )
    ),
    'actions', case p_access_context
      when 'VENUE' then jsonb_build_object(
        'venueCancellationMode', private.venue_cancellation_mode(v_booking.status, v_booking.starts_at, v_now),
        'normalCancellationUntil', v_booking.starts_at - interval '12 hours'
      )
      when 'CUSTOMER' then jsonb_build_object(
        'customerCancellationAllowed', v_booking.status = 'CONFIRMED' and v_now <= v_booking.starts_at - interval '12 hours'
      )
    end
  );
end;
$function$;

create or replace function public.cancel_my_reservation(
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
      'cancellation', private.reservation_cancellation_detail(
        v_reservation.status, v_reservation.cancelled_at,
        v_reservation.cancellation_kind, v_reservation.cancellation_reason
      )
    )
  );
end;
$function$;

-- This migration registers the action. It does not invoke it against test bookings.
create function public.cancel_venue_reservation(
  p_request_id uuid, p_reservation_id uuid, p_cancellation_kind text,
  p_reason text, p_confirm_cancellation boolean
)
returns jsonb
language plpgsql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_actor uuid := private.require_reservation_user();
  v_section_id uuid;
  v_venue_id uuid;
  v_booking private.reservations%rowtype;
  v_now timestamptz;
  v_allowed_kind text;
  v_reason text;
  v_effect text := 'ALREADY_CANCELLED';
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_request_id is null or p_reservation_id is null or p_confirm_cancellation is distinct from true
     or p_cancellation_kind is null or p_cancellation_kind not in ('NORMAL','EXCEPTIONAL_SERVICE_UNAVAILABLE') then
    raise exception using errcode = '22023', message = 'INVALID_CANCEL_REQUEST';
  end if;
  if p_reason is null or p_reason !~ '[^[:space:]]' then
    raise exception using errcode = '22023', message = 'REASON_REQUIRED';
  end if;
  v_reason := regexp_replace(p_reason, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  if char_length(v_reason) > 500 then
    raise exception using errcode = '22023', message = 'REASON_TOO_LONG';
  end if;

  select reservation.section_id into v_section_id
  from private.reservations as reservation
  join private.sections as section on section.id = reservation.section_id
  join private.venue_assignments as assignment on assignment.venue_id = section.venue_id
  where reservation.id = p_reservation_id and assignment.user_id = v_actor;
  if not found then
    raise exception using errcode = '42501', message = 'RESERVATION_NOT_ACCESSIBLE';
  end if;

  v_venue_id := private.lock_venue_for_reservation(v_section_id);
  perform 1 from private.venue_assignments as assignment
  where assignment.user_id = v_actor and assignment.venue_id = v_venue_id
  for share;
  if not found then
    raise exception using errcode = '42501', message = 'RESERVATION_NOT_ACCESSIBLE';
  end if;

  select reservation.* into v_booking from private.reservations as reservation
  where reservation.id = p_reservation_id and reservation.section_id = v_section_id
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'RESERVATION_NOT_ACCESSIBLE';
  end if;

  v_now := clock_timestamp();
  if v_booking.status = 'CONFIRMED' then
    v_allowed_kind := private.venue_cancellation_mode(v_booking.status, v_booking.starts_at, v_now);
    if v_allowed_kind is distinct from p_cancellation_kind then
      raise exception using errcode = 'P0001', message = case
        when v_allowed_kind is null then 'EVENT_ALREADY_STARTED'
        when p_cancellation_kind = 'NORMAL' then 'NORMAL_VENUE_CANCELLATION_WINDOW_CLOSED'
        else 'EXCEPTIONAL_VENUE_CANCELLATION_WINDOW_CLOSED'
      end;
    end if;

    update private.reservations set status = 'CANCELLED_BY_VENUE',
      cancelled_at = v_now, cancelled_by_user_id = v_actor,
      cancellation_kind = p_cancellation_kind, cancellation_reason = v_reason
    where id = v_booking.id
    returning * into v_booking;

    -- Keep the full event and cleaning hours blocked after business cancellation.
    insert into private.calendar_blocks (section_id, reason_type, source_reservation_id, starts_at, ends_at)
    select v_booking.section_id, 'VENUE_CANCELLATION', v_booking.id, v_booking.starts_at, v_booking.cleaning_ends_at
    where not exists (
      select 1 from private.calendar_blocks as block
      where block.source_reservation_id = v_booking.id and block.reason_type = 'VENUE_CANCELLATION'
        and block.removed_at is null
        and block.starts_at <= v_booking.starts_at and block.ends_at >= v_booking.cleaning_ends_at
    );

    if v_booking.source = 'APP' then
      insert into private.notification_jobs (
        event_id, reservation_id, recipient_user_id, event_type, created_at, send_deadline
      ) values (
        gen_random_uuid(), v_booking.id, v_booking.customer_user_id,
        case p_cancellation_kind
          when 'NORMAL' then 'RESERVATION_CANCELLED_BY_VENUE'
          else 'RESERVATION_CANCELLED_BY_VENUE_EXCEPTIONAL'
        end,
        v_now, v_now + interval '24 hours'
      );
    end if;
    v_effect := 'CANCELLED';
  end if;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'effect', v_effect,
    'reservation', jsonb_build_object(
      'reservationId', v_booking.id, 'status', v_booking.status,
      'cancellation', private.reservation_cancellation_detail(
        v_booking.status, v_booking.cancelled_at, v_booking.cancellation_kind, v_booking.cancellation_reason
      )
    )
  );
end;
$function$;

revoke all on function private.reservation_cancellation_detail(text, timestamptz, text, text)
from public, anon, authenticated, service_role;
revoke all on function public.cancel_venue_reservation(uuid, uuid, text, text, boolean)
from public, anon, authenticated, service_role;
grant execute on function public.cancel_venue_reservation(uuid, uuid, text, text, boolean) to authenticated;

notify pgrst, 'reload schema';
commit;
