-- Run after reservation_test_fixture.sql in a disposable local database.
begin;
do $test$
declare
  v_manager constant uuid := 'b1000000-0000-4000-8000-000000000002';
  v_customer constant uuid := 'b1000000-0000-4000-8000-000000000001';
  v_section constant uuid := 'b3000000-0000-4000-8000-000000000001';
  v_request uuid := gen_random_uuid();
  v_start timestamptz;
  v_end timestamptz;
  v_result jsonb;
  v_reopened jsonb;
  v_block_id uuid;
  v_denied text;
begin
  select anchor_at + interval '50 hours 15 minutes' into strict v_start from auth.reservation_test_stub;
  v_end := v_start + interval '30 minutes';

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_customer::text, true);
  begin
    perform public.create_manual_calendar_block(v_request, v_section, v_start, v_end);
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'SECTION_NOT_ACCESSIBLE' then
    raise exception 'An unassigned account could create a block';
  end if;

  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  v_result := public.create_manual_calendar_block(v_request, v_section, v_start, v_end);
  v_block_id := (v_result#>>'{calendarBlock,blockId}')::uuid;
  if v_result#>>'{operation,outcome}' is distinct from 'SUCCEEDED'
     or (v_result#>>'{calendarBlock,endsAt}')::timestamptz is distinct from v_end
     or v_result#>>'{calendarBlock,reasonType}' is distinct from 'MANUAL'
     or public.create_manual_calendar_block(v_request, v_section, v_start, v_end) is distinct from v_result
     or public.get_venue_operation_result(v_request) is distinct from v_result then
    raise exception 'Manual block creation and replay must return the same exact interval';
  end if;
  v_denied := null;
  begin
    perform public.add_section_open_window(v_request, v_section, v_start, v_end);
  exception when raise_exception then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'REQUEST_CONTENT_MISMATCH' then
    raise exception 'The same operation ID was accepted for opening an interval';
  end if;

  reset role;
  if (select count(*) from private.calendar_blocks where section_id=v_section) <> 1
     or private.section_calendar_is_clear(v_section, tstzrange(v_start, v_end, '[)'))
     or not private.section_calendar_is_clear(v_section, tstzrange(v_end, v_end + interval '1 hour', '[)'))
     or not exists (select 1 from private.section_open_windows where section_id=v_section and removed_at is null) then
    raise exception 'Manual block coverage, idempotency or adjacent time is incorrect';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_customer::text, true);
  v_denied := null;
  begin
    perform public.reopen_calendar_block(gen_random_uuid(), v_block_id);
  exception when insufficient_privilege then v_denied := sqlerrm;
  end;
  if v_denied is distinct from 'CALENDAR_BLOCK_NOT_ACCESSIBLE' then
    raise exception 'An unassigned account could reopen a block';
  end if;
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  v_reopened := public.reopen_calendar_block(gen_random_uuid(), v_block_id);
  if v_reopened->>'effect' is distinct from 'REOPENED'
     or v_reopened#>>'{calendarBlock,reopenedAt}' is null then
    raise exception 'Selected block was not reopened';
  end if;
  if public.create_manual_calendar_block(v_request, v_section, v_start, v_end)
       #>>'{calendarBlock,active}' is distinct from 'false' then
    raise exception 'Replaying an old block reactivated it';
  end if;
  reset role;
  if not private.section_calendar_is_clear(v_section, tstzrange(v_start, v_end, '[)')) then
    raise exception 'Selected block still prevents booking';
  end if;
  set local role authenticated;
  perform public.create_manual_calendar_block(gen_random_uuid(), v_section, v_start, v_end);
  v_result := public.reopen_calendar_block(gen_random_uuid(), v_block_id);
  if v_result->>'effect' is distinct from 'ALREADY_REOPENED'
     or v_result->'calendarBlock' is distinct from v_reopened->'calendarBlock' then
    raise exception 'A repeated reopening changed the first result';
  end if;
  reset role;
  if (select count(*) from private.calendar_blocks where section_id=v_section and removed_at is null) <> 1
     or private.section_calendar_is_clear(v_section, tstzrange(v_start, v_end, '[)')) then
    raise exception 'Replaying an old reopening changed a different block';
  end if;
  raise notice 'Passed: precise block interval, access, reopening and repeat safety';
end;
$test$;
rollback;
