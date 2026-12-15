begin;

-- Initial calendar fields. Reservation and calendar writes will use dedicated RPCs.
create table private.reservations (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references private.sections(id),
  source text not null check (source in ('APP', 'EXTERNAL')),
  customer_user_id uuid references auth.users(id),
  status text not null
    check (status in ('CONFIRMED', 'CANCELLED_BY_CUSTOMER', 'CANCELLED_BY_VENUE')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  cleaning_ends_at timestamptz not null,
  unique (section_id, id),
  check ((source = 'APP' and customer_user_id is not null)
      or (source = 'EXTERNAL' and customer_user_id is null)),
  check (source = 'APP' or status <> 'CANCELLED_BY_CUSTOMER'),
  check (isfinite(starts_at) and isfinite(ends_at) and isfinite(cleaning_ends_at)),
  check (ends_at >= starts_at + interval '1 hour'),
  check (cleaning_ends_at = ends_at + interval '1 hour'),
  check (date_trunc('hour', starts_at at time zone 'Europe/Istanbul') =
         (starts_at at time zone 'Europe/Istanbul')),
  check (date_trunc('hour', ends_at at time zone 'Europe/Istanbul') =
         (ends_at at time zone 'Europe/Istanbul'))
);

create index reservations_confirmed_section_start_idx
on private.reservations (section_id, starts_at) where status = 'CONFIRMED';

alter table private.reservations enable row level security;
revoke all on table private.reservations from public, anon, authenticated, service_role;

create table private.calendar_blocks (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references private.sections(id),
  reason_type text not null check (reason_type in ('MANUAL', 'VENUE_CANCELLATION')),
  source_reservation_id uuid,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  removed_at timestamptz,
  foreign key (section_id, source_reservation_id)
    references private.reservations(section_id, id),
  check ((reason_type = 'MANUAL' and source_reservation_id is null)
      or (reason_type = 'VENUE_CANCELLATION' and source_reservation_id is not null)),
  check (isfinite(starts_at) and isfinite(ends_at) and starts_at < ends_at),
  check (date_trunc('hour', starts_at at time zone 'Europe/Istanbul') =
         (starts_at at time zone 'Europe/Istanbul')),
  check (date_trunc('hour', ends_at at time zone 'Europe/Istanbul') =
         (ends_at at time zone 'Europe/Istanbul'))
);

create index calendar_blocks_active_section_start_idx
on private.calendar_blocks (section_id, starts_at) where removed_at is null;

alter table private.calendar_blocks enable row level security;
revoke all on table private.calendar_blocks from public, anon, authenticated, service_role;

create function private.section_calendar_is_clear(p_section_id uuid, p_required tstzrange)
returns boolean
language sql
stable
set search_path = ''
as $function$
  -- Strict inequalities implement half-open ranges. Touching endpoints are allowed.
  select not exists (
    select 1
    from private.reservations as reservation
    where reservation.section_id = p_section_id
      and reservation.status = 'CONFIRMED'
      and reservation.starts_at < upper(p_required)
      and reservation.cleaning_ends_at > lower(p_required)
  ) and not exists (
    select 1
    from private.calendar_blocks as block
    where block.section_id = p_section_id
      and block.removed_at is null
      and block.starts_at < upper(p_required)
      and block.ends_at > lower(p_required)
  );
$function$;

revoke all on function private.section_calendar_is_clear(uuid, tstzrange)
from public, anon, authenticated, service_role;

create or replace function public.list_izmit_venues_by_open_time(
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
       and private.section_calendar_is_clear(section.section_id, v_required)
  )
  order by venue.name, venue.venue_id;
end;
$function$;

commit;
