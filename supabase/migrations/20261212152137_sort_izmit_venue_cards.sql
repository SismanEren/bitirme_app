create function private.izmit_catalog_candidates(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint,
  start_hour integer, section_id uuid
)
language plpgsql stable security invoker set search_path = ''
as $function$
begin
  if p_date is not null then
    return query
    select card.venue_id, card.name, card.description, card.section_name,
           card.section_price_kurus, card.start_hour, card.section_id
    from public.search_izmit_venue_cards(
      p_people_count, p_date, p_start_hour, p_duration_hours,
      p_min_budget_kurus, p_max_budget_kurus
    ) as card;
  elsif p_people_count is not null then
    return query
    select venue.venue_id, venue.name, venue.description,
           null::text, null::bigint, null::integer, null::uuid
    from public.list_izmit_venues_by_capacity(p_people_count) as venue;
  else
    return query
    select venue.venue_id, venue.name, venue.description,
           null::text, null::bigint, null::integer, null::uuid
    from public.list_izmit_venues() as venue;
  end if;
end;
$function$;

create function private.read_sorted_izmit_venue_cards(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint, p_sort text
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint,
  start_hour integer, section_id uuid, review_count bigint, rating_average numeric
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if p_sort is null or p_sort not in ('RECOMMENDED', 'PRICE_ASC', 'PRICE_DESC', 'RATING', 'REVIEW_COUNT')
     or (p_date is null and (p_start_hour is not null or p_duration_hours is not null
       or p_min_budget_kurus is not null or p_max_budget_kurus is not null
       or p_sort in ('PRICE_ASC', 'PRICE_DESC'))) then
    raise exception using errcode = '22023', message = 'INVALID_VENUE_SORT_REQUEST';
  end if;

  return query
  with candidates as materialized (
    select card.*
    from private.izmit_catalog_candidates(
      p_people_count, p_date, p_start_hour, p_duration_hours,
      p_min_budget_kurus, p_max_budget_kurus
    ) as card
  ), stats as (
    select review.venue_id, count(*) as active_count,
           avg(review.rating) as average_rating, sum(review.rating) as total_rating
    from private.reviews as review
    join candidates as card on card.venue_id = review.venue_id
    where review.deleted_at is null
    group by review.venue_id
  )
  select card.venue_id, card.name, card.description, card.section_name, card.section_price_kurus,
         card.start_hour, card.section_id, coalesce(stats.active_count, 0), stats.average_rating
  from candidates as card
  left join stats on stats.venue_id = card.venue_id
  order by
    case when p_sort = 'RECOMMENDED'
         then (stats.total_rating::numeric + 30) / (stats.active_count::numeric + 10) end desc nulls last,
    case when p_sort = 'RATING' then stats.average_rating end desc nulls last,
    case when p_sort = 'PRICE_ASC' then card.section_price_kurus end asc nulls last,
    case when p_sort = 'PRICE_DESC' then card.section_price_kurus end desc nulls last,
    coalesce(stats.active_count, 0) desc,
    card.section_price_kurus asc nulls last,
    card.name asc, card.venue_id asc;
end;
$function$;

create function public.search_izmit_venues_sorted(
  p_people_count integer default null, p_date date default null,
  p_start_hour integer default null, p_duration_hours integer default null,
  p_min_budget_kurus bigint default null, p_max_budget_kurus bigint default null,
  p_sort text default 'RECOMMENDED'
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint,
  start_hour integer, section_id uuid, review_count bigint, rating_average numeric
)
language sql stable security invoker set search_path = ''
begin atomic
  select *
  from private.read_sorted_izmit_venue_cards(
    p_people_count, p_date, p_start_hour, p_duration_hours,
    p_min_budget_kurus, p_max_budget_kurus, p_sort
  );
end;

revoke all on function private.izmit_catalog_candidates(integer, date, integer, integer, bigint, bigint),
  private.read_sorted_izmit_venue_cards(integer, date, integer, integer, bigint, bigint, text),
  public.search_izmit_venues_sorted(integer, date, integer, integer, bigint, bigint, text)
from public, anon, authenticated, service_role;
grant execute on function
  private.read_sorted_izmit_venue_cards(integer, date, integer, integer, bigint, bigint, text),
  public.search_izmit_venues_sorted(integer, date, integer, integer, bigint, bigint, text)
to anon, authenticated;

notify pgrst, 'reload schema';
