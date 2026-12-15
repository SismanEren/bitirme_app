begin;

create or replace function public.search_izmit_venues_at_date(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint,
  start_hour integer
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if p_min_budget_kurus < 0 or p_max_budget_kurus < 0
     or p_min_budget_kurus > p_max_budget_kurus then
    raise exception using errcode = '22023', message = 'invalid_budget_range';
  end if;

  if p_people_count is null or p_people_count <= 0
     or p_date is null or not isfinite(p_date)
     or p_start_hour not between 0 and 23
     or p_duration_hours is null or p_duration_hours <= 0 then
    raise exception using errcode = '22023', message = 'invalid_open_time_filter';
  end if;

  return query
  with candidate_hours as materialized (
    select time_of_day.hour
    from generate_series(coalesce(p_start_hour, 0), coalesce(p_start_hour, 23)) as time_of_day(hour)
    where p_start_hour is not null
       or ((p_date + make_interval(hours => time_of_day.hour)) at time zone 'Europe/Istanbul')
          > statement_timestamp()
  ),
  priced as materialized (
    select candidate.*, candidate_hours.hour,
           private.section_event_price_kurus(
             candidate.section_id, candidate.starts_at, candidate.ends_at
           ) as price_kurus
    from candidate_hours
    cross join lateral private.izmit_open_section_candidates(
      p_people_count, p_date, candidate_hours.hour, p_duration_hours
    ) as candidate
  ),
  representatives as (
    select distinct on (priced.venue_id) priced.*
    from priced
    where (p_min_budget_kurus is null or priced.price_kurus >= p_min_budget_kurus)
      and (p_max_budget_kurus is null or priced.price_kurus <= p_max_budget_kurus)
    order by priced.venue_id, priced.price_kurus nulls last, priced.starts_at, priced.section_id
  )
  select representative.venue_id, representative.name, representative.description,
         case when representative.price_kurus is not null then representative.section_name end,
         representative.price_kurus, representative.hour
  from representatives as representative
  order by representative.name, representative.venue_id;
end;
$function$;

revoke all on function public.search_izmit_venues_at_date(integer, date, integer, integer, bigint, bigint)
from public, anon, authenticated, service_role;

grant execute on function public.search_izmit_venues_at_date(integer, date, integer, integer, bigint, bigint)
to anon, authenticated;

create or replace function public.list_izmit_venues_with_section_price(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if p_start_hour is null then
    raise exception using errcode = '22023', message = 'invalid_open_time_filter';
  end if;

  return query
  select price.venue_id, price.name, price.description, price.section_name, price.section_price_kurus
  from public.search_izmit_venues_at_date(
    p_people_count, p_date, p_start_hour, p_duration_hours, p_min_budget_kurus, p_max_budget_kurus
  ) as price
  order by price.name, price.venue_id;
end;
$function$;

notify pgrst, 'reload schema';

commit;
