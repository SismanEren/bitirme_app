begin;

alter table private.venues
  add column offers_food_service boolean not null default false;

create table private.meal_packages (
  id uuid primary key default gen_random_uuid(),
  venue_id uuid not null references private.venues(id),
  name text not null check (btrim(name) <> ''),
  description text not null check (btrim(description) <> ''),
  unit_price_kurus bigint not null check (unit_price_kurus >= 0),
  minimum_lead_minutes integer not null default 0 check (minimum_lead_minutes >= 0),
  is_offered boolean not null default false
);

create index meal_packages_venue_id_idx on private.meal_packages(venue_id);
alter table private.meal_packages enable row level security;
revoke all on table private.meal_packages from public, anon, authenticated, service_role;

create or replace function private.compare_venue_budget(
  p_total_kurus bigint, p_min_budget_kurus bigint, p_max_budget_kurus bigint
)
returns table (budget_comparison text, budget_difference_kurus bigint)
language sql
immutable
set search_path = ''
as $function$
  select case
           when p_total_kurus < p_min_budget_kurus then 'BELOW_MIN'
           when p_total_kurus > p_max_budget_kurus then 'ABOVE_MAX'
           when p_min_budget_kurus is null and p_max_budget_kurus is null then 'NO_BUDGET'
           else 'WITHIN'
         end,
         case
           when p_total_kurus < p_min_budget_kurus then p_min_budget_kurus - p_total_kurus
           when p_total_kurus > p_max_budget_kurus then p_total_kurus - p_max_budget_kurus
         end;
$function$;

revoke all on function private.compare_venue_budget(bigint, bigint, bigint)
from public, anon, authenticated, service_role;

create or replace function public.preview_reservation_selection(
  p_venue_id uuid, p_section_id uuid, p_starts_at timestamptz, p_ends_at timestamptz,
  p_people_count integer, p_min_budget_kurus bigint, p_max_budget_kurus bigint
)
returns table (
  section_id uuid, section_name text, start_hour integer, section_price_kurus bigint,
  starts_at timestamptz, ends_at timestamptz, cleaning_ends_at timestamptz,
  starts_at_local timestamp, ends_at_local timestamp, cleaning_ends_at_local timestamp,
  people_count integer, budget_comparison text, budget_difference_kurus bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_local_start timestamp;
  v_local_end timestamp;
  v_duration_hours numeric;
  v_selection record;
begin
  if p_venue_id is null or p_section_id is null
     or p_people_count is null or p_people_count <= 0
     or p_starts_at is null or not isfinite(p_starts_at)
     or p_ends_at is null or not isfinite(p_ends_at) then
    raise exception using errcode = '22023', message = 'invalid_selection';
  end if;

  if p_min_budget_kurus < 0 or p_max_budget_kurus < 0
     or p_min_budget_kurus > p_max_budget_kurus then
    raise exception using errcode = '22023', message = 'invalid_budget_range';
  end if;

  v_local_start := p_starts_at at time zone 'Europe/Istanbul';
  v_local_end := p_ends_at at time zone 'Europe/Istanbul';
  v_duration_hours := extract(epoch from p_ends_at - p_starts_at) / 3600;
  if v_local_start <> date_trunc('hour', v_local_start)
     or v_local_end <> date_trunc('hour', v_local_end)
     or v_duration_hours not between 1 and 2147483647
     or v_duration_hours <> trunc(v_duration_hours) then
    raise exception using errcode = '22023', message = 'invalid_selection';
  end if;

  if p_starts_at <= statement_timestamp() then
    raise exception using errcode = 'P0001', message = 'selection_not_available';
  end if;

  -- The search budget is supplied for comparison only after the selection
  -- has been checked by the same availability and pricing functions.
  select candidate.* into v_selection
  from private.izmit_priced_section_candidates(
    p_people_count, v_local_start::date, extract(hour from v_local_start)::integer,
    v_duration_hours::integer, null, null, p_venue_id
  ) as candidate
  where candidate.section_id = p_section_id
    and candidate.starts_at = p_starts_at
    and candidate.ends_at = p_ends_at;

  if not found then
    raise exception using errcode = 'P0001', message = 'selection_not_available';
  end if;

  if v_selection.section_price_kurus is null then
    raise exception using errcode = 'P0001', message = 'selection_price_missing';
  end if;

  return query
  select v_selection.section_id, v_selection.section_name, v_selection.start_hour,
         v_selection.section_price_kurus, v_selection.starts_at, v_selection.ends_at,
         v_selection.ends_at + interval '1 hour', v_local_start, v_local_end,
         (v_selection.ends_at + interval '1 hour') at time zone 'Europe/Istanbul',
         p_people_count, comparison.budget_comparison, comparison.budget_difference_kurus
  from private.compare_venue_budget(
    v_selection.section_price_kurus, p_min_budget_kurus, p_max_budget_kurus
  ) as comparison;
end;
$function$;

create or replace function public.preview_reservation_selection(
  p_venue_id uuid, p_section_id uuid, p_starts_at timestamptz, p_ends_at timestamptz,
  p_people_count integer, p_min_budget_kurus bigint, p_max_budget_kurus bigint,
  p_meal_package_id uuid
)
returns table (
  section_id uuid, section_name text, start_hour integer, section_price_kurus bigint,
  starts_at timestamptz, ends_at timestamptz, cleaning_ends_at timestamptz,
  starts_at_local timestamp, ends_at_local timestamp, cleaning_ends_at_local timestamp,
  people_count integer, budget_comparison text, budget_difference_kurus bigint,
  meal_packages jsonb, meal_unit_price_kurus bigint, meal_price_kurus bigint, total_kurus bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_section record;
  v_packages jsonb;
  v_unit_price bigint;
  v_meal_price numeric;
  v_total numeric;
begin
  select selection.* into strict v_section
  from public.preview_reservation_selection(
    p_venue_id, p_section_id, p_starts_at, p_ends_at,
    p_people_count, p_min_budget_kurus, p_max_budget_kurus
  ) as selection;

  select coalesce(jsonb_agg(
           jsonb_build_object(
             'id', package.id,
             'name', package.name,
             'description', package.description,
             'unit_price_kurus', package.unit_price_kurus
           ) order by package.name, package.id
         ), '[]'::jsonb),
         max(package.unit_price_kurus) filter (where package.id = p_meal_package_id)
    into v_packages, v_unit_price
  from private.meal_packages as package
  join private.venues as venue on venue.id = package.venue_id
  where package.venue_id = p_venue_id
    and venue.offers_food_service
    and package.is_offered
    and p_starts_at >= statement_timestamp() + make_interval(mins => package.minimum_lead_minutes);

  if p_meal_package_id is not null and v_unit_price is null then
    raise exception using errcode = 'P0001', message = 'meal_package_not_available';
  end if;

  v_meal_price := v_unit_price::numeric * p_people_count;
  v_total := v_section.section_price_kurus + coalesce(v_meal_price, 0);
  if v_total > 9223372036854775807 then
    raise exception using errcode = '22003', message = 'selection_price_out_of_range';
  end if;

  return query
  select v_section.section_id, v_section.section_name, v_section.start_hour,
         v_section.section_price_kurus, v_section.starts_at, v_section.ends_at, v_section.cleaning_ends_at,
         v_section.starts_at_local, v_section.ends_at_local, v_section.cleaning_ends_at_local,
         v_section.people_count, comparison.budget_comparison, comparison.budget_difference_kurus,
         v_packages, v_unit_price, v_meal_price::bigint, v_total::bigint
  from private.compare_venue_budget(
    v_total::bigint, p_min_budget_kurus, p_max_budget_kurus
  ) as comparison;
end;
$function$;

revoke all on function public.preview_reservation_selection(uuid, uuid, timestamptz, timestamptz, integer, bigint, bigint, uuid)
from public, anon, authenticated, service_role;

grant execute on function public.preview_reservation_selection(uuid, uuid, timestamptz, timestamptz, integer, bigint, bigint, uuid)
to anon, authenticated;

notify pgrst, 'reload schema';

commit;
