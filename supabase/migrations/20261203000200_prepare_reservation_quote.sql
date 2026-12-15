begin;

create table private.reservation_quotes (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  section_id uuid not null references private.sections(id) on delete restrict,
  quote_request_id uuid not null,
  created_at timestamptz not null,
  valid_until timestamptz not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  people_count integer not null check (people_count > 0),
  meal_package_id uuid,
  extra_service_ids uuid[] not null,
  selection_snapshot jsonb not null,
  price_breakdown jsonb not null,
  contact_snapshot jsonb not null,
  cancel_until timestamptz not null,
  cancellation_policy_version integer not null,
  requires_no_cancellation_acknowledgement boolean not null,
  unique (id, owner_user_id, section_id),
  check (ends_at > starts_at and created_at < starts_at),
  check (valid_until = created_at + interval '10 minutes'),
  check (cancel_until = starts_at - interval '12 hours'),
  check (requires_no_cancellation_acknowledgement = (created_at > cancel_until))
);

alter table private.reservation_quotes enable row level security;
revoke all on table private.reservation_quotes from public, anon, authenticated, service_role;

create function private.require_reservation_user()
returns uuid
language plpgsql stable set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception using errcode = '42501', message = 'auth_required';
  end if;
  return v_user_id;
end;
$function$;

create function private.lock_venue_for_reservation(p_section_id uuid)
returns uuid
language plpgsql volatile set search_path = ''
as $function$
declare
  v_venue_id uuid;
begin
  -- All catalog and calendar writes that can affect a booking must use this
  -- venue-row coordination point and keep the lock until commit.
  select venue.id into v_venue_id
  from private.sections as section
  join private.venues as venue on venue.id = section.venue_id
  where section.id = p_section_id
  for update of venue;

  if v_venue_id is null or not exists (
    select 1 from private.sections as section
    where section.id = p_section_id and section.venue_id = v_venue_id
  ) then
    raise exception using errcode = 'P0001', message = 'selection_not_available';
  end if;
  return v_venue_id;
end;
$function$;

create function private.read_reservation_contact()
returns jsonb
language plpgsql volatile set search_path = ''
as $function$
declare
  v_user_id uuid := private.require_reservation_user();
  v_phone text;
  v_first_name text;
  v_last_name text;
begin
  -- Auth manages this row. Read only the active, confirmed number and hold
  -- its row before taking the profile lock. No pending number is read.
  select account.phone into v_phone
  from auth.users as account
  where account.id = v_user_id and account.phone_confirmed_at is not null
  for share;

  if v_phone is null or v_phone !~ '^[+]?[1-9][0-9]{1,14}$' then
    raise exception using errcode = 'P0001', message = 'verified_phone_required';
  end if;

  select profile.first_name, profile.last_name into v_first_name, v_last_name
  from private.profiles as profile
  where profile.user_id = v_user_id
  for share;

  if v_first_name is null or v_last_name is null then
    raise exception using errcode = 'P0001', message = 'profile_incomplete';
  end if;

  return jsonb_build_object(
    'firstName', v_first_name, 'lastName', v_last_name, 'phone', '+' || ltrim(v_phone, '+')
  );
end;
$function$;

create function private.calculate_reservation_quote(
  p_venue_id uuid, p_section_id uuid, p_starts_at timestamptz, p_ends_at timestamptz,
  p_people_count integer, p_meal_package_id uuid, p_extra_service_ids uuid[],
  p_checked_at timestamptz
)
returns table (selection_snapshot jsonb, price_breakdown jsonb)
language plpgsql stable set search_path = '' set timezone = 'UTC'
as $function$
declare
  v_preview record;
  v_venue_name text;
  v_hourly_lines jsonb;
  v_meal jsonb;
  v_extras jsonb;
  v_extra_lines jsonb;
  v_meal_lines jsonb := '[]'::jsonb;
begin
  if p_starts_at <= p_checked_at then
    raise exception using errcode = 'P0001', message = 'selection_not_available';
  end if;

  select preview.* into strict v_preview
  from public.preview_reservation_selection(
    p_venue_id, p_section_id, p_starts_at, p_ends_at, p_people_count,
    null, null, p_meal_package_id, p_extra_service_ids
  ) as preview;

  -- The public preview uses statement time. The locked quote also checks
  -- time-sensitive requirements against the time taken after its locks.
  if p_meal_package_id is not null and exists (
    select 1 from private.meal_packages as package
    where package.id = p_meal_package_id
      and p_starts_at < p_checked_at + make_interval(mins => package.minimum_lead_minutes)
  ) then
    raise exception using errcode = 'P0001', message = 'meal_package_not_available';
  end if;
  if exists (
    select 1 from private.venue_extra_services as service
    where service.id = any(p_extra_service_ids)
      and p_starts_at < p_checked_at + make_interval(mins => service.minimum_lead_minutes)
  ) then
    raise exception using errcode = 'P0001', message = 'extra_service_not_available';
  end if;

  select venue.name into strict v_venue_name
  from private.venues as venue where venue.id = p_venue_id;

  select jsonb_agg(jsonb_build_object(
    'type', 'SECTION_HOUR', 'name', v_preview.section_name,
    'startsAt', hour.starts_at, 'endsAt', hour.starts_at + interval '1 hour',
    'quantity', 1, 'unitPriceKurus', rate.hourly_price_kurus,
    'totalKurus', rate.hourly_price_kurus
  ) order by hour.starts_at) into v_hourly_lines
  from generate_series(p_starts_at, p_ends_at - interval '1 hour', interval '1 hour')
    as hour(starts_at)
  join private.section_weekly_rates as rate on rate.section_id = p_section_id
    and rate.weekday = extract(isodow from hour.starts_at at time zone 'Europe/Istanbul');

  if p_meal_package_id is not null then
    select selected.value into strict v_meal
    from jsonb_array_elements(v_preview.meal_packages) as selected(value)
    where (selected.value->>'id')::uuid = p_meal_package_id;
    v_meal_lines := jsonb_build_array(jsonb_build_object(
      'type', 'FOOD_PACKAGE', 'serviceId', p_meal_package_id,
      'name', v_meal->>'name', 'description', v_meal->>'description',
      'quantity', p_people_count, 'unitPriceKurus', v_preview.meal_unit_price_kurus,
      'totalKurus', v_preview.meal_price_kurus
    ));
  end if;

  select coalesce(jsonb_agg(selected.value order by service.service_type), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object(
           'type', service.service_type, 'serviceId', service.id,
           'name', selected.value->>'name', 'description', selected.value->>'description',
           'quantity', 1, 'unitPriceKurus', selected.value->'price_kurus',
           'totalKurus', selected.value->'price_kurus'
         ) order by service.service_type), '[]'::jsonb)
  into v_extras, v_extra_lines
  from jsonb_array_elements(v_preview.extra_services) as selected(value)
  join private.venue_extra_services as service on service.id = (selected.value->>'id')::uuid
  where service.id = any(p_extra_service_ids);

  return query select jsonb_build_object(
    'venueId', p_venue_id, 'venueName', v_venue_name,
    'sectionId', p_section_id, 'sectionName', v_preview.section_name,
    'startsAt', p_starts_at, 'endsAt', p_ends_at,
    'cleaningEndsAt', v_preview.cleaning_ends_at, 'peopleCount', p_people_count,
    'mealPackage', v_meal, 'extraServices', v_extras
  ), jsonb_build_object(
    'currency', 'TRY', 'sectionKurus', v_preview.section_price_kurus,
    'totalKurus', v_preview.total_kurus,
    'items', v_hourly_lines || v_meal_lines || v_extra_lines
  );
end;
$function$;

create function public.prepare_reservation_quote(
  p_quote_request_id uuid, p_section_id uuid, p_starts_at timestamptz,
  p_ends_at timestamptz, p_people_count integer, p_meal_package_id uuid,
  p_extra_service_ids uuid[]
)
returns jsonb
language plpgsql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_user_id uuid := private.require_reservation_user();
  v_venue_id uuid;
  v_contact jsonb;
  v_now timestamptz;
  v_calculation record;
  v_quote private.reservation_quotes%rowtype;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_quote_request_id is null or p_section_id is null
     or p_starts_at is null or not isfinite(p_starts_at)
     or p_ends_at is null or not isfinite(p_ends_at)
     or p_ends_at <= p_starts_at or p_people_count is null or p_people_count <= 0 then
    raise exception using errcode = '22023', message = 'invalid_quote_request';
  end if;

  v_venue_id := private.lock_venue_for_reservation(p_section_id);
  v_contact := private.read_reservation_contact();
  v_now := clock_timestamp();

  select calculation.* into strict v_calculation
  from private.calculate_reservation_quote(
    v_venue_id, p_section_id, p_starts_at, p_ends_at, p_people_count,
    p_meal_package_id, p_extra_service_ids, v_now
  ) as calculation;

  insert into private.reservation_quotes (
    owner_user_id, section_id, quote_request_id, created_at, valid_until,
    starts_at, ends_at, people_count, meal_package_id, extra_service_ids,
    selection_snapshot, price_breakdown, contact_snapshot, cancel_until,
    cancellation_policy_version, requires_no_cancellation_acknowledgement
  ) values (
    v_user_id, p_section_id, p_quote_request_id, v_now, v_now + interval '10 minutes',
    p_starts_at, p_ends_at, p_people_count, p_meal_package_id,
    array(select item.id from unnest(p_extra_service_ids) as item(id) order by item.id),
    v_calculation.selection_snapshot, v_calculation.price_breakdown, v_contact,
    p_starts_at - interval '12 hours', 1, v_now > p_starts_at - interval '12 hours'
  ) returning * into v_quote;

  return jsonb_build_object(
    'quoteId', v_quote.id, 'quoteRequestId', v_quote.quote_request_id,
    'createdAt', v_quote.created_at, 'validUntil', v_quote.valid_until, 'timeZone', 'Europe/Istanbul',
    'selection', v_quote.selection_snapshot, 'priceBreakdown', v_quote.price_breakdown,
    'contactSnapshot', v_quote.contact_snapshot,
    'customerCancellation', jsonb_build_object(
      'policyVersion', v_quote.cancellation_policy_version, 'cancelUntil', v_quote.cancel_until,
      'requiresNoCancellationAcknowledgement', v_quote.requires_no_cancellation_acknowledgement
    )
  );
end;
$function$;

revoke all on function private.require_reservation_user(), private.lock_venue_for_reservation(uuid),
  private.read_reservation_contact(),
  private.calculate_reservation_quote(uuid, uuid, timestamptz, timestamptz, integer, uuid, uuid[], timestamptz),
  public.prepare_reservation_quote(uuid, uuid, timestamptz, timestamptz, integer, uuid, uuid[])
from public, anon, authenticated, service_role;

grant execute on function public.prepare_reservation_quote(
  uuid, uuid, timestamptz, timestamptz, integer, uuid, uuid[]
) to authenticated;

notify pgrst, 'reload schema';

commit;
