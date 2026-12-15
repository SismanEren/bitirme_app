begin;

create function private.venue_cancellation_mode(
  p_status text, p_starts_at timestamptz, p_evaluated_at timestamptz
)
returns text
language sql immutable strict set search_path = ''
as $function$
  select case
    when p_status <> 'CONFIRMED' or p_evaluated_at >= p_starts_at then null
    when p_evaluated_at <= p_starts_at - interval '12 hours' then 'NORMAL'
    else 'EXCEPTIONAL_SERVICE_UNAVAILABLE'
  end;
$function$;

create function public.get_reservation_detail(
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
      'cancellation', case v_booking.status
        when 'CANCELLED_BY_CUSTOMER' then jsonb_build_object('actorRole', 'CUSTOMER', 'cancelledAt', v_booking.cancelled_at)
        when 'CANCELLED_BY_VENUE' then jsonb_build_object('actorRole', 'VENUE')
      end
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

revoke all on function private.venue_cancellation_mode(text, timestamptz, timestamptz)
from public, anon, authenticated, service_role;
revoke all on function public.get_reservation_detail(uuid, uuid, text)
from public, anon, authenticated, service_role;
grant execute on function public.get_reservation_detail(uuid, uuid, text) to authenticated;

notify pgrst, 'reload schema';
commit;
