create function private.remove_my_review(p_request_id uuid, p_review_id uuid)
returns jsonb
language plpgsql volatile security definer
set search_path = '' set timezone = 'UTC' set lock_timeout = '1s'
as $function$
declare
  v_user_id uuid := private.require_reservation_user();
  v_section_id uuid;
  v_review private.reviews%rowtype;
  v_effect text := 'ALREADY_DELETED';
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception using errcode = '0A000', message = 'read_committed_required';
  end if;
  if p_request_id is null or p_review_id is null then
    raise exception using errcode = '22023', message = 'INVALID_DELETE_REVIEW_REQUEST';
  end if;

  select section_id into v_section_id from private.reviews
  where id = p_review_id and customer_user_id = v_user_id;
  if not found then
    raise exception using errcode = '42501', message = 'REVIEW_NOT_ACCESSIBLE';
  end if;

  perform private.lock_venue_for_reservation(v_section_id);
  select review.* into v_review from private.reviews as review
  where review.id = p_review_id and review.customer_user_id = v_user_id
    and review.section_id = v_section_id
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'REVIEW_NOT_ACCESSIBLE';
  end if;

  if v_review.deleted_at is null then
    update private.reviews
    set deleted_at = greatest(clock_timestamp(), v_review.created_at),
        rating = null, comment = null, author_display_name = null
    where id = v_review.id
    returning * into v_review;
    v_effect := 'DELETED';
  end if;

  return jsonb_build_object(
    'ok', true, 'requestId', p_request_id, 'reviewId', v_review.id,
    'effect', v_effect, 'deletedAt', v_review.deleted_at
  );
end;
$function$;

create function public.delete_my_review(p_request_id uuid, p_review_id uuid)
returns jsonb
language sql volatile security invoker set search_path = ''
return private.remove_my_review(p_request_id, p_review_id);

revoke all on function private.remove_my_review(uuid, uuid), public.delete_my_review(uuid, uuid)
from public, anon, authenticated, service_role;
grant execute on function private.remove_my_review(uuid, uuid), public.delete_my_review(uuid, uuid)
to authenticated;

notify pgrst, 'reload schema';
