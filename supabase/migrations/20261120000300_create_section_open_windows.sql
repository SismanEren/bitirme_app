begin;

create table private.section_open_windows (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references private.sections(id),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  removed_at timestamptz,
  check (isfinite(starts_at) and isfinite(ends_at) and starts_at < ends_at),
  check (date_trunc('hour', starts_at at time zone 'Europe/Istanbul') =
         (starts_at at time zone 'Europe/Istanbul')),
  check (date_trunc('hour', ends_at at time zone 'Europe/Istanbul') =
         (ends_at at time zone 'Europe/Istanbul'))
);

create index section_open_windows_active_section_idx
on private.section_open_windows (section_id) where removed_at is null;

alter table private.section_open_windows enable row level security;
revoke all on table private.section_open_windows from public, anon, authenticated, service_role;

create function private.sections_fitting_people(p_venue_id uuid, p_people_count integer)
returns table (section_id uuid)
language sql
stable
set search_path = ''
as $function$
  select section.id
  from private.sections as section
  where section.venue_id = p_venue_id
    and section.max_people >= p_people_count
    and (section.min_people is null or section.min_people <= p_people_count);
$function$;

revoke all on function private.sections_fitting_people(uuid, integer)
from public, anon, authenticated, service_role;

create or replace function public.list_izmit_venues_by_capacity(p_people_count integer)
returns table (venue_id uuid, name text, description text)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if p_people_count is null or p_people_count <= 0 then
    raise exception using
      errcode = '22023',
      message = 'people_count must be a positive integer';
  end if;

  return query
  select venue.venue_id, venue.name, venue.description
  from public.list_izmit_venues() as venue
  where exists (
    select 1
    from private.sections_fitting_people(venue.venue_id, p_people_count) as section
  )
  order by venue.name, venue.venue_id;
end;
$function$;

-- Start hour and duration describe the event. The extra hour is only coverage.
create function public.list_izmit_venues_by_open_time(
  p_people_count integer,
  p_date date,
  p_start_hour integer,
  p_duration_hours integer
)
returns table (venue_id uuid, name text, description text)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_starts_at timestamptz;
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

  v_required := tstzrange(
    v_starts_at,
    v_starts_at + make_interval(hours => p_duration_hours) + interval '1 hour',
    '[)'
  );

  return query
  select venue.venue_id, venue.name, venue.description
  from public.list_izmit_venues() as venue
  where exists (
    select 1
    from private.sections_fitting_people(venue.venue_id, p_people_count) as section
    join private.section_open_windows as opening on opening.section_id = section.section_id
    where opening.removed_at is null
      and tstzrange(opening.starts_at, opening.ends_at, '[)') && v_required
    group by section.section_id
    having range_agg(tstzrange(opening.starts_at, opening.ends_at, '[)')) @> v_required
  )
  order by venue.name, venue.venue_id;
end;
$function$;

revoke all on function public.list_izmit_venues_by_open_time(integer, date, integer, integer)
from public, anon, authenticated, service_role;

grant execute on function public.list_izmit_venues_by_open_time(integer, date, integer, integer)
to anon, authenticated;

commit;
