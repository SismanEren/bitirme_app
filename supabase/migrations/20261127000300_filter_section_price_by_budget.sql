begin;

create function public.list_izmit_venues_with_section_price(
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
  if p_min_budget_kurus < 0 or p_max_budget_kurus < 0
     or p_min_budget_kurus > p_max_budget_kurus then
    raise exception using errcode = '22023', message = 'invalid_budget_range';
  end if;

  return query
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
    where (p_min_budget_kurus is null or priced.price_kurus >= p_min_budget_kurus)
      and (p_max_budget_kurus is null or priced.price_kurus <= p_max_budget_kurus)
    order by priced.venue_id, priced.price_kurus nulls last, priced.section_id
  )
  select representative.venue_id, representative.name, representative.description,
         case when representative.price_kurus is not null then representative.section_name end,
         representative.price_kurus
  from representatives as representative
  order by representative.name, representative.venue_id;
end;
$function$;

revoke all on function public.list_izmit_venues_with_section_price(integer, date, integer, integer, bigint, bigint)
from public, anon, authenticated, service_role;

grant execute on function public.list_izmit_venues_with_section_price(integer, date, integer, integer, bigint, bigint)
to anon, authenticated;

create or replace function public.list_izmit_venues_with_section_price(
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
  select price.venue_id, price.name, price.description, price.section_name, price.section_price_kurus
  from public.list_izmit_venues_with_section_price(
    p_people_count, p_date, p_start_hour, p_duration_hours, null::bigint, null::bigint
  ) as price
  order by price.name, price.venue_id;
$function$;

notify pgrst, 'reload schema';

commit;
