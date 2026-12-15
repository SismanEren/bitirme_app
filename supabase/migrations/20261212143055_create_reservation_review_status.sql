alter table private.reservations
  add constraint reservations_review_owner_section_key unique (id, customer_user_id, section_id);
alter table private.sections
  add constraint sections_review_venue_key unique (id, venue_id);

create table private.reviews (
  id uuid primary key default gen_random_uuid(),
  reservation_id uuid not null unique,
  customer_user_id uuid not null,
  section_id uuid not null,
  venue_id uuid not null,
  rating integer,
  comment text,
  author_display_name text,
  created_at timestamptz not null default clock_timestamp(),
  deleted_at timestamptz,
  foreign key (reservation_id, customer_user_id, section_id)
    references private.reservations(id, customer_user_id, section_id) on delete restrict,
  foreign key (section_id, venue_id)
    references private.sections(id, venue_id) on delete restrict,
  constraint review_content_matches_state check (
    (deleted_at is null
      and rating is not null and rating between 1 and 5
      and (comment is null or char_length(comment) between 1 and 1000)
      and author_display_name is not null and btrim(author_display_name) <> '')
    or (deleted_at is not null and deleted_at >= created_at
      and rating is null and comment is null and author_display_name is null)
  )
);
create unique index reviews_one_active_per_customer_venue
  on private.reviews (customer_user_id, venue_id) where deleted_at is null;
create index reviews_section_venue_idx on private.reviews (section_id, venue_id);

alter table private.reviews enable row level security;
revoke all on table private.reviews from public, anon, authenticated, service_role;

create function private.read_my_reservation_review_status(
  p_request_id uuid, p_reservation_id uuid
)
returns jsonb
language plpgsql stable security definer set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_user_id uuid := private.require_reservation_user();
  v_now timestamptz := statement_timestamp();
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
    when v_now <= v_reservation.ends_at then 'RESERVATION_NOT_ENDED'
    when v_source_review.id is not null then 'REVIEW_RIGHT_USED'
    when exists (
      select 1 from private.venue_assignments as assignment
      where assignment.user_id = v_user_id and assignment.venue_id = v_reservation.venue_id
    ) then 'OWN_VENUE_REVIEW_FORBIDDEN'
    when v_active_review.id is not null then 'ACTIVE_VENUE_REVIEW_EXISTS'
  end;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'reservationId', p_reservation_id,
    'evaluatedAt', v_now,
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

create function public.get_my_reservation_review_status(p_request_id uuid, p_reservation_id uuid)
returns jsonb
language sql stable security invoker set search_path = ''
return private.read_my_reservation_review_status(p_request_id, p_reservation_id);

revoke all on function private.read_my_reservation_review_status(uuid, uuid),
  public.get_my_reservation_review_status(uuid, uuid)
from public, anon, authenticated, service_role;
grant execute on function private.read_my_reservation_review_status(uuid, uuid),
  public.get_my_reservation_review_status(uuid, uuid)
to authenticated;

notify pgrst, 'reload schema';
