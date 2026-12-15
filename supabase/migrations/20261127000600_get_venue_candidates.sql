begin;

create or replace function private.izmit_priced_section_candidates(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint, p_venue_id uuid
)
returns table (
  venue_id uuid, name text, description text, section_id uuid, section_name text,
  starts_at timestamptz, ends_at timestamptz, section_price_kurus bigint, start_hour integer
)
language plpgsql
stable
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
    where p_venue_id is null or candidate.venue_id = p_venue_id
  )
  select priced.venue_id, priced.name, priced.description, priced.section_id, priced.section_name,
         priced.starts_at, priced.ends_at, priced.price_kurus, priced.hour
  from priced
  where (p_min_budget_kurus is null or priced.price_kurus >= p_min_budget_kurus)
    and (p_max_budget_kurus is null or priced.price_kurus <= p_max_budget_kurus);
end;
$function$;

revoke all on function private.izmit_priced_section_candidates(integer, date, integer, integer, bigint, bigint, uuid)
from public, anon, authenticated, service_role;

create or replace function public.search_izmit_venue_cards(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint,
  start_hour integer, section_id uuid
)
language sql
stable
security definer
set search_path = ''
as $function$
  with representatives as (
    select distinct on (candidate.venue_id) candidate.*
    from private.izmit_priced_section_candidates(
      p_people_count, p_date, p_start_hour, p_duration_hours, p_min_budget_kurus, p_max_budget_kurus, null
    ) as candidate
    order by candidate.venue_id, candidate.section_price_kurus nulls last, candidate.starts_at, candidate.section_id
  )
  select representative.venue_id, representative.name, representative.description,
         case when representative.section_price_kurus is not null then representative.section_name end,
         representative.section_price_kurus, representative.start_hour,
         case when representative.section_price_kurus is not null then representative.section_id end
  from representatives as representative
  order by representative.name, representative.venue_id;
$function$;

revoke all on function public.search_izmit_venue_cards(integer, date, integer, integer, bigint, bigint)
from public, anon, authenticated, service_role;

grant execute on function public.search_izmit_venue_cards(integer, date, integer, integer, bigint, bigint)
to anon, authenticated;

create or replace function public.search_izmit_venues_at_date(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer,
  p_min_budget_kurus bigint, p_max_budget_kurus bigint
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint,
  start_hour integer
)
language sql
stable
security definer
set search_path = ''
as $function$
  select card.venue_id, card.name, card.description, card.section_name, card.section_price_kurus, card.start_hour
  from public.search_izmit_venue_cards(
    p_people_count, p_date, p_start_hour, p_duration_hours, p_min_budget_kurus, p_max_budget_kurus
  ) as card
  order by card.name, card.venue_id;
$function$;

create or replace function public.get_venue_candidates(
  p_venue_id uuid, p_people_count integer, p_date date, p_start_hour integer,
  p_duration_hours integer, p_min_budget_kurus bigint, p_max_budget_kurus bigint
)
returns table (
  section_id uuid, section_name text, start_hour integer, section_price_kurus bigint,
  starts_at timestamptz, ends_at timestamptz, cleaning_ends_at timestamptz,
  starts_at_local timestamp, ends_at_local timestamp, cleaning_ends_at_local timestamp
)
language sql
stable
security definer
set search_path = ''
as $function$
  select candidate.section_id, candidate.section_name, candidate.start_hour, candidate.section_price_kurus,
         candidate.starts_at, candidate.ends_at, candidate.ends_at + interval '1 hour',
         candidate.starts_at at time zone 'Europe/Istanbul',
         candidate.ends_at at time zone 'Europe/Istanbul',
         (candidate.ends_at + interval '1 hour') at time zone 'Europe/Istanbul'
  from private.izmit_priced_section_candidates(
    p_people_count, p_date, p_start_hour, p_duration_hours, p_min_budget_kurus, p_max_budget_kurus, p_venue_id
  ) as candidate
  where p_venue_id is not null
  order by candidate.section_price_kurus nulls last, candidate.starts_at, candidate.section_id;
$function$;

revoke all on function public.get_venue_candidates(uuid, integer, date, integer, integer, bigint, bigint)
from public, anon, authenticated, service_role;

grant execute on function public.get_venue_candidates(uuid, integer, date, integer, integer, bigint, bigint)
to anon, authenticated;

notify pgrst, 'reload schema';

commit;
