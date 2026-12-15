begin;

-- Existing external fixtures have no known actor. All application bookings
-- created by this migration must have an actor and a complete private snapshot.
alter table private.reservations
  add column created_by_user_id uuid references auth.users(id) on delete restrict,
  add column source_quote_id uuid unique,
  add column people_count integer check (people_count > 0),
  add column selection_snapshot jsonb,
  add column contact_snapshot jsonb,
  add column confirmed_at timestamptz,
  add column total_kurus bigint check (total_kurus >= 0),
  add unique (id, source_quote_id, customer_user_id, section_id),
  add unique (id, created_by_user_id, section_id),
  add constraint reservation_source_quote_fk
    foreign key (source_quote_id, customer_user_id, section_id)
      references private.reservation_quotes(id, owner_user_id, section_id) on delete restrict,
  add constraint application_reservation_snapshot_check check (
    (source = 'APP' and source_quote_id is not null
      and created_by_user_id is not null and created_by_user_id = customer_user_id
      and people_count is not null and selection_snapshot is not null
      and contact_snapshot is not null and confirmed_at is not null and total_kurus is not null)
    or (source = 'EXTERNAL' and source_quote_id is null and total_kurus is null
      and contact_snapshot is null and selection_snapshot is null)
  );

create table private.reservation_price_items (
  reservation_id uuid not null references private.reservations(id) on delete restrict,
  line_number integer not null check (line_number > 0),
  item_type text not null check (item_type in ('SECTION_HOUR', 'FOOD_PACKAGE', 'DECORATION', 'PHOTOGRAPHY')),
  service_id uuid,
  name text not null check (btrim(name) <> ''),
  description text,
  starts_at timestamptz,
  ends_at timestamptz,
  quantity integer not null check (quantity > 0),
  unit_price_kurus bigint not null check (unit_price_kurus >= 0),
  total_kurus bigint not null check (total_kurus = quantity::numeric * unit_price_kurus),
  primary key (reservation_id, line_number),
  check (
    (item_type = 'SECTION_HOUR' and service_id is null and quantity = 1
      and starts_at is not null and ends_at = starts_at + interval '1 hour'
      and ends_at is not null)
    or (item_type <> 'SECTION_HOUR' and service_id is not null
      and starts_at is null and ends_at is null
      and (item_type = 'FOOD_PACKAGE' or quantity = 1))
  )
);

create unique index reservation_single_service_line
on private.reservation_price_items(reservation_id, item_type) where item_type <> 'SECTION_HOUR';
create unique index reservation_single_line_per_hour
on private.reservation_price_items(reservation_id, starts_at) where item_type = 'SECTION_HOUR';

create table private.venue_assignments (
  user_id uuid primary key references auth.users(id) on delete restrict,
  venue_id uuid not null references private.venues(id) on delete restrict
);
create index venue_assignments_venue_idx on private.venue_assignments(venue_id);

create table private.notification_jobs (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  reservation_id uuid not null references private.reservations(id) on delete restrict,
  recipient_user_id uuid not null references auth.users(id) on delete restrict,
  event_type text not null,
  created_at timestamptz not null,
  send_deadline timestamptz not null check (send_deadline = created_at + interval '24 hours'),
  unique (event_id, recipient_user_id)
);
create unique index notification_single_booking_job
on private.notification_jobs(reservation_id, recipient_user_id)
where event_type = 'RESERVATION_CONFIRMED';

alter table private.section_open_windows add unique (id, section_id);
alter table private.calendar_blocks add unique (id, section_id);

-- This key belongs to all four approved create operations. Initially only
-- customer confirmation creates receipts from the public API.
create table private.operation_receipts (
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  client_request_id uuid not null,
  operation_type text not null check (operation_type in (
    'CONFIRM_RESERVATION', 'ADD_SECTION_OPEN_WINDOW',
    'CREATE_MANUAL_CALENDAR_BLOCK', 'CREATE_EXTERNAL_RESERVATION'
  )),
  section_id uuid not null references private.sections(id) on delete restrict,
  request_quote_id uuid,
  normalized_request jsonb not null check (jsonb_typeof(normalized_request) = 'object'),
  outcome text not null check (outcome in ('SUCCEEDED', 'REJECTED')),
  result_code text not null,
  recorded_at timestamptz not null,
  result_reservation_id uuid,
  result_open_window_id uuid,
  result_calendar_block_id uuid,
  suggested_quote_id uuid,
  primary key (actor_user_id, client_request_id),
  foreign key (request_quote_id, actor_user_id, section_id)
    references private.reservation_quotes(id, owner_user_id, section_id) on delete restrict,
  foreign key (suggested_quote_id, actor_user_id, section_id)
    references private.reservation_quotes(id, owner_user_id, section_id) on delete restrict,
  foreign key (result_reservation_id, request_quote_id, actor_user_id, section_id)
    references private.reservations(id, source_quote_id, customer_user_id, section_id) on delete restrict,
  foreign key (result_reservation_id, actor_user_id, section_id)
    references private.reservations(id, created_by_user_id, section_id) on delete restrict,
  foreign key (result_open_window_id, section_id)
    references private.section_open_windows(id, section_id) on delete restrict,
  foreign key (result_calendar_block_id, section_id)
    references private.calendar_blocks(id, section_id) on delete restrict,
  check ((operation_type = 'CONFIRM_RESERVATION') = (request_quote_id is not null)),
  check (suggested_quote_id is null or (operation_type = 'CONFIRM_RESERVATION' and outcome = 'REJECTED')),
  check (
    (outcome = 'REJECTED'
      and result_reservation_id is null and result_open_window_id is null and result_calendar_block_id is null)
    or (outcome = 'SUCCEEDED'
      and (result_reservation_id is not null) = (operation_type in ('CONFIRM_RESERVATION', 'CREATE_EXTERNAL_RESERVATION'))
      and (result_open_window_id is not null) = (operation_type = 'ADD_SECTION_OPEN_WINDOW')
      and (result_calendar_block_id is not null) = (operation_type = 'CREATE_MANUAL_CALENDAR_BLOCK'))
  )
);

alter table private.reservation_price_items enable row level security;
alter table private.venue_assignments enable row level security;
alter table private.notification_jobs enable row level security;
alter table private.operation_receipts enable row level security;
revoke all on table private.reservation_price_items, private.venue_assignments,
  private.notification_jobs, private.operation_receipts from public, anon, authenticated, service_role;

create function private.reservation_request_lock_key(p_actor_id uuid, p_request_id uuid)
returns bigint
language sql immutable strict set search_path = ''
as $function$
  select hashtextextended('bitirme:operation:' || p_actor_id::text || ':' || p_request_id::text, 0);
$function$;

create function private.unknown_reservation_operation(p_request_id uuid)
returns jsonb
language sql immutable strict set search_path = ''
as $function$
  select jsonb_build_object(
    'ok', true, 'clientRequestId', p_request_id, 'resultState', 'NOT_YET_KNOWN',
    'nextAction', 'CHECK_OR_RETRY_SAME_REQUEST'
  );
$function$;

create function private.read_reservation_operation(p_request_id uuid, p_expected_request jsonb)
returns jsonb
language plpgsql stable set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_actor_id uuid := private.require_reservation_user();
  v_receipt private.operation_receipts%rowtype;
  v_reservation jsonb;
begin
  select receipt.* into v_receipt
  from private.operation_receipts as receipt
  where receipt.actor_user_id = v_actor_id and receipt.client_request_id = p_request_id;
  if not found then
    return null;
  end if;

  if p_expected_request is not null and (
    v_receipt.operation_type <> 'CONFIRM_RESERVATION'
    or v_receipt.normalized_request is distinct from p_expected_request
  ) then
    raise exception using errcode = 'P0001', message = 'request_content_mismatch';
  end if;
  if v_receipt.operation_type <> 'CONFIRM_RESERVATION' then
    return null;
  end if;

  if v_receipt.outcome = 'SUCCEEDED' then
    select jsonb_build_object(
      'reservationId', reservation.id, 'status', reservation.status,
      'startsAt', reservation.starts_at, 'endsAt', reservation.ends_at,
      'cleanupEndsAt', reservation.cleaning_ends_at, 'currency', 'TRY',
      'totalKurus', reservation.total_kurus
    ) into strict v_reservation
    from private.reservations as reservation
    where reservation.id = v_receipt.result_reservation_id
      and reservation.customer_user_id = v_actor_id;
  end if;

  return jsonb_build_object(
    'ok', true, 'clientRequestId', p_request_id, 'resultState', 'KNOWN',
    'operation', jsonb_build_object(
      'type', v_receipt.operation_type, 'quoteId', v_receipt.request_quote_id,
      'outcome', v_receipt.outcome, 'recordedAt', v_receipt.recorded_at,
      'reasonCode', case when v_receipt.outcome = 'REJECTED' then v_receipt.result_code end
    ),
    'reservation', v_reservation,
    'nextAction', case
      when v_receipt.outcome = 'SUCCEEDED' then 'SHOW_RESERVATION'
      when v_receipt.result_code in ('PHONE_NOT_VERIFIED', 'PROFILE_INCOMPLETE') then 'COMPLETE_ACCOUNT'
      when v_receipt.result_code = 'SELECTION_UNAVAILABLE' then 'REVIEW_SELECTION'
      else 'PREPARE_NEW_QUOTE'
    end
  );
end;
$function$;

create function public.get_reservation_operation_result(p_client_request_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if p_client_request_id is null then
    raise exception using errcode = '22023', message = 'invalid_client_request_id';
  end if;
  return coalesce(
    private.read_reservation_operation(p_client_request_id, null),
    private.unknown_reservation_operation(p_client_request_id)
  );
end;
$function$;

create function public.confirm_reservation(
  p_client_request_id uuid, p_operation_type text, p_quote_id uuid,
  p_accept_quote boolean, p_acknowledge_no_customer_cancellation boolean
)
returns jsonb
language plpgsql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_user_id uuid := private.require_reservation_user();
  v_request jsonb;
  v_existing_result jsonb;
  v_quote private.reservation_quotes%rowtype;
  v_venue_id uuid;
  v_reservation_id uuid;
  v_now timestamptz;
  v_contact jsonb;
  v_calculation record;
  v_reason text;
  v_event_id uuid;
  v_cancel_required boolean;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_client_request_id is null or p_quote_id is null
     or p_operation_type is distinct from 'CONFIRM_RESERVATION'
     or p_accept_quote is null or p_acknowledge_no_customer_cancellation is null then
    raise exception using errcode = '22023', message = 'invalid_confirmation_request';
  end if;

  v_request := jsonb_build_object(
    'operationType', 'CONFIRM_RESERVATION', 'quoteId', p_quote_id,
    'acceptQuote', p_accept_quote,
    'acknowledgeNoCustomerCancellation', p_acknowledge_no_customer_cancellation
  );
  v_existing_result := private.read_reservation_operation(p_client_request_id, v_request);
  if v_existing_result is not null then
    return v_existing_result;
  end if;

  if not pg_try_advisory_xact_lock(private.reservation_request_lock_key(v_user_id, p_client_request_id)) then
    return private.unknown_reservation_operation(p_client_request_id);
  end if;

  v_existing_result := private.read_reservation_operation(p_client_request_id, v_request);
  if v_existing_result is not null then
    return v_existing_result;
  end if;
  if not p_accept_quote then
    raise exception using errcode = '22023', message = 'quote_acceptance_required';
  end if;

  select quote.* into v_quote from private.reservation_quotes as quote
  where quote.id = p_quote_id and quote.owner_user_id = v_user_id;
  if not found then
    raise exception using errcode = '42501', message = 'quote_not_accessible';
  end if;

  v_venue_id := private.lock_venue_for_reservation(v_quote.section_id);
  select reservation.id into v_reservation_id
  from private.reservations as reservation
  where reservation.source_quote_id = p_quote_id and reservation.customer_user_id = v_user_id;
  if v_reservation_id is null then
    -- Only a new booking needs the current contact. An old receipt or an
    -- already consumed quote is still available after a contact change.
    begin
      v_contact := private.read_reservation_contact();
    exception when raise_exception then
      if sqlerrm = 'verified_phone_required' then
        v_reason := 'PHONE_NOT_VERIFIED';
      elsif sqlerrm = 'profile_incomplete' then
        v_reason := 'PROFILE_INCOMPLETE';
      else
        raise;
      end if;
    end;

    v_now := clock_timestamp();
    v_cancel_required := v_now > v_quote.cancel_until;
    if v_now >= v_quote.valid_until then
      v_reason := 'QUOTE_EXPIRED';
    end if;

    if v_reason is null then
      v_reason := case
        when v_quote.starts_at <= v_now then 'SELECTION_UNAVAILABLE'
        when v_contact is distinct from v_quote.contact_snapshot then 'CONTACT_CHANGED'
        when v_quote.cancellation_policy_version <> 1
          or v_cancel_required <> v_quote.requires_no_cancellation_acknowledgement
          then 'CANCELLATION_TERMS_CHANGED'
        when v_cancel_required and not p_acknowledge_no_customer_cancellation
          then 'ACKNOWLEDGEMENT_REQUIRED'
      end;
    end if;

    if v_reason is null then
      begin
        select calculation.* into strict v_calculation
        from private.calculate_reservation_quote(
          v_venue_id, v_quote.section_id, v_quote.starts_at, v_quote.ends_at,
          v_quote.people_count, v_quote.meal_package_id, v_quote.extra_service_ids, v_now
        ) as calculation;

        if v_calculation.selection_snapshot is distinct from v_quote.selection_snapshot
           or v_calculation.price_breakdown is distinct from v_quote.price_breakdown then
          v_reason := 'PRICE_OR_CONTENT_CHANGED';
        end if;
      exception when raise_exception then
        if sqlerrm in ('selection_not_available', 'meal_package_not_available', 'extra_service_not_available') then
          v_reason := 'SELECTION_UNAVAILABLE';
        elsif sqlerrm = 'selection_price_missing' then
          v_reason := 'PRICE_OR_CONTENT_CHANGED';
        else
          raise;
        end if;
      end;
    end if;

    if v_reason is null then
      insert into private.reservations (
        section_id, source, customer_user_id, created_by_user_id, source_quote_id, status,
        starts_at, ends_at, cleaning_ends_at, people_count, selection_snapshot,
        contact_snapshot, confirmed_at, total_kurus
      ) values (
        v_quote.section_id, 'APP', v_user_id, v_user_id, p_quote_id, 'CONFIRMED',
        v_quote.starts_at, v_quote.ends_at, v_quote.ends_at + interval '1 hour',
        v_quote.people_count, v_quote.selection_snapshot, v_contact, v_now,
        (v_quote.price_breakdown->>'totalKurus')::bigint
      ) returning id into v_reservation_id;

      insert into private.reservation_price_items (
        reservation_id, line_number, item_type, service_id, name, description,
        starts_at, ends_at, quantity, unit_price_kurus, total_kurus
      )
      select v_reservation_id, item.line_number, item.data->>'type', (item.data->>'serviceId')::uuid,
             item.data->>'name', item.data->>'description',
             (item.data->>'startsAt')::timestamptz, (item.data->>'endsAt')::timestamptz,
             (item.data->>'quantity')::integer, (item.data->>'unitPriceKurus')::bigint,
             (item.data->>'totalKurus')::bigint
      from jsonb_array_elements(v_quote.price_breakdown->'items')
        with ordinality as item(data, line_number);

      if (select sum(item.total_kurus) from private.reservation_price_items as item
          where item.reservation_id = v_reservation_id)
          is distinct from (v_quote.price_breakdown->>'totalKurus')::numeric then
        raise exception using errcode = '23514', message = 'reservation_line_total_inconsistent';
      end if;

      v_event_id := gen_random_uuid();
      insert into private.notification_jobs (
        event_id, reservation_id, recipient_user_id, event_type, created_at, send_deadline
      )
      select v_event_id, v_reservation_id, assignment.user_id, 'RESERVATION_CONFIRMED',
             v_now, v_now + interval '24 hours'
      from private.venue_assignments as assignment where assignment.venue_id = v_venue_id
      order by assignment.user_id;
    end if;
  end if;

  insert into private.operation_receipts (
    actor_user_id, client_request_id, operation_type, section_id, request_quote_id,
    normalized_request, outcome, result_code, recorded_at, result_reservation_id
  ) values (
    v_user_id, p_client_request_id, 'CONFIRM_RESERVATION', v_quote.section_id, p_quote_id,
    v_request, case when v_reason is null then 'SUCCEEDED' else 'REJECTED' end,
    coalesce(v_reason, 'RESERVATION_RECORDED'), clock_timestamp(), v_reservation_id
  );

  return private.read_reservation_operation(p_client_request_id, v_request);
end;
$function$;

revoke all on function private.reservation_request_lock_key(uuid, uuid),
  private.unknown_reservation_operation(uuid), private.read_reservation_operation(uuid, jsonb),
  public.get_reservation_operation_result(uuid),
  public.confirm_reservation(uuid, text, uuid, boolean, boolean)
from public, anon, authenticated, service_role;

grant execute on function public.get_reservation_operation_result(uuid),
  public.confirm_reservation(uuid, text, uuid, boolean, boolean) to authenticated;

notify pgrst, 'reload schema';

commit;
