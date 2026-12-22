-- The PostgREST role enforces safe updates. Target the one control row explicitly.
-- Serialize admissions and completions only. Never hold a lock during HTTP.
create or replace function public.pilot_search_begin(p_user uuid, p_id uuid, p_owner uuid)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  t timestamptz;
  req_ms bigint;
  stopped boolean;
  daily_cap integer;
  minute_cap constant integer := 5;
  today timestamptz;
  used_day int;
  used_min int;
  oldest timestamptz;
  quota jsonb;
  answer jsonb;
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
  today:=date_trunc('day',t,'Europe/Istanbul');
  -- One test day only. Keep the original minute limit and count existing admissions.
  daily_cap := case when today = timestamptz '2026-12-20 00:00:00+03' then 120 else 50 end;
  select count(*) filter(where accepted_at>=today),
         count(*) filter(where accepted_at>t-interval '60 seconds'),
         min(accepted_at) filter(where accepted_at>t-interval '60 seconds')
    into used_day,used_min,oldest from bitirme_ai.calls
    where accepted_at>=least(today,t-interval '60 seconds');

  if used_day>=daily_cap or used_min>=minute_cap then
    answer:='{"error":"limit"}';
  elsif exists(select from bitirme_ai.calls where state <> 'SETTLED' and user_id=p_user)
    or (select count(*) from bitirme_ai.calls where state <> 'SETTLED') >= 2 then
    return '{"error":"busy"}';
  else
    insert into bitirme_ai.calls(request_id,user_id,owner_id,accepted_at) values(p_id,p_user,p_owner,t);
    used_day:=used_day+1;
    used_min:=used_min+1;
    answer:=jsonb_build_object('reference',to_char(t at time zone 'Europe/Istanbul','YYYY-MM-DD"T"HH24:MI:SS') || '+03:00');
  end if;

  -- Include the next wait on the last allowed request too. Never disclose identities.
  quota:=jsonb_build_object('remainingToday',greatest(0,daily_cap-used_day));
  if used_day>=daily_cap then
    quota:=quota||jsonb_build_object('scope','day','retryAfterSeconds',
      ceil(extract(epoch from today+interval '24 hours'-t))::int);
  elsif used_min>=minute_cap then
    quota:=quota||jsonb_build_object('scope','minute','retryAfterSeconds',
      ceil(extract(epoch from oldest+interval '60 seconds'-t))::int);
  end if;
  return answer||jsonb_build_object('quota',quota);
end $$;