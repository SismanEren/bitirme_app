begin;

create table private.profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  first_name text check (char_length(first_name) between 1 and 80),
  last_name text check (char_length(last_name) between 1 and 80)
);

alter table private.profiles enable row level security;
revoke all on table private.profiles from public, anon, authenticated, service_role;

create or replace function private.require_profile_user()
returns uuid
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception using errcode = '42501', message = 'profile_sign_in_required';
  end if;
  return v_user_id;
end;
$function$;

revoke all on function private.require_profile_user()
from public, anon, authenticated, service_role;

create or replace function public.ensure_my_profile()
returns void
language sql
security definer
set search_path = ''
as $function$
  insert into private.profiles (user_id)
  values (private.require_profile_user())
  on conflict (user_id) do nothing;
$function$;

create or replace function public.get_my_profile()
returns table (first_name text, last_name text)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := private.require_profile_user();
begin
  return query
  select profile.first_name, profile.last_name
  from private.profiles as profile
  where profile.user_id = v_user_id;
end;
$function$;

create or replace function public.update_my_profile(p_first_name text, p_last_name text)
returns table (first_name text, last_name text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := private.require_profile_user();
  v_first_name text := regexp_replace(p_first_name, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  v_last_name text := regexp_replace(p_last_name, '^[[:space:]]+|[[:space:]]+$', '', 'g');
begin
  if v_first_name is null or char_length(v_first_name) not between 1 and 80
     or v_last_name is null or char_length(v_last_name) not between 1 and 80
     or v_first_name ~ '[[:cntrl:]]' or v_last_name ~ '[[:cntrl:]]' then
    raise exception using errcode = '22023', message = 'invalid_profile_name';
  end if;

  return query
  insert into private.profiles as profile (user_id, first_name, last_name)
  values (v_user_id, v_first_name, v_last_name)
  on conflict (user_id) do update
    set first_name = excluded.first_name, last_name = excluded.last_name
  returning profile.first_name, profile.last_name;
end;
$function$;

revoke all on function public.ensure_my_profile(), public.get_my_profile(),
  public.update_my_profile(text, text) from public, anon, authenticated, service_role;

grant execute on function public.ensure_my_profile(), public.get_my_profile(),
  public.update_my_profile(text, text) to authenticated;

notify pgrst, 'reload schema';

commit;
