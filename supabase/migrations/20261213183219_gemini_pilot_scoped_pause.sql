-- The PostgREST role enforces safe updates. Target the one control row explicitly.
-- Serialize admissions and completions only. Never hold a lock during HTTP.
create or replace function public.pilot_search_begin(p_user uuid, p_id uuid, p_owner uuid)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  t timestamptz;
  req_ms bigint;
  stopped boolean;
begin
  select paused into strict stopped from bitirme_ai.control where singleton=true for update;
  t := clock_timestamp();
  update bitirme_ai.calls set state='UNCERTAIN', result='timeout'
    where state='OPEN' and accepted_at <= t - interval '60 seconds';
  if found or stopped then
    update bitirme_ai.control set paused=true where singleton=true;
    return '{"error":"paused"}';
  end if;
  req_ms := ('x' || left(replace(p_id::text, '-', ''), 12))::bit(48)::bigint;
  if p_user is null or p_owner is null or p_id is null or
     p_id::text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab]' or
     req_ms <= extract(epoch from t)*1000 - 300000 or req_ms > extract(epoch from t)*1000 + 60000 then
    return '{"error":"clock"}';
  end if;
  if exists(select from bitirme_ai.calls where request_id=p_id) then
    return '{"error":"duplicate"}';
  end if;
  -- Conservative pilot: at most two requests/minute and ten per Istanbul day globally.
  if exists(select from bitirme_ai.calls where state <> 'SETTLED' and user_id=p_user)
    or (select count(*) from bitirme_ai.calls where state <> 'SETTLED') >= 2
    or (select count(*) from bitirme_ai.calls where accepted_at > t - interval '60 seconds') >= 2
    or (select count(*) from bitirme_ai.calls where accepted_at >= date_trunc('day',t,'Europe/Istanbul')) >= 10 then
    return '{"error":"limit"}';
  end if;
  insert into bitirme_ai.calls(request_id,user_id,owner_id,accepted_at) values(p_id,p_user,p_owner,t);
  return jsonb_build_object('reference',to_char(t at time zone 'Europe/Istanbul','YYYY-MM-DD"T"HH24:MI:SS') || '+03:00');
end $$;

create or replace function public.pilot_search_finish(p_user uuid, p_id uuid, p_owner uuid,
 p_result text, p_tokens integer)
returns boolean language plpgsql security invoker set search_path = '' as $$
begin
  perform 1 from bitirme_ai.control where singleton=true for update;
  if not found then raise exception 'Missing pilot control'; end if;
  if p_result is null or p_result not in ('ok','invalid','refused','uncertain','not_sent') then return false; end if;
  update bitirme_ai.calls set
    state=case when p_result='uncertain' then 'UNCERTAIN' else 'SETTLED' end,
    result=p_result, finished_at=clock_timestamp(), tokens=p_tokens
    where request_id=p_id and user_id=p_user and owner_id=p_owner and state='OPEN';
  if not found then return false; end if;
  if p_result='uncertain' then update bitirme_ai.control set paused=true where singleton=true; end if;
  return true;
end $$;
revoke all on function public.pilot_search_begin(uuid,uuid,uuid),
 public.pilot_search_finish(uuid,uuid,uuid,text,integer) from public, anon, authenticated;
grant execute on function public.pilot_search_begin(uuid,uuid,uuid),
 public.pilot_search_finish(uuid,uuid,uuid,text,integer) to service_role;

select cron.schedule('bitirme-ai-retention', '17 * * * *', $job$
  do $clean$
  begin
    perform 1 from bitirme_ai.control where singleton=true for update;
    if not found then raise exception 'Missing pilot control'; end if;
    if exists (select from bitirme_ai.calls where state <> 'SETTLED'
               and accepted_at <= clock_timestamp() - interval '7 days') then
      update bitirme_ai.control set paused=true where singleton=true;
    end if;
    delete from bitirme_ai.calls where accepted_at <= clock_timestamp() - interval '7 days';
  end $clean$;
$job$);
