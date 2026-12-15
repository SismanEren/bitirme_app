begin;

create or replace function public.get_venue_detail(p_venue_id uuid)
returns table (venue_id uuid, name text, description text, sections jsonb)
language sql
stable
security definer
set search_path = ''
as $function$
  select venue.venue_id, venue.name, venue.description,
         coalesce((
           select jsonb_agg(
             jsonb_build_object(
               'section_id', section.id,
               'name', section.name,
               'min_people', section.min_people,
               'max_people', section.max_people
             ) order by section.name, section.id
           )
           from private.sections as section
           where section.venue_id = venue.venue_id
         ), '[]'::jsonb)
  from public.list_izmit_venues() as venue
  where venue.venue_id = p_venue_id;
$function$;

revoke all on function public.get_venue_detail(uuid)
from public, anon, authenticated, service_role;

grant execute on function public.get_venue_detail(uuid)
to anon, authenticated;

notify pgrst, 'reload schema';

commit;
