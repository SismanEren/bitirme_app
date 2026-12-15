-- Disposable test state. The phone number and OTP are never stored here.
begin;
create table public.live_phone_binding_probe_state (
  id integer primary key check (id = 1),
  deadline timestamptz not null default (clock_timestamp() + interval '24 hours'),
  owner_user_id uuid references auth.users(id) on delete cascade,
  verification_sid text check (verification_sid ~ '^VE[0-9a-fA-F]{32}$'),
  phase text not null default 'ready'
    check (phase in ('ready', 'sending', 'pending', 'checking', 'writing', 'verified')),
  check ((phase = 'ready') = (owner_user_id is null)),
  check ((phase in ('ready', 'sending')) = (verification_sid is null))
);
alter table public.live_phone_binding_probe_state enable row level security;
revoke all on table public.live_phone_binding_probe_state
  from public, anon, authenticated, service_role;
grant select, update (owner_user_id, verification_sid, phase)
  on table public.live_phone_binding_probe_state to service_role;
insert into public.live_phone_binding_probe_state (id) values (1);
notify pgrst, 'reload schema';
commit;
