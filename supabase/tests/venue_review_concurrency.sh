#!/usr/bin/env bash
# Several independent connections to the disposable PostgreSQL fixture.
set -euo pipefail

sql() {
  psql -XqAt -v ON_ERROR_STOP=1 "$@"
}

if [[ $(sql -c "select to_regclass('auth.reservation_test_stub') is not null") != t ]]; then
  printf 'The local disposable Auth fixture is required.\n' >&2
  exit 1
fi

work=$(mktemp -d)
export BITIRME_REVIEW_RELEASE="$work/release"
cleanup() {
  touch "$BITIRME_REVIEW_RELEASE"
  wait || true
  rm -f -- "$work/first.log" "$work/second.log" "$BITIRME_REVIEW_RELEASE"
  rmdir -- "$work"
}
trap cleanup EXIT

actor=b1000000-0000-4000-8000-000000000001
section=b3000000-0000-4000-8000-000000000001
prior=b6300000-0000-4000-8000-000000000001
next=b6300000-0000-4000-8000-000000000002
prior_quote=b6300000-0000-4000-8000-000000000003
next_quote=b6300000-0000-4000-8000-000000000004

sql -v actor="$actor" -v section="$section" -v prior="$prior" -v next="$next" \
  -v prior_quote="$prior_quote" -v next_quote="$next_quote" <<'SQL'
begin;
with fixtures(id, quote_id, days_ago) as (
  values (:'prior'::uuid, :'prior_quote'::uuid, 6), (:'next'::uuid, :'next_quote'::uuid, 5)
), anchored as (
  select fixtures.*, anchor_at - make_interval(days=>days_ago) as starts_at
  from fixtures cross join auth.reservation_test_stub
), quotes as (
  insert into private.reservation_quotes (
    id, owner_user_id, section_id, quote_request_id, created_at, valid_until,
    starts_at, ends_at, people_count, extra_service_ids, selection_snapshot,
    price_breakdown, contact_snapshot, cancel_until, cancellation_policy_version,
    requires_no_cancellation_acknowledgement
  )
  select quote_id, :'actor', :'section', gen_random_uuid(), starts_at - interval '2 days',
         starts_at - interval '2 days' + interval '10 minutes', starts_at, starts_at + interval '1 hour',
         20, '{}'::uuid[], '{}', '{}', '{}', starts_at - interval '12 hours', 1, false
  from anchored
  returning id
)
insert into private.reservations (
  id, section_id, source, customer_user_id, status, starts_at, ends_at, cleaning_ends_at,
  created_by_user_id, source_quote_id, people_count, selection_snapshot, contact_snapshot,
  confirmed_at, total_kurus
)
select anchored.id, :'section', 'APP', :'actor', 'CONFIRMED', starts_at, starts_at + interval '1 hour',
       starts_at + interval '2 hours', :'actor', quote_id, 20, '{}', '{}',
       starts_at - interval '2 days', 50000
from anchored join quotes on quotes.id = anchored.quote_id;
commit;
SQL

write_review() {
  sql -v actor="$actor" -v id="$1" -v deleting="$2" -v hold="$3" <<'SQL'
begin;
set local role authenticated;
set local request.jwt.claim.sub = :'actor';
\if :deleting
select public.delete_my_review(gen_random_uuid(), :'id')->>'effect';
\else
select public.submit_review(gen_random_uuid(), :'id', 4)->>'effect';
\endif
\if :hold
\echo FIRST_READY
\! timeout 8s sh -c 'until [ -e "$BITIRME_REVIEW_RELEASE" ]; do sleep 0.02; done'
\endif
commit;
SQL
}

await_first() {
  for ((attempt = 0; attempt < 100; attempt++)); do
    if grep -qx FIRST_READY "$work/first.log"; then return; fi
    if ! kill -0 "$first_pid" 2>/dev/null; then break; fi
    sleep 0.02
  done
  cat "$work/first.log" >&2
  return 1
}

await_competitor() {
  for ((attempt = 0; attempt < 70; attempt++)); do
    if [[ $(sql -c "select exists(select 1 from pg_stat_activity
      where application_name='bitirme-review-competitor' and wait_event_type='Lock')") == t ]]; then
      return
    fi
    if ! kill -0 "$second_pid" 2>/dev/null; then break; fi
    sleep 0.01
  done
  printf 'The second request did not wait for the venue lock.\n' >&2
  cat "$work/second.log" >&2
  return 1
}

write_review "$prior" false true > "$work/first.log" 2>&1 &
first_pid=$!
await_first
PGAPPNAME=bitirme-review-competitor write_review "$next" false false > "$work/second.log" 2>&1 &
second_pid=$!
await_competitor
touch "$BITIRME_REVIEW_RELEASE"
wait "$first_pid"
if wait "$second_pid"; then
  printf 'The competing review unexpectedly succeeded.\n' >&2
  exit 1
fi
grep -qx CREATED "$work/first.log"
grep -q ACTIVE_VENUE_REVIEW_EXISTS "$work/second.log"
printf 'Passed: two reservations cannot create a second active review for the same venue\n'

review_id=$(sql -c "select id from private.reviews where reservation_id='$prior'")
rm -f -- "$BITIRME_REVIEW_RELEASE"
write_review "$review_id" true true > "$work/first.log" 2>&1 &
first_pid=$!
await_first
PGAPPNAME=bitirme-review-competitor write_review "$next" false false > "$work/second.log" 2>&1 &
second_pid=$!
await_competitor
touch "$BITIRME_REVIEW_RELEASE"
wait "$first_pid"
wait "$second_pid"
grep -qx DELETED "$work/first.log"
grep -qx CREATED "$work/second.log"
[[ $(sql -c "select count(*) filter (where deleted_at is null), count(*)
             from private.reviews where reservation_id in ('$prior','$next')") == '1|2' ]]
printf 'Passed: deletion followed by a concurrent review leaves one active review and one used right\n'
