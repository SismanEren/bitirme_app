-- Temporary state for the Dashboard SMS probe. No phone number or code is stored.
begin;

create table public.twilio_verify_sms_probe_state (
  id integer primary key check (id = 1),
  send_started boolean not null default false,
  verification_sid text check (verification_sid ~ '^VE[0-9a-fA-F]{32}$'),
  check_started boolean not null default false,
  check (verification_sid is null or send_started),
  check (not check_started or verification_sid is not null)
);

alter table public.twilio_verify_sms_probe_state enable row level security;
revoke all on table public.twilio_verify_sms_probe_state
  from public, anon, authenticated, service_role;
grant select, update (send_started, verification_sid, check_started)
  on table public.twilio_verify_sms_probe_state to service_role;

insert into public.twilio_verify_sms_probe_state (id) values (1);

notify pgrst, 'reload schema';
commit;
