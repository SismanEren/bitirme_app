-- For a fresh, disposable PostgreSQL cluster only. Load before migrations.
begin;
do $$
declare
  role_name text;
begin
  foreach role_name in array array['anon', 'authenticated', 'service_role'] loop
    if not exists (select 1 from pg_roles where rolname = role_name) then
      execute format('create role %I nologin', role_name);
    end if;
  end loop;
end;
$$;
create schema auth;
create table auth.users (id uuid primary key, phone text unique, phone_confirmed_at timestamptz);
create function auth.uid()
returns uuid language sql stable set search_path = ''
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create table auth.reservation_test_stub (anchor_at timestamptz not null);
insert into auth.reservation_test_stub values (date_trunc('hour', clock_timestamp()));
grant usage on schema auth to anon, authenticated, service_role;
commit;
