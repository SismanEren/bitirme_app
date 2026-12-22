// Offline export. No network, account credentials or model requests.
import {execFileSync} from 'node:child_process';
import {mkdirSync, writeFileSync, readFileSync} from 'node:fs';
import {join} from 'node:path';
import {homedir} from 'node:os';
import assert from 'node:assert/strict';

function summary(cases,events) {
 const ids=new Set(cases.map(c=>c.id));
 const attempts=events.filter(e=>ids.has(e.id));
 const pairs=attempts.filter(e=>e.kind==='first');
 assert.equal(new Set(pairs.map(e=>e.id)).size,pairs.length);
 const count=(g,l)=>pairs.filter(e=>(!e.diff.length)===g && (!e.local.diff.length)===l).length;
 const both=count(true,true), geminiOnly=count(true,false), localOnly=count(false,true);
 const fields=Object.fromEntries(Object.keys(pairs[0]?.expected??{}).map(k=>[k,{
  geminiErrors:pairs.filter(e=>e.diff.includes(k)).length,
  localErrors:pairs.filter(e=>e.local.diff.includes(k)).length
 }]));
 return {planned:ids.size,paired:pairs.length,pending:ids.size-pairs.length,
  failedAttempts:attempts.filter(e=>e.kind==='error').length,
  firstAttemptUsable:cases.filter(c=>attempts.find(e=>e.id===c.id)?.kind==='first').length,
  geminiExact:both+geminiOnly,localExact:both+localOnly,both,geminiOnly,localOnly,neither:count(false,false),fields};
}
if(process.argv[2]==='--test'){
 const cases=[1,2,3,4,5].map(id=>({id}));
 const events=[{id:1,kind:'error'},...[1,2,3,4].map(id=>({id,kind:'first',expected:{hour:10},diff:id<=2?[]:['hour'],local:{diff:id%2?[]:['hour']}}))];
 const s=summary(cases,events);
 assert.deepEqual([s.paired,s.pending,s.failedAttempts,s.firstAttemptUsable,s.both,s.geminiOnly,s.localOnly,s.neither,s.fields.hour.localErrors],[4,1,1,3,1,1,1,1,2]);
 assert.throws(()=>summary(cases,[...events,events[1]]));
 console.log('OK');process.exit(0);
}
const raw=process.argv[2]?readFileSync(process.argv[2]):execFileSync(
 join(process.env.LOCALAPPDATA,'Android','Sdk','platform-tools','adb.exe'),
 ['-s','emulator-5554','exec-out','run-as','com.example.bitirme_app','cat','databases/paired-100-mixed-v3.json'],
 {maxBuffer:16*1024*1024});
if(raw[0]!==123)throw Error('Ölçüm dosyası bulunamadı. İlk ölçümü kaydet ve debug sürümünü kontrol et.');
const {set,cases,events}=JSON.parse(raw);
assert(['paired-100-pilot-v1','paired-100-mixed-v2','paired-100-mixed-v3'].includes(set));
assert.equal(new Set(cases.map(c=>c.id)).size,100);
assert(events.every(e=>cases.some(c=>c.id===e.id)));
const total=summary(cases,events);
const sources=Object.fromEntries([...new Set(cases.map(c=>c.source))].map(source=>[source,summary(cases.filter(c=>c.source===source),events)]));
const groups=Object.fromEntries([...new Set(cases.map(c=>c.group))].map(g=>[g,summary(cases.filter(c=>c.group===g),events)]));
const dir=join(homedir(),'Bitirme-Olcum',set+'-'+new Date().toISOString().replace(/[:.]/g,'-'));
mkdirSync(dir,{recursive:true});
const save=(name,data)=>writeFileSync(join(dir,name),data,{flag:'wx'});
save('ham.json',raw);
save('ozet.json',JSON.stringify({set,total,groups,sources},null,2));
const rows=[['id','grup','kaynak','metin','durum','hata_sayisi','referans_utc','gemini_ms','cihaz_us','gemini_fark','cihaz_fark','beklenen','gemini','cihaz']];
for(const c of cases){
 const history=events.filter(e=>e.id===c.id);
 const e=history.find(e=>e.kind==='first');
 rows.push([c.id,c.group,c.source,c.text,e?'eşleşti':history.length?'sonuçsuz':'bekliyor',history.filter(x=>x.kind==='error').length,e?.referenceUtc,e?.ms,e?.local.us,e?.diff.join(','),e?.local.diff.join(','),JSON.stringify(e?.expected),JSON.stringify(e?.actual),JSON.stringify(e?.local.actual)]);
}
function cell(v){
 const text=String(v??'').replace(/^[=+\-@\t\r]/,"'$&");
 return '"'+text.replaceAll('"','""')+'"';
}
save('karsilastirma.csv','\uFEFF'+rows.map(row=>row.map(cell).join(';')).join('\r\n'));
console.table([total,...Object.entries({...groups,...sources}).map(([group,data])=>({group,...data}))].map(({fields,...counts})=>counts));
console.log(dir);