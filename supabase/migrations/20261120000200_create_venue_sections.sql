begin;

create table private.sections (
  id uuid primary key default gen_random_uuid(),
  venue_id uuid not null references private.venues(id),
  name text not null check (btrim(name) <> ''),
  min_people integer,
  max_people integer not null check (max_people > 0),
  check (min_people between 1 and max_people)
);

create index sections_venue_id_idx on private.sections (venue_id);

alter table private.sections enable row level security;
revoke all on table private.sections from public, anon, authenticated, service_role;

create function public.list_izmit_venues_by_capacity(p_people_count integer)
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
    from private.sections as section
    where section.venue_id = venue.venue_id
      and section.max_people >= p_people_count
      and (section.min_people is null or section.min_people <= p_people_count)
  )
  order by venue.name, venue.venue_id;
end;
$function$;

revoke all on function public.list_izmit_venues_by_capacity(integer)
from public, anon, authenticated, service_role;

grant execute on function public.list_izmit_venues_by_capacity(integer)
to anon, authenticated;

commit;
