create index reviews_public_venue_order_idx
  on private.reviews (venue_id, created_at desc, id desc) where deleted_at is null;

create function private.read_public_venue_reviews(
  p_request_id uuid, p_venue_id uuid, p_limit integer, p_offset integer
)
returns jsonb
language plpgsql stable security definer
set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_response jsonb;
begin
  if p_request_id is null or p_venue_id is null
     or p_limit is null or p_limit not between 1 and 50
     or p_offset is null or p_offset < 0 then
    raise exception using errcode = '22023', message = 'INVALID_VENUE_REVIEWS_REQUEST';
  end if;

  if not exists (
    select 1 from public.list_izmit_venues() as venue
    where venue.venue_id = p_venue_id
  ) then
    raise exception using errcode = '42501', message = 'VENUE_NOT_PUBLIC';
  end if;

  with stats as (
    select count(*) as review_count, avg(rating) as rating_average
    from private.reviews
    where venue_id = p_venue_id and deleted_at is null
  ), review_page as (
    select id, rating, comment, author_display_name, created_at
    from private.reviews
    where venue_id = p_venue_id and deleted_at is null
    order by created_at desc, id desc
    limit p_limit offset p_offset
  )
  select jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'venueId', p_venue_id,
    'evaluatedAt', statement_timestamp(),
    'summary', jsonb_build_object('reviewCount', stats.review_count, 'ratingAverage', stats.rating_average),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'reviewId', id, 'rating', rating, 'comment', comment,
        'authorDisplayName', author_display_name, 'createdAt', created_at
      ) order by created_at desc, id desc)
      from review_page
    ), '[]'::jsonb),
    'page', jsonb_build_object(
      'limit', p_limit, 'offset', p_offset,
      'hasMore', p_offset::bigint + p_limit < stats.review_count
    )
  ) into v_response
  from stats;

  return v_response;
end;
$function$;

create function public.list_venue_reviews(
  p_request_id uuid, p_venue_id uuid, p_limit integer default 20, p_offset integer default 0
)
returns jsonb
language sql stable security invoker set search_path = ''
return private.read_public_venue_reviews(p_request_id, p_venue_id, p_limit, p_offset);

revoke all on function private.read_public_venue_reviews(uuid, uuid, integer, integer),
  public.list_venue_reviews(uuid, uuid, integer, integer)
from public, anon, authenticated, service_role;
grant execute on function private.read_public_venue_reviews(uuid, uuid, integer, integer),
  public.list_venue_reviews(uuid, uuid, integer, integer)
to anon, authenticated;

notify pgrst, 'reload schema';
