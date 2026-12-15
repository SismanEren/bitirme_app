-- Test project only. Serialize with admissions and undo all fixture changes.
begin;
set local lock_timeout = '3s';
do $test$
declare
  owner_key uuid := gen_random_uuid();
  user_key uuid := gen_random_uuid();
  req uuid := gen_random_uuid();
  retention text;
begin
  perform 1 from bitirme_ai.control where singleton=true for update;
  if not found then raise exception 'Missing pilot control'; end if;
  select command into strict retention from cron.job where jobname='bitirme-ai-retention';
  if position('set paused=true where singleton=true' in retention)=0 or
     position('set paused=true where singleton=true' in pg_get_functiondef(
       'public.pilot_search_begin(uuid,uuid,uuid)'::regprocedure))=0 or
     position('set paused=true where singleton=true' in pg_get_functiondef(
       'public.pilot_search_finish(uuid,uuid,uuid,text,integer)'::regprocedure))=0
  then raise exception 'Unscoped pause'; end if;

  update bitirme_ai.control set paused=false where singleton=true;
  insert into bitirme_ai.calls(request_id,owner_id,user_id,accepted_at)
    values (req,owner_key,user_key,clock_timestamp());
  if public.pilot_search_finish(user_key,req,gen_random_uuid(),'uncertain',null)
    or (select paused from bitirme_ai.control where singleton=true)
    then raise exception 'Non-owner paused pilot'; end if;
  if not public.pilot_search_finish(user_key,req,owner_key,'uncertain',null)
    then raise exception 'Finish failed'; end if;
  if not (select paused from bitirme_ai.control where singleton=true)
    or not exists (select from bitirme_ai.calls where request_id=req and state='UNCERTAIN')
    then raise exception 'Did not pause'; end if;
  if public.pilot_search_finish(user_key,req,owner_key,'ok',42)
    then raise exception 'Overwrote uncertainty'; end if;
  if public.pilot_search_begin(user_key,gen_random_uuid(),owner_key)->>'error' is distinct from 'paused'
    then raise exception 'Missing paused response'; end if;

  update bitirme_ai.control set paused=false where singleton=true;
  req := gen_random_uuid();
  insert into bitirme_ai.calls(request_id,owner_id,user_id,accepted_at)
    values (req,owner_key,user_key,clock_timestamp() - interval '61 seconds');
  if public.pilot_search_begin(user_key,gen_random_uuid(),owner_key)->>'error' is distinct from 'paused'
    then raise exception 'Timeout did not close admission'; end if;
  if not (select paused from bitirme_ai.control where singleton=true)
    or not exists (select from bitirme_ai.calls where request_id=req and state='UNCERTAIN' and result='timeout')
    then raise exception 'Timeout did not persist'; end if;
end $test$;
select 'scoped_pause_passed' as result;
rollback;
