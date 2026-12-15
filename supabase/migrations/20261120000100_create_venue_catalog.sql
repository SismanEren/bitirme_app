begin;

create schema if not exists private;

create table private.venues (
  id uuid primary key default gen_random_uuid(),
  name text not null check (btrim(name) <> ''),
  description text not null check (btrim(description) <> ''),
  district text not null check (btrim(district) <> ''),
  is_published boolean not null default false
);

alter table private.venues enable row level security;
revoke all on table private.venues from public, anon, authenticated, service_role;

-- The public catalogue only returns fields a visitor can see.
create function public.list_izmit_venues()
returns table (venue_id uuid, name text, description text)
language sql
stable
security definer
set search_path = ''
as $function$
  select venue.id, venue.name, venue.description
  from private.venues as venue
  where venue.district = 'IZMIT' and venue.is_published
  order by venue.name, venue.id;
$function$;

revoke all on function public.list_izmit_venues()
from public, anon, authenticated, service_role;

grant execute on function public.list_izmit_venues() to anon, authenticated;

commit;
