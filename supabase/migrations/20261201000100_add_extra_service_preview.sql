begin;

create table private.venue_extra_services (
  id uuid primary key default gen_random_uuid(),
  venue_id uuid not null references private.venues(id),
  service_type text not null check (service_type in ('DECORATION', 'PHOTOGRAPHY')),
  name text not null check (btrim(name) <> ''),
  description text not null check (btrim(description) <> ''),
  price_kurus bigint not null check (price_kurus >= 0),
  minimum_lead_minutes integer not null default 0 check (minimum_lead_minutes >= 0),
  is_offered boolean not null default false,
  unique (venue_id, service_type)
);

alter table private.venue_extra_services enable row level security;
revoke all on table private.venue_extra_services from public, anon, authenticated, service_role;

create or replace function public.preview_reservation_selection(
  p_venue_id uuid, p_section_id uuid, p_starts_at timestamptz, p_ends_at timestamptz,
  p_people_count integer, p_min_budget_kurus bigint, p_max_budget_kurus bigint,
  p_meal_package_id uuid, p_extra_service_ids uuid[]
)
returns table (
  section_id uuid, section_name text, start_hour integer, section_price_kurus bigint,
  starts_at timestamptz, ends_at timestamptz, cleaning_ends_at timestamptz,
  starts_at_local timestamp, ends_at_local timestamp, cleaning_ends_at_local timestamp,
  people_count integer, budget_comparison text, budget_difference_kurus bigint,
  meal_packages jsonb, meal_unit_price_kurus bigint, meal_price_kurus bigint, total_kurus bigint,
  extra_services jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_preview record;
  v_services jsonb;
  v_selected_count bigint;
  v_extra_price numeric;
  v_total numeric;
begin
  if p_extra_service_ids is null
     or cardinality(p_extra_service_ids) > 2
     or cardinality(p_extra_service_ids) <> (
       select count(distinct selected.id) from unnest(p_extra_service_ids) as selected(id)
     ) then
    raise exception using errcode = '22023', message = 'invalid_extra_services';
  end if;

  select preview.* into strict v_preview
  from public.preview_reservation_selection(
    p_venue_id, p_section_id, p_starts_at, p_ends_at,
    p_people_count, p_min_budget_kurus, p_max_budget_kurus, p_meal_package_id
  ) as preview;

  select coalesce(jsonb_agg(
           jsonb_build_object(
             'id', service.id,
             'name', service.name,
             'description', service.description,
             'price_kurus', service.price_kurus
           ) order by service.service_type, service.id
         ), '[]'::jsonb),
         count(*) filter (where service.id = any(p_extra_service_ids)),
         coalesce(sum(service.price_kurus) filter (where service.id = any(p_extra_service_ids)), 0)
  into v_services, v_selected_count, v_extra_price
  from private.venue_extra_services as service
  where service.venue_id = p_venue_id
    and service.is_offered
    and p_starts_at >= statement_timestamp() + make_interval(mins => service.minimum_lead_minutes);

  if v_selected_count <> cardinality(p_extra_service_ids) then
    raise exception using errcode = 'P0001', message = 'extra_service_not_available';
  end if;

  v_total := v_preview.total_kurus + v_extra_price;
  if v_total > 9223372036854775807 then
    raise exception using errcode = '22003', message = 'selection_price_out_of_range';
  end if;

  return query
  select v_preview.section_id, v_preview.section_name, v_preview.start_hour,
         v_preview.section_price_kurus, v_preview.starts_at, v_preview.ends_at, v_preview.cleaning_ends_at,
         v_preview.starts_at_local, v_preview.ends_at_local, v_preview.cleaning_ends_at_local,
         v_preview.people_count, comparison.budget_comparison, comparison.budget_difference_kurus,
         v_preview.meal_packages, v_preview.meal_unit_price_kurus, v_preview.meal_price_kurus, v_total::bigint,
         v_services
  from private.compare_venue_budget(
    v_total::bigint, p_min_budget_kurus, p_max_budget_kurus
  ) as comparison;
end;
$function$;

revoke all on function public.preview_reservation_selection(uuid, uuid, timestamptz, timestamptz, integer, bigint, bigint, uuid, uuid[])
from public, anon, authenticated, service_role;

grant execute on function public.preview_reservation_selection(uuid, uuid, timestamptz, timestamptz, integer, bigint, bigint, uuid, uuid[])
to anon, authenticated;

notify pgrst, 'reload schema';

commit;
