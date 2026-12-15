-- Local disposable PostgreSQL only. Run after reservation_test_fixture.sql.
begin;

do $fixture_guard$
begin
  if to_regclass('auth.reservation_test_stub') is null then
    raise exception 'The local Auth fixture is required';
  end if;
end;
$fixture_guard$;

create temp table review_test_bookings (
  name text primary key,
  reservation_id uuid not null default gen_random_uuid(),
  quote_id uuid not null default gen_random_uuid(),
  owner_id uuid not null,
  section_id uuid not null,
  starts_at timestamptz not null,
  status text not null default 'CONFIRMED'
) on commit drop;

insert into review_test_bookings (name, owner_id, section_id, starts_at, status)
select fixture.name, fixture.owner_id, 'b3000000-0000-4000-8000-000000000001',
       anchor_at + fixture.start_delta, fixture.status
from auth.reservation_test_stub
cross join (values
  ('review-prior', 'b1000000-0000-4000-8000-000000000001'::uuid, '-4 days'::interval, 'CONFIRMED'),
  ('review-next', 'b1000000-0000-4000-8000-000000000001', '-3 days', 'CONFIRMED'),
  ('review-cancelled', 'b1000000-0000-4000-8000-000000000001', '-2 days', 'CANCELLED_BY_CUSTOMER'),
  ('review-upcoming', 'b1000000-0000-4000-8000-000000000001', '3 days', 'CONFIRMED'),
  ('review-managed', 'b1000000-0000-4000-8000-000000000002', '-2 days', 'CONFIRMED')
) as fixture(name, owner_id, start_delta, status);

insert into private.venues (id, name, description, district, is_published)
values
  ('b2010000-0000-4000-8000-000000000001', 'A Popüler', 'Sıralama kurgusu', 'IZMIT', true),
  ('b2010000-0000-4000-8000-000000000002', 'B Yüksek Puan', 'Sıralama kurgusu', 'IZMIT', true),
  ('b2010000-0000-4000-8000-000000000003', 'C Yorumsuz', 'Sıralama kurgusu', 'IZMIT', true),
  ('b2010000-0000-4000-8000-000000000004', 'D Kapalı', 'Sıralama kurgusu', 'IZMIT', false);

insert into private.sections (id, venue_id, name, max_people)
select ('b3010000-0000-4000-8000-' || right(venue.id::text, 12))::uuid,
       venue.id, 'Sıralama bölümü', 40
from private.venues as venue
where venue.id::text like 'b2010000-%';

insert into private.section_open_windows (section_id, starts_at, ends_at)
select section.id, anchor_at + interval '1 day', anchor_at + interval '7 days'
from private.sections as section cross join auth.reservation_test_stub
where section.id::text like 'b3010000-%';

insert into private.section_weekly_rates (section_id, weekday, hourly_price_kurus)
select section.id, weekday, case right(section.id::text, 1)
  when '1' then 90000 when '2' then 110000 when '3' then 50000 else 20000 end
from private.sections as section cross join generate_series(1, 7) as weekday
where section.id::text like 'b3010000-%';

create temp table review_ranking_inputs (
  name text primary key,
  owner_id uuid not null default gen_random_uuid(),
  section_id uuid not null,
  rating integer
) on commit drop;

-- 56 × 5 + 24 × 4 = 376. The 80 ratings average 4.7.
insert into review_ranking_inputs (name, section_id, rating)
select 'popular-' || position, 'b3010000-0000-4000-8000-000000000001'::uuid,
       case when position <= 56 then 5 else 4 end
from generate_series(1, 80) as position
union all
select 'top-' || position, 'b3010000-0000-4000-8000-000000000002', 5
from generate_series(1, 2) as position
union all
select 'deleted', 'b3010000-0000-4000-8000-000000000003', null
union all
select 'private', 'b3010000-0000-4000-8000-000000000004', 5;

insert into auth.users (id) select owner_id from review_ranking_inputs;

insert into review_test_bookings (name, owner_id, section_id, starts_at)
select input.name, input.owner_id, input.section_id, anchor_at - interval '5 days'
from review_ranking_inputs as input cross join auth.reservation_test_stub;

insert into private.reservation_quotes (
  id, owner_user_id, section_id, quote_request_id, created_at, valid_until,
  starts_at, ends_at, people_count, extra_service_ids, selection_snapshot,
  price_breakdown, contact_snapshot, cancel_until, cancellation_policy_version,
  requires_no_cancellation_acknowledgement
)
select quote_id, owner_id, section_id, gen_random_uuid(),
       starts_at - interval '2 days', starts_at - interval '2 days' + interval '10 minutes',
       starts_at, starts_at + interval '1 hour', 20, '{}'::uuid[],
       '{}', '{}', '{}', starts_at - interval '12 hours', 1, false
from review_test_bookings;

insert into private.reservations (
  id, section_id, source, customer_user_id, status, starts_at, ends_at, cleaning_ends_at,
  created_by_user_id, source_quote_id, people_count, selection_snapshot, contact_snapshot,
  confirmed_at, total_kurus
)
select reservation_id, section_id, 'APP', owner_id, status, starts_at, starts_at + interval '1 hour',
       starts_at + interval '2 hours', owner_id, quote_id, 20, '{}', '{}',
       starts_at - interval '2 days', 50000
from review_test_bookings;

insert into private.reviews (
  reservation_id, customer_user_id, section_id, venue_id,
  rating, author_display_name, created_at, deleted_at
)
select booking.reservation_id, input.owner_id, input.section_id, section.venue_id,
       input.rating, case when input.rating is not null then 'Deneme K.' end,
       anchor_at - interval '4 days',
       case when input.rating is null then anchor_at - interval '3 days' end
from review_ranking_inputs as input
join review_test_bookings as booking using (name)
join private.sections as section on section.id = input.section_id
cross join auth.reservation_test_stub;

do $review_lifecycle$
declare
  v_customer constant uuid := 'b1000000-0000-4000-8000-000000000001';
  v_manager constant uuid := 'b1000000-0000-4000-8000-000000000002';
  v_venue constant uuid := 'b2000000-0000-4000-8000-000000000001';
  v_first_id uuid;
  v_next_id uuid;
  v_cancelled_id uuid;
  v_upcoming_id uuid;
  v_managed_id uuid;
  v_review_id uuid;
  v_response jsonb;
  v_deleted_at text;
begin
  select reservation_id into strict v_first_id from review_test_bookings where name='review-prior';
  select reservation_id into strict v_next_id from review_test_bookings where name='review-next';
  select reservation_id into strict v_cancelled_id from review_test_bookings where name='review-cancelled';
  select reservation_id into strict v_upcoming_id from review_test_bookings where name='review-upcoming';
  select reservation_id into strict v_managed_id from review_test_bookings where name='review-managed';

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_customer::text, true);
  if public.get_my_reservation_review_status(gen_random_uuid(), v_first_id)
     #>> '{eligibility,canSubmit}' is distinct from 'true'
     or public.get_my_reservation_review_status(gen_random_uuid(), v_upcoming_id)
     #>> '{eligibility,reason}' is distinct from 'RESERVATION_NOT_ENDED'
     or public.get_my_reservation_review_status(gen_random_uuid(), v_cancelled_id)
     #>> '{eligibility,reason}' is distinct from 'RESERVATION_CANCELLED' then
    raise exception 'Incorrect review eligibility for completed, upcoming or cancelled reservation';
  end if;

  v_response := public.submit_review(gen_random_uuid(), v_first_id, 4, E'\tİlk yorum 🎈\n');
  v_review_id := (v_response->>'reviewId')::uuid;
  if v_response->>'effect' is distinct from 'CREATED'
     or v_response #>> '{activeVenueReview,comment}' is distinct from 'İlk yorum 🎈'
     or v_review_id is null then
    raise exception 'New review must retain its normalized contents';
  end if;
  if public.submit_review(gen_random_uuid(), v_first_id, 4, 'İlk yorum 🎈')->>'effect'
     is distinct from 'ALREADY_SUBMITTED' then
    raise exception 'Same-input review retry is not idempotent';
  end if;

  begin
    perform public.submit_review(gen_random_uuid(), v_first_id, 5, 'Yeni içerik');
    raise exception 'Review content was edited';
  exception when raise_exception then
    if sqlerrm <> 'REVIEW_IMMUTABLE' then raise; end if;
  end;
  begin
    perform public.submit_review(gen_random_uuid(), v_next_id, 5);
    raise exception 'A second active review was accepted';
  exception when raise_exception then
    if sqlerrm <> 'ACTIVE_VENUE_REVIEW_EXISTS' then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  begin
    perform public.delete_my_review(gen_random_uuid(), v_review_id);
    raise exception 'An assigned manager deleted another customer''s review';
  exception when insufficient_privilege then
    if sqlerrm <> 'REVIEW_NOT_ACCESSIBLE' then raise; end if;
  end;
  begin
    perform public.submit_review(gen_random_uuid(), v_managed_id, 5);
    raise exception 'A manager reviewed their assigned venue';
  exception when raise_exception then
    if sqlerrm <> 'OWN_VENUE_REVIEW_FORBIDDEN' then raise; end if;
  end;
  reset role;

  set local role anon;
  v_response := public.list_venue_reviews(gen_random_uuid(), v_venue);
  if v_response #>> '{items,0,authorDisplayName}' is distinct from 'Örnek K.'
     or v_response #>> '{summary,reviewCount}' is distinct from '1' then
    raise exception 'Guest cannot see the author label or count';
  end if;
  reset role;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_customer::text, true);
  v_response := public.delete_my_review(gen_random_uuid(), v_review_id);
  v_deleted_at := v_response->>'deletedAt';
  if v_response->>'effect' is distinct from 'DELETED' or v_deleted_at is null then
    raise exception 'Owner delete did not succeed';
  end if;

  v_response := public.get_my_reservation_review_status(gen_random_uuid(), v_first_id);
  if v_response->>'reservationReviewState' is distinct from 'DELETED'
     or v_response #>> '{eligibility,reason}' is distinct from 'REVIEW_RIGHT_USED'
     or v_response->>'activeVenueReview' is not null then
    raise exception 'A deleted review still exposes data or reopened its reservation right';
  end if;
  begin
    perform public.submit_review(gen_random_uuid(), v_first_id, 4, 'İlk yorum 🎈');
    raise exception 'The old reservation was able to create a new review';
  exception when raise_exception then
    if sqlerrm <> 'REVIEW_RIGHT_USED' then raise; end if;
  end;

  if public.list_venue_reviews(gen_random_uuid(), v_venue) #>> '{summary,reviewCount}'
     is distinct from '0' then
    raise exception 'Deleted review still counts in the public summary';
  end if;
  if public.submit_review(gen_random_uuid(), v_next_id, 5)->>'effect' is distinct from 'CREATED' then
    raise exception 'Another reservation cannot be reviewed after deleting the first';
  end if;
  v_response := public.delete_my_review(gen_random_uuid(), v_review_id);
  if v_response->>'effect' is distinct from 'ALREADY_DELETED'
     or v_response->>'deletedAt' is distinct from v_deleted_at
     or (public.list_venue_reviews(gen_random_uuid(), v_venue) #>> '{summary,ratingAverage}')::numeric
        is distinct from 5 then
    raise exception 'An old delete retry changed the replacement review or the original deletion time';
  end if;

  reset role;
  if exists (select 1 from private.reviews where id=v_review_id
             and (rating is not null or comment is not null or author_display_name is not null)) then
    raise exception 'Deleted review content was retained';
  end if;
  raise notice 'Passed: review eligibility, ownership, repeat safety, comment, public privacy and deletion';
end;
$review_lifecycle$;

do $ranking$
declare
  v_popular constant uuid := 'b2010000-0000-4000-8000-000000000001';
  v_top constant uuid := 'b2010000-0000-4000-8000-000000000002';
  v_empty constant uuid := 'b2010000-0000-4000-8000-000000000003';
  v_private constant uuid := 'b2010000-0000-4000-8000-000000000004';
  v_starts_at timestamp;
  v_results uuid[];
  v_page jsonb;
begin
  select (anchor_at + interval '4 days') at time zone 'Europe/Istanbul'
  into strict v_starts_at from auth.reservation_test_stub;
  set local role anon;

  select array_agg(card.venue_id order by card.ordinality) into v_results
  from public.search_izmit_venues_sorted(p_sort=>'RECOMMENDED') with ordinality as card
  where card.venue_id in (v_popular,v_top,v_empty,v_private);
  if v_results is distinct from array[v_popular,v_top,v_empty] then
    raise exception 'Incorrect adjusted ranking, unrated fallback or publication scope';
  end if;

  select array_agg(card.venue_id order by card.ordinality) into v_results
  from public.search_izmit_venues_sorted(p_sort=>'RATING') with ordinality as card
  where card.venue_id in (v_popular,v_top,v_empty);
  if v_results is distinct from array[v_top,v_popular,v_empty] then
    raise exception 'Incorrect raw rating order';
  end if;

  select array_agg(card.venue_id order by card.ordinality) into v_results
  from public.search_izmit_venues_sorted(p_sort=>'REVIEW_COUNT') with ordinality as card
  where card.venue_id in (v_popular,v_top,v_empty);
  if v_results is distinct from array[v_popular,v_top,v_empty] then
    raise exception 'Incorrect active review count order';
  end if;

  select array_agg(card.venue_id order by card.ordinality) into v_results
  from public.search_izmit_venues_sorted(
    p_people_count=>20, p_date=>v_starts_at::date,
    p_start_hour=>extract(hour from v_starts_at)::int, p_duration_hours=>1, p_sort=>'PRICE_ASC'
  ) with ordinality as card
  where card.venue_id in (v_popular,v_top,v_empty);
  if v_results is distinct from array[v_empty,v_popular,v_top] then
    raise exception 'Lowest priced unrated venue should lead ascending price';
  end if;

  select array_agg(card.venue_id order by card.ordinality) into v_results
  from public.search_izmit_venues_sorted(
    p_people_count=>20, p_date=>v_starts_at::date,
    p_start_hour=>extract(hour from v_starts_at)::int, p_duration_hours=>1, p_sort=>'PRICE_DESC'
  ) with ordinality as card
  where card.venue_id in (v_popular,v_top,v_empty);
  if v_results is distinct from array[v_top,v_popular,v_empty] then
    raise exception 'Incorrect descending price order';
  end if;

  v_page := public.list_venue_reviews(gen_random_uuid(), v_popular, 1, 79);
  if (v_page #>> '{summary,ratingAverage}')::numeric is distinct from 4.7
     or v_page #>> '{summary,reviewCount}' is distinct from '80'
     or jsonb_array_length(v_page->'items') <> 1
     or v_page #>> '{page,hasMore}' is distinct from 'false'
     or v_page #>> '{items,0,comment}' is not null then
    raise exception 'Public page summary did not include all active ratings';
  end if;
  if exists (
    select 1 from public.search_izmit_venues_sorted() as card
    where card.venue_id=v_empty and (card.review_count<>0 or card.rating_average is not null)
  ) then
    raise exception 'Deleted rating affected the search card';
  end if;

  reset role;
  raise notice 'Passed: adjusted and raw scores, active counts, date/price orders and whole-venue summary';
end;
$ranking$;

rollback;
