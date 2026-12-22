-- Test project only. No model traffic. Run as one transaction during an idle minute.
begin;
set local lock_timeout='3s';
do $test$
declare
  u uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); req uuid; a jsonb;
  t timestamptz:=clock_timestamp();
  day_start timestamptz:=date_trunc('day',t,'Europe/Istanbul');
  cap int:=case when day_start=timestamptz '2026-12-21 00:00:00+03' then 120 else 50 end;
  qty int;
begin
  perform 1 from bitirme_ai.control where singleton=true and not paused for update;
  select count(*) into qty from bitirme_ai.calls where accepted_at>=day_start;
  if (select paused from bitirme_ai.control where singleton=true) or qty>cap-6 or t-day_start<interval '2 minutes'
    or exists(select from bitirme_ai.calls where state<>'SETTLED' or accepted_at>t-interval '60 seconds')
    then raise exception 'Needs an idle pilot with at least 6 slots'; end if;
  if has_function_privilege('anon','public.pilot_search_begin(uuid,uuid,uuid)','execute') or
     has_function_privilege('authenticated','public.pilot_search_begin(uuid,uuid,uuid)','execute') or
     not has_function_privilege('service_role','public.pilot_search_begin(uuid,uuid,uuid)','execute')
    then raise exception 'Unexpected execution roles'; end if;
  for i in 1..6 loop
    req:=(lpad(to_hex(floor(extract(epoch from t)*1000)::bigint),12,'0')||'7abc8'||right(replace(gen_random_uuid()::text,'-',''),15))::uuid;
    a:=public.pilot_search_begin(u,req,o);
    if i<=5 then
      if not (a ? 'reference') then raise exception 'Expected admission %',i; end if;
      if i=1 and (public.pilot_search_begin(u,req,o)->>'error') is distinct from 'duplicate' then raise exception 'Duplicate admitted'; end if;
      if not public.pilot_search_finish(u,req,o,'not_sent',null) then raise exception 'Finish failed'; end if;
    elsif a->>'error' is distinct from 'limit' or a#>>'{quota,scope}' is distinct from 'minute'
      or coalesce((a#>>'{quota,retryAfterSeconds}')::int,0) not between 1 and 60
      or exists(select from bitirme_ai.calls where request_id=req) then raise exception 'Bad minute limit'; end if;
  end loop;
  update bitirme_ai.calls set accepted_at=t-interval '75 seconds' where owner_id=o;
  insert into bitirme_ai.calls(request_id,owner_id,user_id,accepted_at,state)
    select gen_random_uuid(),o,u,t-interval '90 seconds','SETTLED' from generate_series(1,cap-qty-6);
  insert into bitirme_ai.calls(request_id,owner_id,user_id,accepted_at,state)
    values(gen_random_uuid(),o,u,day_start-interval '1 second','SETTLED');
  a:=public.pilot_search_begin(u,req,o);
  if not (a ? 'reference') or a#>>'{quota,remainingToday}' is distinct from '0'
    then raise exception 'Bad final admission'; end if;
  if not public.pilot_search_finish(u,req,o,'not_sent',null) then raise exception 'Finish failed'; end if;
  req:=(lpad(to_hex(floor(extract(epoch from t)*1000)::bigint),12,'0')||'7abc8'||right(replace(gen_random_uuid()::text,'-',''),15))::uuid;
  a:=public.pilot_search_begin(u,req,o);
  if a#>>'{quota,scope}' is distinct from 'day' or a->>'error' is distinct from 'limit'
    or abs(coalesce((a#>>'{quota,retryAfterSeconds}')::int,-10)-extract(epoch from day_start+interval '24 hours'-clock_timestamp()))>2
    or exists(select from bitirme_ai.calls where request_id=req) then raise exception 'Bad day limit'; end if;
end $test$;
select 'quota_boundaries_passed' as result;
rollback;
