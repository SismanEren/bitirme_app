#!/usr/bin/env bash
# Uses several independent connections to a disposable PostgreSQL fixture.
set -euo pipefail

sql() {
  psql -XqAt -v ON_ERROR_STOP=1 "$@"
}

assert_equal() {
  local expected=$1 actual=$2 description=$3
  if [[ $actual != "$expected" ]]; then
    printf 'Failed: %s (expected %s, got %s)\n' "$description" "$expected" "$actual" >&2
    return 1
  fi
  printf 'Passed: %s\n' "$description"
}

assert_equal t "$(sql -c "select to_regclass('auth.reservation_test_stub') is not null")" 'isolated local fixture'
work=$(mktemp -d)
export BITIRME_RELEASE_GATE="$work/release"
force_failure_active=false
cleanup() {
  touch "$BITIRME_RELEASE_GATE"
  wait || true
  if [[ $force_failure_active == true ]]; then
    sql -c 'drop trigger if exists reservation_test_force_failure on private.operation_receipts;
      drop function if exists auth.reservation_test_force_failure()' || true
  fi
  rm -f -- "$work"/first.log "$work"/second.log "$work"/release "$work"/failure.log
  rmdir -- "$work"
}
trap cleanup EXIT

customer_a=b1000000-0000-4000-8000-000000000001
customer_b=b1000000-0000-4000-8000-000000000002
section_id=b3000000-0000-4000-8000-000000000001
anchor=$(sql -c 'select anchor_at from auth.reservation_test_stub')

prepare() {
  sql -v actor="$1" -v event_offset="$2" -v section="$section_id" -v anchor="$anchor" <<'SQL'
begin;
set local role authenticated;
set local request.jwt.claim.sub = :'actor';
select public.prepare_reservation_quote(
  gen_random_uuid(), :'section', :'anchor'::timestamptz + :'event_offset'::interval,
  :'anchor'::timestamptz + :'event_offset'::interval + interval '1 hour', 20, null, '{}'
)->>'quoteId';
commit;
SQL
}

confirm() {
  sql -v actor="$1" -v request="$2" -v quote="$3" -v hold="${4:-false}" <<'SQL'
begin;
set local role authenticated;
set local request.jwt.claim.sub = :'actor';
select coalesce(result#>>'{operation,reasonCode}', result#>>'{operation,outcome}', result->>'resultState')
from public.confirm_reservation(:'request','CONFIRM_RESERVATION',:'quote',true,false) as result;
\if :hold
\echo FIRST_READY
\! timeout 8s sh -c 'until [ -e "$BITIRME_RELEASE_GATE" ]; do sleep 0.02; done'
\endif
commit;
SQL
}

first_confirmation() {
  rm -f -- "$BITIRME_RELEASE_GATE"
  confirm "$1" "$2" "$3" true > "$work/first.log" 2>&1 &
  first_pid=$!
  wait_for_first
}

wait_for_first() {
  for ((attempt = 0; attempt < 100; attempt++)); do
    if grep -qx FIRST_READY "$work/first.log"; then return; fi
    if ! kill -0 "$first_pid" 2>/dev/null; then break; fi
    sleep 0.02
  done
  cat "$work/first.log" >&2
  return 1
}

release_first() {
  touch "$BITIRME_RELEASE_GATE"
  wait "$first_pid"
  assert_equal "${1:-SUCCEEDED}" "$(head -n 1 "$work/first.log")" 'first transaction completed'
}

wait_for_second_lock() {
  for ((attempt = 0; attempt < 80; attempt++)); do
    if [[ $(sql -c "select exists(select 1 from pg_stat_activity
      where application_name='bitirme-second-confirmation' and wait_event_type='Lock')") == t ]]; then
      return
    fi
    if ! kill -0 "$second_pid" 2>/dev/null; then break; fi
    sleep 0.01
  done
  cat "$work/second.log" >&2
  printf 'Second connection did not wait at the venue lock.\n' >&2
  return 1
}

req_same=b6100000-0000-4000-8000-000000000001
quote_same=$(prepare "$customer_a" '3 days')
first_confirmation "$customer_a" "$req_same" "$quote_same"
assert_equal NOT_YET_KNOWN "$(confirm "$customer_a" "$req_same" "$quote_same")" 'same request while first transaction is uncommitted'
release_first
assert_equal SUCCEEDED "$(confirm "$customer_a" "$req_same" "$quote_same")" 'same request returns the committed result'

req_a=b6100000-0000-4000-8000-000000000002
req_b=b6100000-0000-4000-8000-000000000003
quote_a=$(prepare "$customer_a" '4 days')
quote_b=$(prepare "$customer_b" '4 days')
first_confirmation "$customer_a" "$req_a" "$quote_a"
PGAPPNAME=bitirme-second-confirmation confirm "$customer_b" "$req_b" "$quote_b" > "$work/second.log" 2>&1 &
second_pid=$!
wait_for_second_lock
release_first
wait "$second_pid"
assert_equal SELECTION_UNAVAILABLE "$(cat "$work/second.log")" 'different accounts competing for the same slot cannot both succeed'

req_a=b6100000-0000-4000-8000-000000000004
req_b=b6100000-0000-4000-8000-000000000005
quote_same=$(prepare "$customer_a" '5 days')
first_confirmation "$customer_a" "$req_a" "$quote_same"
PGAPPNAME=bitirme-second-confirmation confirm "$customer_a" "$req_b" "$quote_same" > "$work/second.log" 2>&1 &
second_pid=$!
wait_for_second_lock
release_first
wait "$second_pid"
assert_equal SUCCEEDED "$(cat "$work/second.log")" 'a second key for the same quote returns the existing reservation'
assert_equal '5|3' "$(sql -c 'select count(*), count(distinct result_reservation_id) from private.operation_receipts')" \
  'the concurrent cases created five receipts and exactly three reservations'
assert_equal 6 "$(sql -c 'select count(*) from private.notification_jobs')" 'concurrent replays did not duplicate notification jobs'

req_failure=b6100000-0000-4000-8000-000000000006
quote_failure=$(prepare "$customer_a" '6 days')
sql <<'SQL'
create function auth.reservation_test_force_failure()
returns trigger language plpgsql
as $$
begin
  raise exception using errcode='P9001', message='forced_test_receipt_failure';
end;
$$;
create trigger reservation_test_force_failure before insert on private.operation_receipts
for each row execute function auth.reservation_test_force_failure();
SQL
force_failure_active=true
if confirm "$customer_a" "$req_failure" "$quote_failure" > "$work/failure.log" 2>&1; then
  printf 'The forced receipt error did not abort the transaction.\n' >&2
  exit 1
fi
grep -q forced_test_receipt_failure "$work/failure.log"
sql <<'SQL'
drop trigger reservation_test_force_failure on private.operation_receipts;
drop function auth.reservation_test_force_failure();
SQL
force_failure_active=false
assert_equal '3|3|6|5' "$(sql -c "select (select count(*) from private.reservations where source='APP'),
  (select count(*) from private.reservation_price_items), (select count(*) from private.notification_jobs),
  (select count(*) from private.operation_receipts)")" 'receipt failure rolled back booking, price and notification rows'
assert_equal SUCCEEDED "$(confirm "$customer_a" "$req_failure" "$quote_failure")" 'the original request can succeed after rollback'

req_contact=b6100000-0000-4000-8000-000000000007
quote_contact=$(prepare "$customer_a" '7 days')
rm -f -- "$BITIRME_RELEASE_GATE"
sql -v actor="$customer_a" > "$work/first.log" 2>&1 <<'SQL' &
begin;
update auth.users set phone = '12025550127' where id = :'actor';
select 'AUTH_UPDATED';
\echo FIRST_READY
\! timeout 8s sh -c 'until [ -e "$BITIRME_RELEASE_GATE" ]; do sleep 0.02; done'
commit;
SQL
first_pid=$!
wait_for_first
PGAPPNAME=bitirme-second-confirmation confirm "$customer_a" "$req_contact" "$quote_contact" > "$work/second.log" 2>&1 &
second_pid=$!
wait_for_second_lock
release_first AUTH_UPDATED
wait "$second_pid"
assert_equal CONTACT_CHANGED "$(cat "$work/second.log")" 'confirmation waits for the Auth row and sees the newly committed phone'
assert_equal t "$(sql -c "select bool_and(contact_snapshot->>'phone' = '+12025550123') from private.reservations where source='APP'")" \
  'existing reservations keep their original confirmed contact'
