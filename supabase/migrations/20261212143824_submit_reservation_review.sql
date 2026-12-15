create function private.reservation_review_status_at(
  p_request_id uuid, p_reservation_id uuid, p_now timestamptz
)
returns jsonb
language plpgsql stable security invoker set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_user_id uuid := private.require_reservation_user();
  v_reservation record;
  v_source_review private.reviews%rowtype;
  v_active_review private.reviews%rowtype;
  v_reason text;
begin
  if p_request_id is null or p_reservation_id is null then
    raise exception using errcode = '22023', message = 'INVALID_REVIEW_STATUS_REQUEST';
  end if;

  select reservation.status, reservation.ends_at, section.venue_id
    into v_reservation
  from private.reservations as reservation
  join private.sections as section on section.id = reservation.section_id
  where reservation.id = p_reservation_id
    and reservation.customer_user_id = v_user_id
    and reservation.source = 'APP';

  if not found then
    raise exception using errcode = '42501', message = 'RESERVATION_NOT_ACCESSIBLE';
  end if;

  select review.* into v_source_review
  from private.reviews as review
  where review.reservation_id = p_reservation_id;

  select review.* into v_active_review
  from private.reviews as review
  where review.customer_user_id = v_user_id
    and review.venue_id = v_reservation.venue_id
    and review.deleted_at is null;

  v_reason := case
    when v_reservation.status <> 'CONFIRMED' then 'RESERVATION_CANCELLED'
    when p_now <= v_reservation.ends_at then 'RESERVATION_NOT_ENDED'
    when v_source_review.id is not null then 'REVIEW_RIGHT_USED'
    when exists (
      select 1 from private.venue_assignments as assignment
      where assignment.user_id = v_user_id and assignment.venue_id = v_reservation.venue_id
    ) then 'OWN_VENUE_REVIEW_FORBIDDEN'
    when v_active_review.id is not null then 'ACTIVE_VENUE_REVIEW_EXISTS'
  end;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'reservationId', p_reservation_id,
    'evaluatedAt', p_now,
    'reservationReviewState', case
      when v_source_review.id is null then 'UNUSED'
      when v_source_review.deleted_at is null then 'ACTIVE'
      else 'DELETED'
    end,
    'reviewId', v_source_review.id,
    'activeVenueReview', case when v_active_review.id is not null then jsonb_build_object(
      'reviewId', v_active_review.id, 'rating', v_active_review.rating,
      'comment', v_active_review.comment, 'createdAt', v_active_review.created_at
    ) end,
    'eligibility', jsonb_build_object('canSubmit', v_reason is null, 'reason', v_reason)
  );
end;
$function$;

revoke all on function private.reservation_review_status_at(uuid, uuid, timestamptz)
from public, anon, authenticated, service_role;

create or replace function private.read_my_reservation_review_status(
  p_request_id uuid, p_reservation_id uuid
)
returns jsonb
language sql stable security definer set search_path = ''
return private.reservation_review_status_at(p_request_id, p_reservation_id, statement_timestamp());

create function private.submit_reservation_review(
  p_request_id uuid, p_reservation_id uuid, p_rating integer, p_comment text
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
  v_review private.reviews%rowtype;
  v_status jsonb;
  v_reason text;
  v_first_name text;
  v_last_initial text;
  v_comment text := nullif(btrim(p_comment,
    U&'\0009\000A\000B\000C\000D\0020\0085\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF'), '');
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_request_id is null or p_reservation_id is null or p_rating is null
     or p_rating not between 1 and 5 then
    raise exception using errcode = '22023', message = 'INVALID_REVIEW_RATING';
  end if;
  if char_length(v_comment) > 1000 then
    raise exception using errcode = '22023', message = 'REVIEW_COMMENT_TOO_LONG';
  end if;

  select reservation.section_id into v_section_id
  from private.reservations as reservation
  where reservation.id = p_reservation_id and reservation.customer_user_id = v_user_id
    and reservation.source = 'APP';
  if not found then
    raise exception using errcode = '42501', message = 'RESERVATION_NOT_ACCESSIBLE';
  end if;

  v_venue_id := private.lock_venue_for_reservation(v_section_id);
  perform 1 from private.reservations as reservation
  where reservation.id = p_reservation_id and reservation.customer_user_id = v_user_id
    and reservation.section_id = v_section_id and reservation.source = 'APP'
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'RESERVATION_NOT_ACCESSIBLE';
  end if;

  v_now := clock_timestamp();
  select review.* into v_review
  from private.reviews as review
  where review.reservation_id = p_reservation_id;
  if found then
    if v_review.deleted_at is not null then
      raise exception using errcode = 'P0001', message = 'REVIEW_RIGHT_USED';
    end if;
    if v_review.rating is distinct from p_rating or v_review.comment is distinct from v_comment then
      raise exception using errcode = 'P0001', message = 'REVIEW_IMMUTABLE';
    end if;
    return private.reservation_review_status_at(p_request_id, p_reservation_id, v_now)
      || jsonb_build_object('effect', 'ALREADY_SUBMITTED');
  end if;

  v_status := private.reservation_review_status_at(p_request_id, p_reservation_id, v_now);
  v_reason := v_status #>> '{eligibility,reason}';
  if v_reason is not null then
    raise exception using errcode = 'P0001', message = v_reason;
  end if;

  select btrim(profile.first_name), left(normalize(btrim(profile.last_name), NFC), 1)
  into v_first_name, v_last_initial
  from private.profiles as profile
  where profile.user_id = v_user_id;
  if v_first_name is null or v_first_name !~ '[^[:space:]]'
     or v_last_initial is null or v_last_initial !~ '^[[:alpha:]]$' then
    raise exception using errcode = 'P0001', message = 'REVIEW_PROFILE_REQUIRED';
  end if;

  insert into private.reviews (
    reservation_id, customer_user_id, section_id, venue_id, rating, comment, author_display_name
  ) values (
    p_reservation_id, v_user_id, v_section_id, v_venue_id, p_rating, v_comment,
    v_first_name || ' ' || case v_last_initial when 'i' then 'İ' when 'ı' then 'I'
                            else upper(v_last_initial) end || '.'
  );

  return private.reservation_review_status_at(p_request_id, p_reservation_id, v_now)
    || jsonb_build_object('effect', 'CREATED');
end;
$function$;

create function public.submit_review(
  p_request_id uuid, p_reservation_id uuid, p_rating integer, p_comment text default null
)
returns jsonb
language sql volatile security invoker set search_path = ''
return private.submit_reservation_review(p_request_id, p_reservation_id, p_rating, p_comment);

revoke all on function private.submit_reservation_review(uuid, uuid, integer, text),
  public.submit_review(uuid, uuid, integer, text)
from public, anon, authenticated, service_role;
grant execute on function private.submit_reservation_review(uuid, uuid, integer, text),
  public.submit_review(uuid, uuid, integer, text)
to authenticated;

notify pgrst, 'reload schema';
