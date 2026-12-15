begin;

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
  v_budget_comparison text;
  v_budget_difference bigint;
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

  if v_selection.section_price_kurus < p_min_budget_kurus then
    v_budget_comparison := 'BELOW_MIN';
    v_budget_difference := p_min_budget_kurus - v_selection.section_price_kurus;
  elsif v_selection.section_price_kurus > p_max_budget_kurus then
    v_budget_comparison := 'ABOVE_MAX';
    v_budget_difference := v_selection.section_price_kurus - p_max_budget_kurus;
  elsif p_min_budget_kurus is null and p_max_budget_kurus is null then
    v_budget_comparison := 'NO_BUDGET';
  else
    v_budget_comparison := 'WITHIN';
  end if;

  return query
  select v_selection.section_id, v_selection.section_name, v_selection.start_hour,
         v_selection.section_price_kurus, v_selection.starts_at, v_selection.ends_at,
         v_selection.ends_at + interval '1 hour', v_local_start, v_local_end,
         (v_selection.ends_at + interval '1 hour') at time zone 'Europe/Istanbul',
         p_people_count, v_budget_comparison, v_budget_difference;
end;
$function$;

revoke all on function public.preview_reservation_selection(uuid, uuid, timestamptz, timestamptz, integer, bigint, bigint)
from public, anon, authenticated, service_role;

grant execute on function public.preview_reservation_selection(uuid, uuid, timestamptz, timestamptz, integer, bigint, bigint)
to anon, authenticated;

notify pgrst, 'reload schema';

commit;
