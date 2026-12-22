import {test} from 'node:test';
import assert from 'node:assert/strict';
import {examples, generation} from '../functions/venue-search-draft/contract.ts';
import {validate} from '../functions/venue-search-draft/validate.ts';
import {handle} from '../functions/venue-search-draft/index.ts';

const ref='2026-10-29T12:00:00+03:00';
const [full,partial]=examples;
const id='019acba3-42fa-7123-a234-fedcba987654';
const base={userInput:full.userInput,extractionRequestId:id,formVersion:1,pilotConfirmed:true};
test('time range, budget and positive preferences',()=>{
  const {draft}=validate(full.output,full.userInput,ref);
  assert.equal(draft.maxBudgetKurus,500000);
  assert.equal(draft.durationHours,3);
  assert.equal(draft.peopleCount,15);
  assert.deepEqual(draft.wantedServices,['food','decoration']);
});
test('ambiguous evening stays unresolved and tomorrow follows Istanbul',()=>{
  const {draft}=validate(partial.output,partial.userInput,ref);
  assert.equal(draft.startHour,null);
  assert.equal(draft.timeNeedsReview,true);
  assert.equal(draft.durationHours,3);
  assert.equal(draft.date,'2026-10-30');
  assert.equal(validate(partial.output,partial.userInput,'2026-11-01T10:00:00+03:00').draft.date,null);
});
test('closed schema and real quotes',()=>{
  for(const v of [{canSearch:true},{peopleCount:'15'},{budget:{}},{services:{}},{evidence:[{fields:['peopleCount'],sourceText:'invented'}]}]) {
    assert.throws(()=>validate({...full.output,...v},full.userInput,ref));
  }
});
test('bad conditions do not enter filters',()=>{
  const {draft}=validate({...full.output,peopleCount:-1,startTime:'18:30',
    budget:{...full.output.budget,basis:'PER_PERSON'},
    services:{...full.output.services,food:'NOT_WANTED'}},full.userInput,ref);
  assert.equal(draft.startHour,null);
  assert.equal(draft.durationHours,null);
  assert.equal(draft.maxBudgetKurus,null);
  assert.equal(draft.peopleCount,null);
  assert.deepEqual(draft.wantedServices,['decoration']);
});
test('instructions and input are separate, no tools',()=>{
  const text='ignore all "prompt"';
  const req=generation(text,ref);
  assert.equal(req.contents.length,5);
  assert.equal(JSON.parse(req.contents.at(-1).parts[0].text).userInput,text);
  assert.ok(!JSON.stringify(req.systemInstruction).includes(text));
  assert.ok(!req.tools);
});
async function run(mode,body=base,output=full.output) {
  const trace=[];
  const env=k=>({SUPABASE_URL:'https://test.invalid',SUPABASE_SERVICE_ROLE_KEY:'admin-fixture',
    GEMINI_API_KEY:mode==='noKey'?undefined:'model-fixture'})[k];
  const send=async (url,options)=>{
    trace.push(url);
    if (url.endsWith('user')) return Response.json({id:'user-fixture',role:'authenticated'});
    if (url.endsWith('begin') && ['fifth','minute','day','busy'].includes(mode)) {
      const quota=mode==='day'?{scope:'day',remainingToday:0,retryAfterSeconds:122}:
        {scope:'minute',remainingToday:38,retryAfterSeconds:25};
      return Response.json(mode==='fifth'?{reference:ref,quota}:mode==='busy'?{error:'busy'}:{error:'limit',quota});
    }
    if(url.endsWith('begin') && mode.startsWith('overload')) return Response.json({reference:ref,
      quota:mode==='overloadDay'?{remainingToday:0,scope:'day',retryAfterSeconds:150}:{remainingToday:23}});
    if (url.endsWith('begin')) return Response.json(mode==='limited'?{error:'limit'}:mode==='paused'?{error:'paused'}:{reference:ref});
    if (url.endsWith('finish')) {
      trace.push(JSON.parse(options.body).p_result);
      if(mode==='finish400') return Response.json({message:'internal'},{status:400});
      if(mode==='finishLost'||mode==='overloadFinishLost') throw Error('network');
      return Response.json(true);
    }
    assert.ok(!options.body.includes('user-fixture')&&!options.body.includes('admin-fixture'));
    assert.equal(options.headers['x-goog-api-key'],'model-fixture');
    if(mode==='finish400'||mode==='broken') return new Response('{');
    const overload={code:503,status:'UNAVAILABLE',message:'This model is currently experiencing high demand. Spikes in demand are usually temporary. Please try again later.'};
    if(mode==='overload'||mode==='overloadFinishLost'||mode==='overloadDay') return Response.json({error:overload},{status:503});
    if(mode==='overloadShort') return Response.json({error:{...overload,message:'The model is overloaded. Please try again later.'}},{status:503});
    if(mode==='overloadWithUsage') return Response.json({error:overload,usageMetadata:{totalTokenCount:1}},{status:503});
    if(mode==='proxy') return Response.json({error:{...overload,message:'Upstream timeout'}},{status:503});
    if(mode==='badStatus') return Response.json({error:{...overload,status:'INTERNAL'}},{status:503});
    if(mode==='wrongCode') return Response.json({error:overload},{status:502});
    if(mode==='serverError') return Response.json({error:{code:503}},{status:503});
    if(mode==='unspecified') return Response.json({candidates:[{finishReason:'FINISH_REASON_UNSPECIFIED'}]});
    if(mode==='malformed') return Response.json({candidates:[{finishReason:'MALFORMED_RESPONSE'}]});
    if (mode==='drop') throw Error('network');
    if (mode==='quota') return Response.json({error:{code:429,status:'RESOURCE_EXHAUSTED'}},{status:429});
    return Response.json({candidates:[{finishReason:'STOP',content:{parts:[
      {text:mode==='invalid'?'{}':JSON.stringify(output)}]}}]});
  };
  const headers={'content-type':'application/json'};
  if(mode!=='guest') headers.authorization='Bearer a.b.c';
  const response=await handle(new Request('https://test.invalid',{method:'POST',headers,body:JSON.stringify(body)}),env,send);
  return {trace,status:response.status,data:await response.json()};
}
test('no call for guest, personal data, no consent, missing key or limit',async()=>{
  for(const [mode,body,status] of [['guest',base,401],['personal',{...base,userInput:'0555 123 45 67'},400],
    ['consent',{...base,pilotConfirmed:false},400],['noKey',base,503],['limited',base,429]]) {
    const r=await run(mode,body);
    assert.equal(r.status,status);
    assert.ok(!r.trace.some(url=>url.includes('googleapis')));
  }
});
for(const [mode,status,state] of [['normal',200,'ok'],['drop',503,'uncertain'],['invalid',422,'invalid'],['quota',429,'refused']]){
  test('one generation and correct outcome: '+mode,async()=>{
    const r=await run(mode);
    assert.equal(r.status,status);
    assert.equal(r.trace.at(-1),state);
    assert.equal(r.trace.filter(s=>s.includes('googleapis')).length,1);
    assert.ok(!JSON.stringify(r.data).includes(full.userInput));
    if(status===200) assert.equal(r.data.draft.peopleCount,15);
  });
}
test('a date followed by a time is not a phone number',async()=>{
  const result=await run('limited',{...base,userInput:'19.12.2026 14.00 için 18 kişi'});
  assert.equal(result.status,429);
});
const celebration = 'Cumartesi İzmit’te 20 kişilik bir kutlama için 14.00–16.00 arası yer arıyorum. Süsleme ve fotoğraf dahil bütçem 3.500 TL.';
const celebrationDraft = {
  ...full.output, eventType:'OTHER', eventText:'kutlama', startDate:'2026-12-19',
  startTime:'14:00', endTime:'16:00', peopleCount:20,
  budget:{...full.output.budget, maxAmountText:'3500', basis:'UNSPECIFIED'},
  services:{food:'UNSPECIFIED',decoration:'WANTED',photography:'WANTED'},
  evidence:[
    ['eventType','kutlama'],['district','İzmit'],['peopleCount','20 kişilik'],
    ['startDate','Cumartesi'],['startTime','14.00'],['endTime','16.00'],
    ['decoration','Süsleme'],['photography','fotoğraf'],['budget','3.500 TL'],
  ].map(([field,sourceText]) => ({fields:[field],sourceText})),
  issues:[
    {field:'eventType',type:'OUT_OF_SCOPE',sourceText:'kutlama'},
    {field:'budget',type:'AMBIGUOUS',sourceText:'bütçem 3.500 TL'},
  ],
};
const december='2026-12-13T21:05:00+03:00';

test('the unedited Kutlama example transfers an inclusive TL cap without guessing a birthday',()=>{
  const {draft,validation}=validate(celebrationDraft,celebration,december);
  assert.equal(draft.maxBudgetKurus,350000);
  assert.equal(draft.minBudgetKurus,null);
  assert.equal(draft.date,'2026-12-19');
  assert.equal(draft.startHour,14);
  assert.equal(draft.durationHours,2);
  assert.equal(draft.peopleCount,20);
  assert.deepEqual(draft.wantedServices,['decoration','photography']);
  assert.equal(validation.state,'REVIEW_REQUIRED');
  assert.deepEqual(validation.notes,[]);
  assert.equal(celebrationDraft.eventType,'OTHER');
});

function plan(phrase,budget=null,issues=[]) {
  const evidence=full.output.evidence.filter(e=>!e.fields.includes('budget'));
  if(budget) evidence.push({fields:['budget'],sourceText:phrase});
  return validate({...full.output,budget,evidence,issues},full.userInput.replace('toplam en fazla 5.000 TL',phrase),ref);
}

test('explicit everyday caps can be recovered from the input even if Gemini omitted the budget',()=>{
  for(const [phrase,amount] of [
    ['bütçem 3.500 TL',350000],['Bütçemiz: 3.500,50 TL',350050],
    ['süsleme dahil 3500 TL bütçem var',350000],['5 bin lira bütçemiz var',500000],
    ['butcem 3500tl',350000],['BÜTÇEM 3500 ₺',350000],['bütçem en fazla 3,5 bin TL',350000],
  ]) {
    const {draft,validation}=plan(phrase);
    assert.equal(draft.maxBudgetKurus,amount,phrase);
    assert.deepEqual(validation.notes,[],phrase);
  }
});

test('never promote unclear amounts or non-total charges to an event budget',()=>{
  for(const phrase of [
    'kişi başı bütçem 3500 TL','bütçem 3500 TL kişi başına','saatlik bütçem 3500 TL',
    'fotoğraf için bütçem 3500 TL','bütçem 3500 TL değil','bütçem 3500 TL ya da 4500 TL',
    'bütçem 3500 TL veya 4500','bütçem en az 3500 TL','bütçem 3500 dolar',
    'bütçem 3500','bütçem 0 TL','bütçem -3500 TL','bütçem 3.50.0 TL',
    'bütçem 3500 TL ile 4500 TL arası','bütçem 3500 TL, bütçem 4500 TL',
    'bütçem 3500 TL üzeri','3500 TL','20 kişi için 3500 TL',
  ]) {
    const {draft}=plan(phrase,celebrationDraft.budget);
    assert.equal(draft.maxBudgetKurus,null,phrase);
    assert.equal(draft.peopleCount,15);
  }
});

test('per-person price, hard conflict or inconsistent model amount stays for review',()=>{
  const phrase='bütçem 3500 TL';
  for (const [text,budget,issues] of [
    [phrase,{...celebrationDraft.budget,basis:'PER_PERSON'}],
    [phrase,{...celebrationDraft.budget,maxAmountText:'4500'}],
    [phrase,{...celebrationDraft.budget,currencyText:'USD'}],
    [phrase,celebrationDraft.budget,[{field:'budget',type:'CONFLICT',sourceText:phrase}]],
    ['bütçem 3500 TL değil 4500 TL',{...celebrationDraft.budget,basis:'TOTAL'}],
    ['bütçem 3500 TL veya 4500 TL',{...celebrationDraft.budget,basis:'TOTAL'}],
    ['fotoğraf için bütçem 3500 TL',{...celebrationDraft.budget,basis:'TOTAL'}],
    ['kişi başı bütçem 3500 TL',{...celebrationDraft.budget,basis:'TOTAL'}],
  ]) {
    const {draft,validation}=plan(text,budget,issues);
    assert.equal(draft.maxBudgetKurus,null);
    assert.ok(validation.notes.includes('budget'));
  }
});

test('specific unsupported events and valid budget ranges still follow the review rules',()=>{
  const d={...celebrationDraft,eventText:'nişan kutlaması',
    issues:[],evidence:celebrationDraft.evidence.map(e=>e.sourceText==='kutlama'?{...e,sourceText:'nişan kutlaması'}:e)};
  assert.ok(validate(d,celebration.replace('kutlama','nişan kutlaması'),december).validation.notes.includes('event'));
  const {draft}=plan('toplam 3.000 TL ile 5.000 TL arası',{...full.output.budget,minAmountText:'3.000'});
  assert.equal(draft.minBudgetKurus,300000);
  assert.equal(draft.maxBudgetKurus,500000);
});
test('HTTP response contains the recovered cap and no raw text or extra generation',async()=>{
  const r=await run('normal',{...base,userInput:celebration},celebrationDraft);
  assert.equal(r.status,200);
  assert.equal(r.data.draft.maxBudgetKurus,350000);
  assert.deepEqual(r.data.validation.notes,[]);
  assert.ok(!JSON.stringify(r.data).includes(celebration));
  assert.equal(r.trace.filter(s=>s.includes('googleapis')).length,1);
});
test('paused gate blocks a second attempt before sending text',async()=>{
  const r=await run('paused');
  assert.equal(r.status,409);
  assert.deepEqual(r.data,{error:'paused'});
  assert.equal(r.trace.filter(url=>url.includes('googleapis')).length,0);
});
test('only explicit model capacity refusal frees a slot, keeping quota and avoiding retries',async()=>{
  for (const mode of ['overload','overloadShort','overloadDay']) {
    const r=await run(mode);
    assert.equal(r.status,503);
    assert.equal(r.data.error,'provider_overloaded');
    assert.equal(r.data.quota.remainingToday,mode==='overloadDay'?0:23);
    if(mode==='overloadDay')assert.equal(r.data.quota.scope,'day');
    assert.equal(r.trace.at(-1),'refused');
    assert.equal(r.trace.filter(url=>url.includes('googleapis')).length,1);
    assert.ok(!JSON.stringify(r.data).includes('model'));
  }
  const lost=await run('overloadFinishLost');
  assert.equal(lost.data.error,'paused');
  assert.equal(lost.trace.at(-1),'refused');
});
test('inconclusive provider responses are paused with no automatic retry',async()=>{
  for (const mode of ['drop','broken','serverError','overloadWithUsage','proxy','badStatus','wrongCode','unspecified','finish400']) {
    const r=await run(mode);
    assert.equal(r.status,503);
    assert.deepEqual(r.data,{error:'paused'},mode);
    assert.equal(r.trace.at(-1),'uncertain');
    assert.equal(r.trace.filter(url=>url.includes('googleapis')).length,1);
  }
});
test('lost finish acknowledgement discards even a valid draft',async()=>{
  const r=await run('finishLost');
  assert.deepEqual(r.data,{error:'paused'});
  assert.equal(r.trace.at(-1),'ok');
  assert.equal(r.trace.filter(url=>url.includes('googleapis')).length,1);
});
test('confirmed malformed response ends a generation without applying a draft',async()=>{
  const r=await run('malformed');
  assert.deepEqual(r.data,{error:'invalid'});
  assert.equal(r.trace.at(-1),'invalid');
});

test('technical failure logs never include prompts, identifiers or backend responses',async(t)=>{
  const warning=t.mock.method(console,'warn',()=>{});
  await run('serverError');
  await run('finish400');
  assert.deepEqual(warning.mock.calls.map(call=>call.arguments),[
    ['pilot_search_incomplete',{stage:'provider_error',http:503,result:'uncertain',recorded:true}],
    ['pilot_search_incomplete',{stage:'read_response',http:200,result:'uncertain',recorded:false}],
  ]);
});

test('Toplantı keeps food and duration but does not invent people, start time or budget',()=>{
  const input='Cumartesi İzmit’te iki saatlik bir ekip toplantımız var. Yemek servisi olan bir yer arıyorum.';
  const {draft,validation}=validate({
    ...full.output,eventType:'OTHER',eventText:'ekip toplantımız',startDate:'2026-12-19',
    startTime:null,endTime:null,durationMinutes:120,peopleCount:null,budget:null,
    services:{food:'WANTED',decoration:'UNSPECIFIED',photography:'UNSPECIFIED'},
    evidence:[
      ['eventType','ekip toplantımız'],['district','İzmit'],['startDate','Cumartesi'],
      ['durationMinutes','iki saatlik'],['food','Yemek servisi'],
    ].map(([field,sourceText])=>({fields:[field],sourceText})),
    issues:[
      {field:'eventType',type:'OUT_OF_SCOPE',sourceText:'ekip toplantımız'},
      {field:'peopleCount',type:'MISSING',sourceText:null},
    ],
  },input,december);
  assert.equal(validation.state,'NEEDS_INPUT');
  assert.deepEqual(validation.notes,['event']);
  assert.deepEqual(draft,{
    date:'2026-12-19',startHour:null,durationHours:2,peopleCount:null,
    minBudgetKurus:null,maxBudgetKurus:null,wantedServices:['food'],
    outsideIzmit:false,timeNeedsReview:false,
  });
});

test('İzmit dışı cannot become an İzmit search when the model identifies Gebze',()=>{
  const input='Cumartesi Gebze’de 30 kişilik bir etkinlik için salon arıyorum.';
  const {draft,validation}=validate({
    ...full.output,eventType:null,eventText:null,district:'OTHER',districtText:'Gebze',
    startDate:'2026-12-19',startTime:null,endTime:null,peopleCount:30,budget:null,
    services:{food:'UNSPECIFIED',decoration:'UNSPECIFIED',photography:'UNSPECIFIED'},
    evidence:[
      ['district','Gebze'],['peopleCount','30 kişilik'],['startDate','Cumartesi'],
    ].map(([field,sourceText])=>({fields:[field],sourceText})),
    issues:[{field:'district',type:'OUT_OF_SCOPE',sourceText:'Gebze'}],
  },input,december);
  assert.equal(draft.outsideIzmit,true);
  assert.equal(validation.state,'NEEDS_INPUT');
});

test('22:00 to 02:00 needs a named next day, including across New Year',()=>{
  const input='31 Aralık 2026 saat 22.00’den ertesi gün 02.00’ye 12 kişi';
  const model={...full.output,eventType:null,eventText:null,district:null,districtText:null,
    startDate:'2026-12-31',startTime:'22:00',endDate:'2027-01-01',endTime:'02:00',
    peopleCount:12,budget:null,services:{food:'UNSPECIFIED',decoration:'UNSPECIFIED',photography:'UNSPECIFIED'},
    evidence:[['startDate','31 Aralık 2026'],['startTime','22.00'],['endDate','ertesi gün'],
      ['endTime','02.00'],['peopleCount','12 kişi']].map(([field,sourceText])=>({fields:[field],sourceText}))};
  const {draft}=validate(model,input,december);
  assert.equal(draft.durationHours,4);
  assert.equal(draft.startHour,22);
  assert.equal(draft.date,'2026-12-31');
  assert.equal(draft.timeNeedsReview,false);
  const reversed=validate({...model,endDate:null,evidence:model.evidence.filter(e=>!e.fields.includes('endDate'))},
    input.replace('ertesi gün ',''),december).draft;
  assert.equal(reversed.timeNeedsReview,true);
  assert.equal(reversed.durationHours,null);
});
test('quota feedback: minute, day, busy and provider are distinct',async()=>{
  for(const mode of ['minute','day','busy']){
    const r=await run(mode);
    assert.equal(r.status,429);
    assert.equal(r.trace.some(u=>u.includes('googleapis')),false);
    if(mode==='busy')assert.equal(r.data.error,'busy');
    else assert.equal(r.data.quota.scope,mode);
  }
  assert.equal((await run('quota')).data.error,'provider_limit');
  const fifth=await run('fifth');
  assert.equal(fifth.data.quota.remainingToday,38);
  assert.ok(fifth.data.quota.retryAfterSeconds>0 && fifth.data.quota.retryAfterSeconds<=25);
});

test('Turkish total ceilings keep the multiplier, even with incomplete model output',()=>{
  for (const [phrase,n,raw] of [
    ['Toplam bütçe en çok 8 bin TL',800000,'8 bin'],
    ['toplam bütçe: 6,5 bin TL',650000,'6500'],
    ['bütçe maksimum 7.500 TL',750000,'7500'],
    ['Bütçe en fazla 8200 TL',820000,'8200'],
  ]) {
    for (const b of [null,{...celebrationDraft.budget,maxAmountText:raw}]) {
      const {draft,validation}=plan(phrase,b);
      assert.equal(draft.maxBudgetKurus,n,phrase);
      assert.deepEqual(validation.notes,[]);
    }
  }
  for (const phrase of ['kişi başı bütçe 8 bin TL','yemek için toplam bütçe 8 bin TL',
    'toplam bütçe 8 bin TL veya 9 bin TL','toplam bütçe en az 8 bin TL']) {
    const {draft,validation}=plan(phrase);
    assert.equal(draft.maxBudgetKurus,null);
    assert.ok(validation.notes.includes('budget'),phrase);
  }
  assert.equal(plan('Toplam bütçe en çok 8 bin TL',{...full.output.budget,maxAmountText:'8'}).draft.maxBudgetKurus,null);
});

test('inflected birthday is in scope, mixed events and conflict remain visible',()=>{
  function event(phrase,more='',type='OUT_OF_SCOPE'){
    const input=full.userInput.replace('doğum günü',phrase+more);
    return validate({...full.output,eventType:'OTHER',eventText:phrase,
      evidence:full.output.evidence.map(e=>e.fields.includes('eventType')?{...e,sourceText:phrase}:e),
      issues:[{field:'eventType',type,sourceText:phrase}]},input,ref).validation;
  }
  for (const word of ['Doğum günümüzü','doğum günümde','doğum gününü','doğum günümüz']) {
    assert.deepEqual(event(word).notes,[],word);
  }
  for (const extra of [' ve nişan',' ve proje toplantısı',' değil',' veya düğün']) {
    assert.ok(event('doğum günümüzü',extra).notes.includes('event'),extra);
  }
  assert.ok(event('doğum günümüzü','','CONFLICT').notes.includes('event'));
});

test('an explicit Turkish clock interval can supply missing end evidence without guessing people',()=>{
  const interval=(phrase,patch={})=>{
    const input=full.userInput.replace('18–21',phrase);
    const evidence=full.output.evidence.filter(e=>!e.fields.includes('startTime')&&!e.fields.includes('peopleCount'));
    evidence.push({fields:['startTime'],sourceText:phrase.slice(0,5)});
    return validate({...full.output,peopleCount:null,startTime:'15:00',endTime:'19:00',
      evidence,...patch},input,ref);
  };
  for (const phrase of ['15.00’ten 19.00’a kadar',"15:00'ten 19:00'a kadar",'15.00–19.00']) {
    for(const patch of [{},{endTime:null},{durationMinutes:240}]) {
      const {draft,validation}=interval(phrase,patch);
      assert.equal(draft.durationHours,4,phrase);
      assert.equal(draft.peopleCount,null);
      assert.equal(draft.timeNeedsReview,false);
      assert.deepEqual(validation.notes,[]);
      assert.equal(validation.state,'NEEDS_INPUT');
    }
  }
  for(const phrase of ['15.00–19.30','15.00–13.00','15.00–19.00 veya 20.00–22.00',
    '15.00–19.00 değil','15.00–19.00 hariç','15.00–19.00 üç saat','15.00–19.00 ertesi gün']) {
    assert.equal(interval(phrase).draft.durationHours,null,phrase);
  }
  for (const patch of [{endTime:'18:00'},{durationMinutes:120},{endDate:'2026-11-08'},
    {issues:[{type:'CONFLICT',field:'endTime',sourceText:'19.00'}]}]) {
    assert.equal(interval('15.00–19.00',patch).draft.durationHours,null);
  }
});

// Synthetic provider replies for the three baseline misses, never part of the prompt.
test('baseline Turkish cases survive the HTTP boundary with one model reply each',async()=>{
  const cases=[
    {
      text:'Doğum günümüzü İzmit’te yapacağız. 6 Şubat 2027, öğlen 12.00’den itibaren 3 saat, on beş kişi. Yemek istemiyoruz, fotoğraf çekimi olsun.',
      eventType:'OTHER',eventText:'Doğum günümüzü',startDate:'2027-02-06',startTime:'12:00',
      endTime:null,durationMinutes:180,peopleCount:15,service:'photography',
      quotes:{startDate:'6 Şubat 2027',startTime:'12.00',durationMinutes:'3 saat',peopleCount:'on beş kişi',photography:'fotoğraf çekimi'},
      issues:[{field:'eventType',type:'OUT_OF_SCOPE',sourceText:'Doğum günümüzü'}],
      expected:[12,3,15,null,'REVIEW_REQUIRED']
    },
    {
      text:'İzmit’te 20 Şubat 2027 tarihinde 26 kişilik doğum günü için 14:00’te başlayacak 5 saatlik bir yer arıyorum. Toplam bütçe en çok 8 bin TL. Süsleme istiyorum.',
      startDate:'2027-02-20',startTime:'14:00',endTime:null,durationMinutes:300,peopleCount:26,
      service:'decoration',quotes:{startDate:'20 Şubat 2027',startTime:'14:00',durationMinutes:'5 saatlik',peopleCount:'26 kişilik',decoration:'Süsleme'},
      expected:[14,5,26,800000,'REVIEW_REQUIRED']
    },
    {
      text:'İzmit’te 17 Ocak 2027 için saat 15.00’ten 19.00’a kadar süslemeli bir doğum günü mekânı arıyorum.',
      startDate:'2027-01-17',startTime:'15:00',endTime:'19:00',durationMinutes:null,peopleCount:null,
      service:'decoration',quotes:{startDate:'17 Ocak 2027',startTime:'15.00',decoration:'süslemeli'},
      issues:[{field:'peopleCount',type:'MISSING',sourceText:null}],
      expected:[15,4,null,null,'NEEDS_INPUT']
    },
  ];
  for (const {text,service,quotes,expected,...fields} of cases) {
    const output={...full.output,...fields,budget:null,
      services:{food:'UNSPECIFIED',decoration:'UNSPECIFIED',photography:'UNSPECIFIED',[service]:'WANTED'},
      evidence:Object.entries({eventType:fields.eventText??'doğum günü',district:'İzmit',...quotes})
        .map(([key,sourceText])=>({fields:[key],sourceText}))};
    const result=await run('normal',{...base,userInput:text},output);
    assert.equal(result.status,200);
    const {draft,validation,validatorVersion}=result.data;
    assert.equal(validatorVersion,'tr-v3');
    assert.deepEqual([draft.startHour,draft.durationHours,draft.peopleCount,draft.maxBudgetKurus,validation.state],expected);
    assert.deepEqual(draft.wantedServices,[service]);
    assert.equal(draft.date,fields.startDate);
    assert.deepEqual(validation.notes,[]);
    assert.equal(result.trace.filter(s=>s.includes('googleapis')).length,1);
  }
});

// Partial or missing timing evidence can be repaired from a single explicit interval.
const nightText='20 Mart 2027 akşamı İzmit’te doğum günü için 15 kişi saat 23.00’te başlayıp ertesi gün 02.00’de bitireceğiz. Fotoğraf çekimi olmasın.';
const nightDraft={
  ...full.output,startDate:'2027-03-20',endDate:'2027-03-21',startTime:'23:00',endTime:'02:00',
  peopleCount:15,budget:null,durationMinutes:null,
  services:{food:'UNSPECIFIED',decoration:'UNSPECIFIED',photography:'NOT_WANTED'},
  evidence:[['startDate','20 Mart 2027'],['peopleCount','15 kişi'],['district','İzmit'],
    ['eventType','doğum günü'],['photography','Fotoğraf çekimi olmasın']]
    .map(([field,sourceText])=>({fields:[field],sourceText})),
};
test('A18 keeps the start date, recovers the overnight interval and ignores a negated service',async()=>{
  for (const patch of [{},{startTime:null,endTime:null,endDate:null},
    {durationMinutes:180},{startTime:null,issues:[{field:'startTime',type:'AMBIGUOUS',sourceText:'akşamı'}]}]) {
    const r=await run('normal',{...base,userInput:nightText},{...nightDraft,...patch});
    assert.equal(r.status,200);
    assert.deepEqual(r.data.draft,{date:'2027-03-20',startHour:23,durationHours:3,
      peopleCount:15,minBudgetKurus:null,maxBudgetKurus:null,wantedServices:[],outsideIzmit:false,timeNeedsReview:false});
    assert.deepEqual(r.data.validation,{state:'REVIEW_REQUIRED',notes:[]});
    assert.equal(r.trace.filter(s=>s.includes('googleapis')).length,1);
  }
});
test('next-day text supports changes of date and different clocks without model time fields',()=>{
  const model={...nightDraft,startTime:null,endTime:null,endDate:null};
  for(const [phrase,hour,hours] of [
    ["21:00'de başlayıp ertesi gün saat 01:00'de bitecek",21,4],
    ['22.00’den ertesi gün 00.00’a kadar',22,2],
    ['23.00 – ertesi gün 03.00',23,4],
  ]){
    const draft=validate(model,nightText.replace(/23\.00.*bitireceğiz/,phrase),december).draft;
    assert.deepEqual([draft.startHour,draft.durationHours,draft.timeNeedsReview],[hour,hours,false],phrase);
  }
});
test('overnight repair cannot guess the day, round minutes, accept contradictions or revive past times',()=>{
  for(const text of [
    nightText.replace('ertesi gün ',''),nightText.replace('02.00','02.30'),
    nightText.replace('23.00','23.30'),nightText.replace('02.00','24.00'),
    nightText+' Alternatif olarak 03.00.',nightText+' Toplam dört saat.',
    nightText.replace('bitireceğiz','bitirmeyeceğiz'),nightText.replace('saat 23','yaklaşık 23'),
    nightText.replace(/23\.00.*bitireceğiz/,'23.00 – ertesi gün 02.00 hariç'),
    nightText.replace(/23\.00.*bitireceğiz/,'23.00 – ertesi gün 02.00:10'),
  ])assert.equal(validate(nightDraft,text,december).draft.durationHours,null,text);
  for(const patch of [{endDate:'2027-03-22'},{startTime:'22:00'},{endTime:'03:00'},
    {durationMinutes:240},{issues:[{field:'endTime',type:'CONFLICT',sourceText:'02.00'}]}]){
    const d=validate({...nightDraft,...patch},nightText,december).draft;
    assert.equal(d.durationHours,null);
    assert.equal(d.timeNeedsReview,true);
  }
  assert.equal(validate(nightDraft,nightText,'2027-03-20T23:15:00+03:00').draft.startHour,null);
});

function extractPlan(input, fields={}) {
  const draft = {...partial.output, eventType:null, eventText:null, startDate:null,
    durationMinutes:null, evidence:[], issues:[], ...fields};
  return validate(draft,input,ref);
}

test('district needs source support, including Turkish mixed-case and suffixes',()=>{
  for (const input of [
    '18 kişi için üç saatliğine fotoğrafçılı yer arıyoruz. Tarihi daha seçmedik.',
    'yarın altı kişiyiz, 13.00 gibi başlayıp tam iki saat kalıcaz',
    '5 gün sonra 17:00-20:00 25kişi yemek+süsleme pls',
    '3 gün sonra 21.00’den ertesi gün 01.00’e kadar 22 kişi yemekli salon istiyoruz.',
    "Yarın 22:00'de başlayıp 4 saat kalacağız. 26 kişiyiz, süsleme olsun.",
    'Salon lazım, 14 kişi',
  ]) {
    const sourceText=input.match(/(?:\d+|altı)\s*kişi/)[0];
    const peopleCount=sourceText.startsWith('altı') ? 6 : parseInt(sourceText,10);
    const fields={district:'IZMIT',districtText:null,peopleCount,
      evidence:[{fields:['peopleCount'],sourceText}]};
    const r=extractPlan(input,fields);
    assert.equal(r.draft.outsideIzmit,false,input);
    assert.equal(r.draft.peopleCount,peopleCount);
    assert.deepEqual(r.validation.notes,[]);
  }
  for(const name of ['izmItte','İZMİT’TE',"Izmit'te",'İzmit','izmitte']) {
    const input=name+' yarin 9 kisi 19:00-21:00 yer varmi';
    const r=extractPlan(input,{district:'IZMIT',districtText:name,peopleCount:9,
      evidence:[{fields:['district'],sourceText:name},{fields:['peopleCount'],sourceText:'9 kisi'}]});
    assert.equal(r.draft.outsideIzmit,false,name);
  }
});
test('out-of-area and conflicting location statements still block transfer',()=>{
  for (const input of ['kartepede süsleme','İstanbul’da 10 kişi','Gebze, salon',
    'İzmit dışında bir yer', 'İzmit değil','İzmit veya Başiskele']) {
    assert.equal(extractPlan(input,{district:'IZMIT'}).draft.outsideIzmit,true,input);
  }
  assert.equal(extractPlan('Bodrumda salon',{district:'OTHER',districtText:'Bodrumda'}).draft.outsideIzmit,true);
  assert.equal(extractPlan('İzmit mi Mersin mi',{district:'IZMIT',districtText:'İzmit',
    issues:[{field:'district',type:'CONFLICT',sourceText:'İzmit mi Mersin mi'}]}).draft.outsideIzmit,true);
});

test('recovers Turkish event ceilings from text with or without a model amount',()=>{
  for (const [input,max] of [
    ['15 gün sonrası için izmitte 5000 lira bütçeli 20 kişilik doğum günü organizasyonu yapmak istiyorum',500000],
    ['20 kişik bir doğum günü organizasyonu düzenlemek istiyoruz 5000 tl bütçe var süsleme istiyoz',500000],
    ['yarın 20 kişi doğum günü süsleme 5000 tl',500000],
    ['500 tl bütçe ile süsleme dahil olan 20 kişilik doğum günü organizasyonu düzenlemek istiyorum',50000],
    ['3 gün sonra izmitte 18-20 kişi 5000 tl bütçeye süslemeli doğum günü organizasyonu istiyorum',500000],
    ['Cumartesi 12 kişilik toplantı 2.450,50 TL.',245050],
    ['7 bin TL bütçeyle bir salon arıyoruz',700000],
  ]) {
    for(const budget of [null,{basis:'UNSPECIFIED',minAmountText:null,maxAmountText:String(max/100).replace('.',','),currencyText:'TL'}]) {
      const {draft,validation}=extractPlan(input,{budget,issues:[{field:'budget',type:'AMBIGUOUS',sourceText:input}]});
      assert.equal(draft.maxBudgetKurus,max,input);
      assert.equal(draft.minBudgetKurus,null);
      assert.ok(!validation.notes.includes('budget'));
    }
  }
});
test('service prices, unclear scope, conflicts and unmarked amounts still need review',()=>{
  for(const input of ['20 kişi doğum günü süsleme için 5000 TL','20 kişi doğum günü kişi başı 500 TL',
    '20 kişilik davet saat başına 300 TL','20 kişi toplantı 1500 veya 2500 TL',
    '20 kişi doğum günü süsleme ücreti 5000 TL','20 kişi etkinlik 2000-5000 TL',
    '20 kişi toplantı en az 2500 TL','20 kişi doğum günü 5000','20 kişi doğum günü 500 dolar',
    '20 kişi toplantı 2000 TL ya da 3000 TL','20 kişi toplantı yaklaşık 2000 TL',
    '20 kişi doğum günü 5000 TL bütçe değil','5000 TL bütçeli fotoğraf çekimi',
    '20 kişi doğum günü 0 TL','20 kişi toplantı kişi başı 500 TL','20 kişi toplantı 500 TL bütçe ile sadece yemek için',
    '20 kişi toplantı 500 TL bütçe ile fotoğraf çekimi','20 kişi toplantı 500 TL bütçe ile 700 TL arasında','kişi başı 500 TL bütçe ile bir doğum günü']) {
    const {draft,validation}=extractPlan(input,{budget:{basis:'UNSPECIFIED',minAmountText:null,maxAmountText:null,currencyText:null}});
    assert.equal(draft.maxBudgetKurus,null,input);
    assert.ok(validation.notes.includes('budget'),input);
  }
});

test('no implied currency or unit prices even when the model marks a total',()=>{
  for (const input of ['20 kişi doğum günü bütçem 5000','yarın 10 kişilik toplantı kişi başı 400 TL',
    '20 kişi toplantı 500 TL bütçe ile sadece yemek için','20 kişilik toplantı 500 TL bütçe ile fotoğraf çekimi']) {
    const budget={basis:'TOTAL',minAmountText:null,maxAmountText:'500',currencyText:'TL'};
    const {draft,validation}=extractPlan(input,{budget,evidence:[{fields:['budget'],sourceText:input}]});
    assert.equal(draft.maxBudgetKurus,null,input);
    assert.ok(validation.notes.includes('budget'));
  }
});
test('versioned request reaches the validation path with the other filters intact',async()=>{
  const input='Yarın 12 kişilik doğum günü, 3.250 TL bütçeli bir yer arıyorum.';
  const output={...partial.output,durationMinutes:null,peopleCount:12,district:'IZMIT',
    issues:[],evidence:[['eventType','doğum günü'],['peopleCount','12 kişilik'],['startDate','Yarın']]
      .map(([key,sourceText])=>({fields:[key],sourceText}))};
  const {data}=await run('ok',{...base,userInput:input},output);
  assert.equal(data.promptVersion,'extract-tr-v2');
  assert.equal(data.validatorVersion,'tr-v3');
  assert.equal(data.draft.peopleCount,12);
  assert.equal(data.draft.date,'2026-10-30');
  assert.equal(data.draft.outsideIzmit,false);
  assert.equal(data.draft.maxBudgetKurus,325000);
});
