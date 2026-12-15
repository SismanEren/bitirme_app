import {generation,modelId,promptVersion,schemaVersion} from './contract.ts';
import {validate} from './validate.ts';

const reply = (status:number, body:unknown) => Response.json(body,{
  status,headers:{'Cache-Control':'no-store'},
});
const fail = (error:string,status=503) => reply(status,{error});

// Only completed, documented generation outcomes. An unknown finish reason,
// a partial response or a transport error must never free a pilot slot.
const terminalReasons=new Set([
  'STOP','MAX_TOKENS','SAFETY','RECITATION','LANGUAGE','OTHER','BLOCKLIST',
  'PROHIBITED_CONTENT','SPII','MALFORMED_FUNCTION_CALL','UNEXPECTED_TOOL_CALL',
  'TOO_MANY_TOOL_CALLS','MISSING_THOUGHT_SIGNATURE','MALFORMED_RESPONSE',
  'ESCALATION','PUP_LIMITED_DISABLED',
]);

// Direct Gemini generateContent response only (redirects disabled). A bare 503,
// timeout, mixed generation/error or an unknown failure remains inconclusive.
function capacityRefusal(res:Response,data:unknown) {
  if (res.status!==503 || res.redirected ||
      !/^application\/json\b/i.test(res.headers.get('content-type')??'') ||
      !data || typeof data!=='object' || Object.keys(data).length!==1 || !('error' in data)) return false;
  const error=data.error as {code?:unknown,status?:unknown,message?:unknown}|null;
  return error?.code===503 && error.status==='UNAVAILABLE' &&
    typeof error.message==='string' &&
    /^(?:This model is currently experiencing high demand|(?:The|This) model is (?:currently )?overloaded)\.(?: Spikes in demand are usually temporary\.)?(?: Please try again later\.)?$/i.test(error.message.trim());
}

export async function handle(req: Request, env:(key:string)=>string|undefined, send=fetch) {
  const deadline = performance.now()+60000;
  const url=env('SUPABASE_URL');
  const admin=env('SUPABASE_SERVICE_ROLE_KEY')??'';
  const key=env('GEMINI_API_KEY')?.trim();
  if (req.method!=='POST') return fail('method',405);
  if (!url || !admin) return fail('configuration');
  const auth=req.headers.get('authorization')??'';
  if (!/^Bearer [\w-]+\.[\w-]+\.[\w-]+$/i.test(auth)) return fail('login',401);
  if (!req.headers.get('content-type')?.startsWith('application/json') ||
      Number(req.headers.get('content-length'))>8192) return fail('input',400);
  const body=await req.json().catch(()=>null);
  const {extractionRequestId:id,formVersion,userInput}=body??{};
  if (typeof id!=='string'|| !/^[a-f0-9]{8}-[a-f0-9]{4}-7[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(id)
      || !Number.isSafeInteger(formVersion) || formVersion<1 || typeof userInput!=='string'
      || !userInput.trim() || userInput.length>1000 || body.pilotConfirmed!==true) return fail('input',400);
  if (/@|(?:\+?\d[\s().-]*){10,}/.test(userInput.replace(/\b\d{1,2}[.\/-]\d{1,2}[.\/-]\d{4}\b/g,' '))) return fail('personal',400);
  const signal=(max:number)=>AbortSignal.timeout(Math.max(1,Math.floor(Math.min(max,deadline-performance.now()))));
  try {
    const login=await send(url+'/auth/v1/user',{headers:{apikey:admin,authorization:auth},signal:signal(5000),redirect:'error'});
    if (!login.ok) return fail('login',401);
    const user=await login.json();
    if (!user.id || user.is_anonymous || user.role!=='authenticated') return fail('login',401);
    if (!key) return fail('not_configured');
    const claim={p_id:id,p_user:user.id,p_owner:crypto.randomUUID()};
    async function rpc(name:string,params:object) {
      const res=await send(url+'/rest/v1/rpc/pilot_search_'+name,{method:'POST',redirect:'error',
        headers:{apikey:admin,Authorization:'Bearer '+admin,'Content-Type':'application/json'},
        body:JSON.stringify({...claim,...params}),signal:signal(5000)});
      if (!res.ok) throw new Error('gate');
      return res.json();
    }
    const gate=await rpc('begin',{});
    const admittedAt=performance.now();
    function quotaInfo() {
      const q=gate.quota;
      if (!q || !Number.isInteger(q.remainingToday)) return undefined;
      const remainingToday=q.remainingToday;
      if (!['minute','day'].includes(q.scope) || !Number.isInteger(q.retryAfterSeconds)) return {remainingToday};
      const retryAfterSeconds=q.retryAfterSeconds-Math.floor((performance.now()-admittedAt)/1000);
      return retryAfterSeconds>0 ? {remainingToday,scope:q.scope,retryAfterSeconds} : {remainingToday};
    }
    if (gate.error==='limit') return reply(429,{error:'limit',quota:quotaInfo()});
    if (gate.error) return fail(gate.error,gate.error==='busy'?429:409);
    if (typeof gate.reference!=='string') return fail('gate');
    let result='not_sent', response=fail('unavailable'), tokens:number|null=null;
    let stage='prepare', http:number|null=null;
    try {
      const request=JSON.stringify(generation(userInput,gate.reference));
      if (performance.now()+6000<deadline) {
        result='uncertain';
        stage='transport';
        const res=await send('https://generativelanguage.googleapis.com/v1beta/models/'+modelId+':generateContent',{
          method:'POST',redirect:'error',signal:signal(deadline-performance.now()-5500),
          headers:{'x-goog-api-key':key,'Content-Type':'application/json'},body:request,
        });
        http=res.status;
        stage='read_response';
        const data=await res.json();
        stage=res.ok?'unknown_finish':'provider_error';
        const count=data?.usageMetadata?.totalTokenCount;
        if (Number.isInteger(count) && count>=0 && count<=2147483647) tokens=count;
        if (!res.ok) {
          const status=data?.error?.status;
          if (capacityRefusal(res,data)) {
            result='refused';
            response=reply(503,{error:'provider_overloaded',quota:quotaInfo()});
          } else if (data?.error?.code===res.status && [400,401,403,404,429].includes(res.status) &&
              ['INVALID_ARGUMENT','UNAUTHENTICATED','PERMISSION_DENIED','NOT_FOUND','RESOURCE_EXHAUSTED'].includes(status)) {
            result='refused';
            response=fail(res.status===429?'provider_limit':'provider_config',res.status===429?429:503);
          }
        } else {
          const c=data?.candidates?.[0];
          const blocked=['SAFETY','OTHER','BLOCKLIST','PROHIBITED_CONTENT','IMAGE_SAFETY']
            .includes(data?.promptFeedback?.blockReason) && !data?.candidates?.length;
          if (blocked || (Array.isArray(data?.candidates) && data.candidates.length===1 && terminalReasons.has(c?.finishReason))) {
            stage='terminal';
            result='invalid';
            response=fail('invalid',422);
            if (c?.finishReason==='STOP' && data.candidates.length===1 && Array.isArray(c.content?.parts)) {
              const parts=c.content.parts.filter((p:{thought?:boolean})=>!p.thought);
              if (parts.length===1 && typeof parts[0].text==='string' && !parts[0].functionCall) {
                const checked=validate(JSON.parse(parts[0].text),userInput,gate.reference);
                response=reply(200,{extractionRequestId:id,formVersion,modelId,promptVersion,schemaVersion,
                  referenceDateTime:gate.reference,timeZone:'Europe/Istanbul',quota:quotaInfo(),...checked});
                result='ok';
              }
            }
          }
        }
      }
    } catch { /* Never log provider payloads. Preserve the last known dispatch state. */ }
    // Never log request IDs, prompts, provider bodies, exceptions or credentials.
    // Never retry generation if the final database acknowledgement is lost.
    const finished=await rpc('finish',{p_result:result,p_tokens:tokens}).catch(()=>false);
    if (finished!==true || result==='uncertain') {
      console.warn('pilot_search_incomplete',{stage,http,result,recorded:finished===true});
      return fail('paused');
    }
    if (performance.now()>=deadline) return fail('unavailable');
    return response;
  } catch { return fail('unavailable'); }
}

if (typeof Deno !== 'undefined') Deno.serve((request:Request)=>handle(request,(name)=>Deno.env.get(name)));
