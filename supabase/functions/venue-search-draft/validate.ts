import {schema} from './contract.ts';

// This walker implements only the keywords in the project's closed v1 schema.
type Rule = {type: string|string[], enum?: unknown[], properties?: Record<string, Rule>, items?: Rule};
function matches(r: Rule, v: unknown): boolean {
  const kind = v === null ? 'null' : Array.isArray(v) ? 'array' :
    Number.isSafeInteger(v) ? 'integer' : typeof v;
  if (![r.type].flat().includes(kind) || (r.enum && !r.enum.includes(v))) return false;
  if (v === null) return true;
  if (typeof v === 'string') return v.length <= 1000;
  if (Array.isArray(v)) return v.length <= 32 && v.every(item => matches(r.items!,item));
  if (kind !== 'object') return true;
  const props = r.properties!;
  const obj = v as Record<string,unknown>;
  return Object.keys(obj).length === Object.keys(props).length &&
    Object.keys(props).every(k => Object.hasOwn(obj,k) && matches(props[k],obj[k]));
}

function money(raw: string|null) {
  if (!raw || !/^(?:\d{1,9}|\d{1,3}(?:\.\d{3}){1,2})(?:,\d{1,2})?$/.test(raw)) return null;
  const [whole,cents=''] = raw.replaceAll('.','').split(',');
  const n = Number(whole)*100 + Number(cents.padEnd(2,'0'));
  return n > 0 ? n : null;
}
function plain(text: string) {
  return text.normalize('NFC').toLocaleLowerCase('tr').replaceAll('ı','i')
    .normalize('NFD').replace(/\p{M}/gu,'').replace(/\s+/g,' ').trim();
}

// Scope belongs to the catalog. A model default without a user quote is
// not evidence that the user asked for a different district.
const localName = /^izmit(?:['’]?(?:te|de|e|ten|den|in))?$/;
const otherPlace = /\b(?:gebze|istanbul|ankara|izmir|sakarya|bursa|antalya|darica|kartepe|basiskele|golcuk|derince|kandira|karamursel|dilovasi|cayirova)(?:['’]?(?:da|de|ta|te|ya|ye|a|e))?\b/;
function outsideScope(d:Draft,text:string) {
  if (/\bizmit(?:['’]?in)? (?:disi\w*|degil\w*|haric\w*)\b/.test(text) ||
      otherPlace.test(text)) return true;
  const issues=d.issues.filter(i=>i.field==='district' && i.type!=='MISSING');
  if (issues.length || d.district==='OTHER') return true;
  if (d.districtText && !localName.test(plain(d.districtText))) return true;
  // The model can copy fixedScope.IZMIT without districtText or evidence.
  // Unknown named locations with actual source evidence remain blocked.
  return d.evidence.some(e=>e.fields.includes('district') &&
    !/\bizmit(?:['’]?(?:te|de|e|ten|den|in))?\b/.test(plain(e.sourceText)));
}

// A generic celebration does not identify a different event or imply a birthday.
function genericCelebration(d: Draft, text: string) {
  const generic = /^(?:bir )?kutlama$/;
  const phrase = plain(d.eventText ?? '');
  const issues = d.issues.filter(i => i.field === 'eventType');
  const genericIssue = issues.some(i => generic.test(plain(i.sourceText ?? '')));
  if (!generic.test(phrase) && !(phrase === '' && genericIssue)) return false;
  return /\bkutlama\b/.test(text) &&
    !/\b(?:nisan(?:i|imiz)?\b(?! \d{4})|dugun|kina|mezuniyet|evlilik|toplanti|parti|yil donumu|dogum gunu|yildonumu|soz|sunnet|baby shower)\w*/.test(text) &&
    !issues.some(i => i.type === 'CONFLICT' || i.type === 'INVALID');
}

// A Turkish possessive or case suffix doesn't change the event category.
// Only dismiss an event warning backed by an explicit, unopposed birthday.
function birthdayInScope(d:Draft,text:string) {
  const birthday = /\bdogum gunu(?:m(?:uz)?|n(?:uz)?)?(?:[ny]?[ua]|n?da|n?de|n?den|n?dan|n?e|n?un)?\b/;
  const issues = d.issues.filter(i=>i.field==='eventType' && i.type!=='MISSING');
  const sources = [d.eventText,...issues.map(i=>i.sourceText)].filter(Boolean);
  return birthday.test(text) && sources.length>0 &&
    sources.every(s=>birthday.test(plain(s!))) &&
    issues.every(i=>['AMBIGUOUS','OUT_OF_SCOPE','UNSUPPORTED'].includes(i.type)) &&
    !/\b(?:degil\w*|dugun\w*|nisan(?! \d{4})\w*|toplanti\w*|kina|mezuniyet\w*|evlilik\w*|yil ?donumu\w*|soz|sunnet\w*|baby shower|konferans\w*|seminer\w*|nikah\w*)\b/.test(text);
}

const tryCurrency = /^(?:tl|try|₺|lira|turk lirasi)$/;
const unitPrice = /\b(?:(?:kisi|konuk|misafir|katilimci|adam|saat|masa|davetli) *basi(?:na)?|saatlik (?:ucret|butce\w*)|kisiye dusen|per person)\b|\/\s*(?:kisi|saat)\b/;
const currency = /(?:tl|try|lira|turk lirasi)\b|₺/g;
const amount = /(\d[\d.,]*)\s*(bin)?\s*(?:(?:tl|try|lira|turk lirasi)\b|₺)/;
const capFirst = new RegExp(/\b(?:toplam )?butce(?:m(?:iz)?)?\b\s*[:=]?\s*(?:en fazla |en cok |maksimum )?/.source + amount.source);
const capLast = new RegExp(/(?<![\w.,+\-–])/.source + amount.source + /\s+butce(?:m(?:iz)?|li|ye|yle)?\b/.source);
const trailingPrice = new RegExp(/(?<![\w.,+\-–])/.source + amount.source + /[.!?]?$/.source);
const eventPlan = /\b(?:dogum gunu\w*|toplanti\w*|davet\w*|etkinlik\w*|organizasyon\w*|kutlama\w*)\b/;
const groupSize = /\b\d+\s*kisi\w*\b/;
const serviceOnly = /\b(?:fotograf\w*|susleme\w*|yemek\w*|pasta\w*|ikram\w*|dekorasyon\w*|muzik\w*)(?: icin)?(?: ayirdigim)?$/;
const uncertain = /\b(?:yaklasik|civari\w*|degil\w*|veya|ya da|eksi|dolar|usd|eur|euro|avro)\b|[$€]/;

// The user's own wording can establish the ceiling if the model omits the basis.
// Distinguish a missing pattern from a pattern with competing amounts or scope.
function statedCap(text: string) {
  // A compact event request may end in one amount. A standalone price,
  // a headcount alone or a quote specifically for a service is not a cap.
  const explicit = capFirst.exec(text) ?? capLast.exec(text);
  const compact = !explicit && eventPlan.test(text) && groupSize.test(text);
  const match = explicit ?? (compact ? trailingPrice.exec(text) : null);
  if (!match) return null;
  const before = text.slice(0,match.index).trimEnd();
  const after = text.slice(match.index+match[0].length);
  const budgetWords = text.match(/\bbutce\w*/g)?.length ?? 0;
  if (text.match(currency)?.length !== 1 || budgetWords !== (compact ? 0 : 1) ||
      uncertain.test(text) ||
      (compact ? /\b(?:icin|ucret\w*|fiyat\w*|bedel\w*|masraf\w*|sadece|yalnizca|ekstra)\b[^.,;]*$/.test(before)
               : serviceOnly.test(before)) ||
      /^\s*(?:ile )?(?:sadece )?(?:fotograf\w*|susleme\w*|yemek\w*|pasta\w*|ikram\w*) (?:icin|cekimi|ucret\w*|bedel\w*)\b/.test(after) ||
      /\b(?:en az|minimum|uzeri\w*|haric)\b/.test(text) ||
      /\d\s*(?:-|–|ile)\s*$/.test(before) ||
      /^(?:\s*[-–+\/]|\s+ile\s+\d)/.test(after)) return 'review';
  const value = money(match[1]);
  if (value === null) return 'review';
  const total = value * (match[2] ? 1000 : 1);
  return total <= 99999999999 ? total : 'review';
}

function budgetLimits(d: Draft, text: string, notes: Set<string>) {
  const b = d.budget;
  const issues = d.issues.filter(i => i.field === 'budget' && i.type !== 'MISSING');
  const min = money(b?.minAmountText ?? null);
  const rawMax = plain(b?.maxAmountText ?? '');
  const max = money(rawMax);
  const stated = statedCap(text);
  // Accept a quoted multiplier only if it agrees with the explicit TL ceiling.
  const thousands = /^([\d.,]+) bin$/.exec(rawMax);
  const matchesCap = max === stated || (thousands !== null && (money(thousands[1]) ?? 0)*1000 === stated);
  const range = min !== null && max !== null && min < max && !uncertain.test(text);
  const unsupported = b?.basis === 'PER_PERSON' || unitPrice.test(text) ||
    (b?.currencyText != null && !tryCurrency.test(plain(b.currencyText)));
  const unresolved = issues.some(i => i.type !== 'AMBIGUOUS');
  const hasEvidence = d.evidence.some(e => e.fields.includes('budget'));

  if (!unsupported && !unresolved) {
    if (typeof stated === 'number' && b?.minAmountText == null &&
        (b?.maxAmountText == null || matchesCap)) {
      return {minBudgetKurus:null, maxBudgetKurus:stated};
    }
    // Keep the existing explicit total / lower-and-upper range path.
    if ((stated === null || range) && text.match(currency) && b?.basis === 'TOTAL' && b.currencyText && !issues.length &&
        hasEvidence && (b.minAmountText === null || min !== null) &&
        (b.maxAmountText === null || max !== null) &&
        (min !== null || max !== null) && (min ?? 0) <= (max ?? Infinity)) {
      return {minBudgetKurus:min, maxBudgetKurus:max};
    }
  }
  if (b || issues.length || stated !== null || /\bbutce\w*/.test(text) || text.match(currency)) notes.add('budget');
  return {minBudgetKurus:null,maxBudgetKurus:null};
}

function dateValue(value: string|null) {
  if (!value || !/^[1-9]\d{3}-\d\d-\d\d$/.test(value)) return null;
  const d = Date.parse(value);
  return Number.isFinite(d) && new Date(d).toISOString().slice(0,10)===value ? d : null;
}
function hour(value: string|null) {
  return value && /^(?:[01]\d|2[0-3]):00$/.test(value) ? Number(value.slice(0,2)) : null;
}
// Repair only a single explicit same-day range anchored to a validated start.
// Do not infer overnight, round partial hours or override contradictory times.
function statedHours(text:string,start:number|null,d:Draft) {
  if (start===null || (d.endDate!==null && d.endDate!==d.startDate) ||
      /\b(?:veya|ya da|degil\w*|yaklasik|civari\w*|ertesi|sonraki gun|dakika\w*|saatli\w*|haric|yerine|olmasin|istemiyorum|belki)\b/.test(text) ||
      /\b(?:\d+|bir|iki|uc|dort|bes|alti|yedi|sekiz|dokuz|on|yarim) saat\b/.test(text) ||
      text.match(/\b\d{1,2}[:.]\d\d\b/g)?.length!==2) return null;
  const interval=/(?<![\d.:])(\d{1,2})[.:]00(?:\s*[-–—]\s*|['’]?[dt][ae]n\s+)(\d{1,2})[.:]00(?![\d.:]\d|\d|['’]?[dt][ae]n\b)/.exec(text);
  if (!interval || Number(interval[1])!==start) return null;
  const end=Number(interval[2]);
  if (end<=start || end>23 || (d.endTime!==null && hour(d.endTime)!==end) ||
      (d.durationMinutes!==null && d.durationMinutes!==(end-start)*60)) return null;
  return end-start;
}

// A time such as "akşamı" is not ambiguous when an exact start and next-day
// finish are stated together. Never promote a reversed range on its own.
const timeFields = ['startTime','endTime','endDate','durationMinutes'];
function statedOvernight(text:string, d:Draft, date:string|null, reference:string) {
  if (!date || !text.includes('ertesi gun')) return null;
  const clocks = text.replace(/\b\d{1,2}[./-]\d{1,2}[./-]\d{4}\b/g,' ');
  if (clocks.match(/\b\d{1,2}[.:]\d{2}\b/g)?.length!==2 ||
      clocks.match(/\bertesi gun\b/g)?.length!==1 ||
      /\b(?:yaklasik|civari\w*|veya|ya da|degil\w*|yerine|belki|dakika\w*|saatli\w*|bucuk)\b/.test(text) ||
      /\b(?:\d+|bir|iki|uc|dort|bes|alti|yedi|sekiz|dokuz|on|yarim) saat\b/.test(text)) return null;
  const pair = /(?<![\d.:])\b(\d{1,2})[.:]00(?:['’]?[dt][ae] basla(?:yip|yacak|yacagiz|yan|yacaklar)|['’]?[dt][ae]n| *[-–—]),? *ertesi gun (?:saat )?(\d{1,2})[.:]00\b/.exec(clocks);
  if (!pair) return null;
  const tail = clocks.slice(pair.index+pair[0].length);
  if (/^[.:]\d|^(?:['’]?[ay]?[ae])?(?: kadar)? (?:haric|olmasin|istemiyorum)\b/.test(tail)) return null;
  if (pair[0].includes('basla') &&
      !/^['’]?[dt][ae] (?:bitirecegiz|bitirecegim|bitecek|bitiyor|bitiriyoruz|bitirelim|bitmesini|sona erecek)\b/.test(tail)) return null;
  const start=Number(pair[1]), end=Number(pair[2]), hours=24+end-start;
  if (start>23 || end>23 || hours<1 || hours>24 ||
      (date===reference.slice(0,10) && start<=Number(reference.slice(11,13))) ||
      (d.startTime!==null && hour(d.startTime)!==start) ||
      (d.endTime!==null && hour(d.endTime)!==end) ||
      (d.endDate!==null && dateValue(d.endDate)!==dateValue(date)! + 86400000) ||
      (d.durationMinutes!==null && d.durationMinutes!==hours*60)) return null;
  for (const issue of d.issues) {
    if (!timeFields.includes(issue.field) || issue.type==='MISSING') continue;
    if (issue.type!=='AMBIGUOUS' ||
        !/^(?:aksam[i]?|gece(?:si)?|ertesi gun)$/.test(plain(issue.sourceText??''))) return null;
  }
  return {start,hours};
}

type Draft = {
  eventType:string|null, eventText:string|null, district:string|null, districtText:string|null,
  startDate:string|null, endDate:string|null, startTime:string|null, endTime:string|null,
  durationMinutes:number|null, peopleCount:number|null,
  budget:null|{minAmountText:string|null,maxAmountText:string|null,currencyText:string|null,basis:string},
  services:Record<string,string>, otherRequests:{sourceText:string}[],
  issues:{field:string,type:string,sourceText:string|null}[],
  evidence:{fields:string[],sourceText:string}[],
};

export function validate(value: unknown, input:string, reference:string) {
  if (!matches(schema,value)) throw new Error('schema');
  const d = value as Draft;
  const quote = (s:string|null) => !!s?.trim() && input.includes(s);
  const blocked = new Set(d.issues.filter(i=>i.type!=='MISSING').map(i=>i.field));
  const notes = new Set<string>();
  if (d.issues.some(i=>!(i.type==='MISSING' && i.sourceText===null) && !quote(i.sourceText))
    || d.evidence.some(e=>!quote(e.sourceText) || !e.fields.length)
    || d.otherRequests.some(r=>!quote(r.sourceText)) || blocked.has('input')) throw new Error('source');
  const source = (k:string) => d.evidence.find(e=>e.fields.includes(k))?.sourceText;
  function ok(k:string) {
    if (source(k) && !blocked.has(k)) return true;
    notes.add('unclear');
    return false;
  }
  const text=plain(input);
  const outsideIzmit = outsideScope(d,text);
  if (!genericCelebration(d,text) && !birthdayInScope(d,text) && (d.eventType==='OTHER' || blocked.has('eventType') ||
      (d.eventType || d.eventText) && (!ok('eventType') || !quote(d.eventText)))) notes.add('event');
  if (d.otherRequests.length) notes.add('extra');
  const today = dateValue(reference.slice(0,10))!;
  const day = dateValue(d.startDate);
  let date = day!==null && day>=today && ok('startDate') ? d.startDate : null;
  const when = source('startDate')?.toLocaleLowerCase('tr') ?? '';
  const offset = when.includes('yarın') ? 1 : when.includes('bugün') ? 0 : when.includes('öbür gün') ? 2 : null;
  if (offset!==null && day!==today+86400000*offset) date=null;
  if (!date && (d.startDate || blocked.has('startDate'))) notes.add('date');

  let peopleCount = d.peopleCount;
  if (peopleCount!==null && (!ok('peopleCount') || peopleCount<1 || peopleCount>2147483647 ||
      /\d+\s*(?:[-–—]|ile)\s*\d+\s*(?:kişi|konuk|misafir|katılımcı)/i.test(input))) {
    peopleCount=null;
    notes.add('people');
  }
  const night=statedOvernight(text,d,date,reference);
  let startHour = night?.start ?? hour(d.startTime);
  const end = hour(d.endTime);
  let durationHours = d.durationMinutes===null ? null : d.durationMinutes/60;
  let timeNeedsReview = !night && timeFields.some(k=>blocked.has(k));
  if (!night && d.startTime!==null && (startHour===null || !ok('startTime') ||
      (day===today && startHour<=Number(reference.slice(11,13))))) {
    startHour=null;
    timeNeedsReview=true;
  }
  const explicitHours = night?.hours ?? (timeNeedsReview ? null : statedHours(text,startHour,d));
  if (explicitHours!==null) {
    durationHours=explicitHours;
  } else if (d.endTime!==null || d.endDate!==null) {
    const endDay = dateValue(d.endDate);
    const shift = d.endDate===null ? 0 :
      (endDay!==null && day!==null && ok('endDate')) ? (endDay-day)/86400000 : -1;
    const diff = (end??0) + shift*24 - (startHour??0);
    if (startHour===null || end===null || !ok('endTime') || shift<0 ||
        diff<1 || diff>24 || (durationHours!==null && durationHours!==diff)) {
      durationHours=null;
      timeNeedsReview=true;
    } else durationHours=diff;
  }
  if (durationHours!==null && (!Number.isInteger(durationHours) || durationHours<1 || durationHours>24 ||
      (explicitHours===null && d.durationMinutes!==null && !ok('durationMinutes')))) {
    durationHours=null;
    timeNeedsReview=true;
  }
  if (!night) {
    if (blocked.has('startTime')) startHour=null;
    if (blocked.has('durationMinutes') || blocked.has('endTime') || blocked.has('endDate')) durationHours=null;
  }
  if (timeNeedsReview) notes.add('time');

  const {minBudgetKurus,maxBudgetKurus}=budgetLimits(d,text,notes);
  const wantedServices = Object.keys(d.services).filter(k=>d.services[k]==='WANTED' && ok(k));
  if (!date && !peopleCount && startHour===null && !durationHours && !maxBudgetKurus &&
      !minBudgetKurus && !wantedServices.length && !notes.size && !outsideIzmit) throw new Error('empty');
  const state = !date || !durationHours || !peopleCount || outsideIzmit || timeNeedsReview ||
    notes.has('budget') ? 'NEEDS_INPUT' : notes.size ? 'NEEDS_ACKNOWLEDGEMENT' : 'REVIEW_REQUIRED';
  return {validatorVersion:'tr-v3',validation:{state,notes:Array.from(notes)},draft:{
    date,startHour,durationHours,peopleCount,minBudgetKurus,maxBudgetKurus,wantedServices,
    outsideIzmit,timeNeedsReview,
  }};
}
