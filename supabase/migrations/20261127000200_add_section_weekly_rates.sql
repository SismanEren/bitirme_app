begin;

create table private.section_weekly_rates (
  section_id uuid not null references private.sections(id),
  weekday integer not null check (weekday between 1 and 7),
  hourly_price_kurus bigint not null check (hourly_price_kurus >= 0),
  primary key (section_id, weekday)
);

alter table private.section_weekly_rates enable row level security;
revoke all on table private.section_weekly_rates from public, anon, authenticated, service_role;

create function private.section_event_price_kurus(
  p_section_id uuid, p_starts_at timestamptz, p_ends_at timestamptz
)
returns bigint
language sql
stable
set search_path = ''
as $function$
  -- The series ends at the last chargeable hour, before the event ends.
  select case when count(rate.hourly_price_kurus) = count(*)
              then sum(rate.hourly_price_kurus)::bigint end
  from generate_series(p_starts_at, p_ends_at - interval '1 hour', interval '1 hour')
       as hour(starts_at)
  left join private.section_weekly_rates as rate
    on rate.section_id = p_section_id
   and rate.weekday = extract(isodow from hour.starts_at at time zone 'Europe/Istanbul');
$function$;

revoke all on function private.section_event_price_kurus(uuid, timestamptz, timestamptz)
from public, anon, authenticated, service_role;

create function private.izmit_open_section_candidates(
  p_people_count integer,
  p_date date,
  p_start_hour integer,
  p_duration_hours integer
)
returns table (
  venue_id uuid, name text, description text, section_id uuid, section_name text,
  starts_at timestamptz, ends_at timestamptz
)
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_starts_at timestamptz;
  v_ends_at timestamptz;
  v_required tstzrange;
begin
  if p_people_count is null or p_people_count <= 0
     or p_date is null or not isfinite(p_date)
     or p_start_hour is null or p_start_hour not between 0 and 23
     or p_duration_hours is null or p_duration_hours <= 0 then
    raise exception using errcode = '22023', message = 'invalid_open_time_filter';
  end if;

  v_starts_at := (p_date + make_interval(hours => p_start_hour))
    at time zone 'Europe/Istanbul';
  if v_starts_at <= statement_timestamp() then
    raise exception using errcode = '22023', message = 'event_start_must_be_future';
  end if;

  v_ends_at := v_starts_at + make_interval(hours => p_duration_hours);
  v_required := tstzrange(v_starts_at, v_ends_at + interval '1 hour', '[)');

  return query
  select venue.venue_id, venue.name, venue.description,
         section.id, section.name, v_starts_at, v_ends_at
  from public.list_izmit_venues() as venue
  cross join lateral (
    select fitting.section_id
    from private.sections_fitting_people(venue.venue_id, p_people_count) as fitting
    join private.section_open_windows as opening on opening.section_id = fitting.section_id
    where opening.removed_at is null
      and tstzrange(opening.starts_at, opening.ends_at, '[)') && v_required
    group by fitting.section_id
    having range_agg(tstzrange(opening.starts_at, opening.ends_at, '[)')) @> v_required
       and private.section_calendar_is_clear(fitting.section_id, v_required)
  ) as eligible
  join private.sections as section on section.id = eligible.section_id;
end;
$function$;


revoke all on function private.izmit_open_section_candidates(integer, date, integer, integer)
from public, anon, authenticated, service_role;

create or replace function public.list_izmit_venues_by_open_time(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer
)
returns table (venue_id uuid, name text, description text)
language sql
stable
security definer
set search_path = ''
as $function$
  select distinct candidate.venue_id, candidate.name, candidate.description
  from private.izmit_open_section_candidates(
    p_people_count, p_date, p_start_hour, p_duration_hours
  ) as candidate
  order by candidate.name, candidate.venue_id;
$function$;

create function public.list_izmit_venues_with_section_price(
  p_people_count integer, p_date date, p_start_hour integer, p_duration_hours integer
)
returns table (
  venue_id uuid, name text, description text, section_name text, section_price_kurus bigint
)
language sql
stable
security definer
set search_path = ''
as $function$
  with priced as materialized (
    select candidate.*,
           private.section_event_price_kurus(
             candidate.section_id, candidate.starts_at, candidate.ends_at
           ) as price_kurus
    from private.izmit_open_section_candidates(
      p_people_count, p_date, p_start_hour, p_duration_hours
    ) as candidate
  ),
  representatives as (
    select distinct on (priced.venue_id) priced.*
    from priced
    order by priced.venue_id, priced.price_kurus nulls last, priced.section_id
  )
  select representative.venue_id, representative.name, representative.description,
         case when representative.price_kurus is not null then representative.section_name end,
         representative.price_kurus
  from representatives as representative
  order by representative.name, representative.venue_id;
$function$;

revoke all on function public.list_izmit_venues_with_section_price(integer, date, integer, integer)
from public, anon, authenticated, service_role;

grant execute on function public.list_izmit_venues_with_section_price(integer, date, integer, integer)
to anon, authenticated;

commit;
