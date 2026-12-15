create function private.valid_venue_search_services(p_wanted text[])
returns boolean
language sql immutable security invoker set search_path = ''
return p_wanted is not null and cardinality(p_wanted) <= 3
  and p_wanted <@ array['FOOD_SERVICE', 'DECORATION', 'PHOTOGRAPHY']::text[]
  and cardinality(p_wanted) = (select count(distinct service) from unnest(p_wanted) as service);

create function private.izmit_service_section_candidates(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint, p_wanted text[], p_venue_id uuid
)
returns table (
  venue_id uuid, name text, description text, section_id uuid, section_name text,
  starts_at timestamptz, ends_at timestamptz, section_price_kurus bigint, start_hour integer,
  preview_total_kurus bigint, missing_services text[]
)
language plpgsql stable security invoker set search_path = ''
as $function$
begin
  if not private.valid_venue_search_services(p_wanted) or cardinality(p_wanted) = 0 then
    raise exception using errcode = '22023', message = 'INVALID_SEARCH_SERVICES';
  end if;
  if p_min_budget_kurus < 0 or p_max_budget_kurus < 0
     or p_min_budget_kurus > p_max_budget_kurus then
    raise exception using errcode = '22023', message = 'invalid_budget_range';
  end if;

  return query
  with evaluated as (
    select candidate.*,
           candidate.section_price_kurus::numeric
             + coalesce(decoration.price_kurus, 0) + coalesce(photography.price_kurus, 0) as estimated,
           array_remove(array[
             case when 'DECORATION' = any(p_wanted) and decoration.id is null then 'DECORATION' end,
             case when 'PHOTOGRAPHY' = any(p_wanted) and photography.id is null then 'PHOTOGRAPHY' end
           ]::text[], null) as missing
    from private.izmit_priced_section_candidates(
      p_people_count, p_date, p_start_hour, p_duration_hours, null, null, p_venue_id
    ) as candidate
    join private.venues as venue on venue.id = candidate.venue_id
    left join private.venue_extra_services as decoration
      on 'DECORATION' = any(p_wanted)
      and decoration.venue_id = candidate.venue_id
      and decoration.service_type = 'DECORATION' and decoration.is_offered
      and candidate.starts_at >= statement_timestamp() + make_interval(mins=>decoration.minimum_lead_minutes)
    left join private.venue_extra_services as photography
      on 'PHOTOGRAPHY' = any(p_wanted)
      and photography.venue_id = candidate.venue_id
      and photography.service_type = 'PHOTOGRAPHY' and photography.is_offered
      and candidate.starts_at >= statement_timestamp() + make_interval(mins=>photography.minimum_lead_minutes)
    where not ('FOOD_SERVICE' = any(p_wanted)) or venue.offers_food_service
  ), with_total as (
    select evaluated.*,
           case when estimated <= 9223372036854775807 then estimated::bigint end as total
    from evaluated
    where cardinality(evaluated.missing) < cardinality(p_wanted)
  )
  select result.venue_id, result.name, result.description, result.section_id, result.section_name,
         result.starts_at, result.ends_at, result.section_price_kurus, result.start_hour,
         result.total, result.missing
  from with_total as result
  where (p_min_budget_kurus is null or result.total >= p_min_budget_kurus)
    and (p_max_budget_kurus is null or result.total <= p_max_budget_kurus);
end;
$function$;

create function private.read_izmit_search_with_services(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint, p_sort text, p_wanted text[]
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint,
  start_hour integer, section_id uuid, review_count bigint, rating_average numeric,
  preview_total_kurus bigint, missing_services text[]
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not private.valid_venue_search_services(p_wanted) then
    raise exception using errcode = '22023', message = 'INVALID_SEARCH_SERVICES';
  end if;
  if cardinality(p_wanted) = 0 then
    return query
    select card.*, card.section_price_kurus, '{}'::text[]
    from private.read_sorted_izmit_venue_cards(
      p_people_count, p_date, p_start_hour, p_duration_hours,
      p_min_budget_kurus, p_max_budget_kurus, p_sort
    ) as card;
    return;
  end if;
  if p_date is null or p_sort is null
     or p_sort not in ('RECOMMENDED','PRICE_ASC','PRICE_DESC','RATING','REVIEW_COUNT') then
    raise exception using errcode = '22023', message = 'INVALID_VENUE_SORT_REQUEST';
  end if;

  return query
  with representatives as materialized (
    select distinct on (candidate.venue_id) candidate.*
    from private.izmit_service_section_candidates(
      p_people_count, p_date, p_start_hour, p_duration_hours,
      p_min_budget_kurus, p_max_budget_kurus, p_wanted, null
    ) as candidate
    order by candidate.venue_id, (cardinality(candidate.missing_services) > 0),
             candidate.preview_total_kurus nulls last, candidate.starts_at, candidate.section_id
  ), stats as (
    select review.venue_id, count(*) as active_count,
           avg(review.rating) as average_rating, sum(review.rating) as total_rating
    from private.reviews as review
    join representatives as card on card.venue_id = review.venue_id
    where review.deleted_at is null
    group by review.venue_id
  )
  select card.venue_id, card.name, card.description, card.section_name, card.section_price_kurus,
         card.start_hour, card.section_id, coalesce(stats.active_count, 0), stats.average_rating,
         card.preview_total_kurus, card.missing_services
  from representatives as card
  left join stats on stats.venue_id = card.venue_id
  order by
    (cardinality(card.missing_services) > 0),
    case when p_sort = 'RECOMMENDED'
         then (stats.total_rating::numeric + 30) / (stats.active_count::numeric + 10) end desc nulls last,
    case when p_sort = 'RATING' then stats.average_rating end desc nulls last,
    case when p_sort = 'PRICE_ASC' then card.preview_total_kurus end asc nulls last,
    case when p_sort = 'PRICE_DESC' then card.preview_total_kurus end desc nulls last,
    coalesce(stats.active_count, 0) desc,
    card.preview_total_kurus asc nulls last,
    card.name asc, card.venue_id asc;
end;
$function$;

create function private.read_venue_service_options(
  p_venue_id uuid, p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint, p_wanted text[]
)
returns table (
  section_id uuid, section_name text, start_hour integer, section_price_kurus bigint,
  starts_at timestamptz, ends_at timestamptz, cleaning_ends_at timestamptz,
  starts_at_local timestamp, ends_at_local timestamp, cleaning_ends_at_local timestamp,
  preview_total_kurus bigint, missing_services text[]
)
language sql stable security definer set search_path = ''
as $function$
  select candidate.section_id, candidate.section_name, candidate.start_hour, candidate.section_price_kurus,
         candidate.starts_at, candidate.ends_at, candidate.ends_at + interval '1 hour',
         candidate.starts_at at time zone 'Europe/Istanbul',
         candidate.ends_at at time zone 'Europe/Istanbul',
         (candidate.ends_at + interval '1 hour') at time zone 'Europe/Istanbul',
         candidate.preview_total_kurus, candidate.missing_services
  from private.izmit_service_section_candidates(
    p_people_count, p_date, p_start_hour, p_duration_hours,
    p_min_budget_kurus, p_max_budget_kurus, p_wanted, p_venue_id
  ) as candidate
  where p_venue_id is not null
  order by (cardinality(candidate.missing_services) > 0),
           candidate.preview_total_kurus nulls last, candidate.starts_at, candidate.section_id;
$function$;

create function public.search_izmit_venues_with_services(
  p_people_count integer default null, p_date date default null,
  p_start_hour integer default null, p_duration_hours integer default null,
  p_min_budget_kurus bigint default null, p_max_budget_kurus bigint default null,
  p_sort text default 'RECOMMENDED', p_wanted text[] default '{}'
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint,
  start_hour integer, section_id uuid, review_count bigint, rating_average numeric,
  preview_total_kurus bigint, missing_services text[]
)
language sql stable security invoker set search_path = ''
begin atomic
  select *
  from private.read_izmit_search_with_services(
    p_people_count, p_date, p_start_hour, p_duration_hours,
    p_min_budget_kurus, p_max_budget_kurus, p_sort, p_wanted
  );
end;

create function public.get_venue_service_candidates(
  p_venue_id uuid, p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint, p_wanted text[]
)
returns table (
  section_id uuid, section_name text, start_hour integer, section_price_kurus bigint,
  starts_at timestamptz, ends_at timestamptz, cleaning_ends_at timestamptz,
  starts_at_local timestamp, ends_at_local timestamp, cleaning_ends_at_local timestamp,
  preview_total_kurus bigint, missing_services text[]
)
language sql stable security invoker set search_path = ''
begin atomic
  select *
  from private.read_venue_service_options(
    p_venue_id, p_people_count, p_date, p_start_hour, p_duration_hours,
    p_min_budget_kurus, p_max_budget_kurus, p_wanted
  );
end;

revoke all on function private.valid_venue_search_services(text[]),
  private.izmit_service_section_candidates(integer, date, integer, integer, bigint, bigint, text[], uuid),
  private.read_izmit_search_with_services(integer, date, integer, integer, bigint, bigint, text, text[]),
  private.read_venue_service_options(uuid, integer, date, integer, integer, bigint, bigint, text[]),
  public.search_izmit_venues_with_services(integer, date, integer, integer, bigint, bigint, text, text[]),
  public.get_venue_service_candidates(uuid, integer, date, integer, integer, bigint, bigint, text[])
from public, anon, authenticated, service_role;
grant execute on function
  private.read_izmit_search_with_services(integer, date, integer, integer, bigint, bigint, text, text[]),
  private.read_venue_service_options(uuid, integer, date, integer, integer, bigint, bigint, text[]),
  public.search_izmit_venues_with_services(integer, date, integer, integer, bigint, bigint, text, text[]),
  public.get_venue_service_candidates(uuid, integer, date, integer, integer, bigint, bigint, text[])
to anon, authenticated;

notify pgrst, 'reload schema';
