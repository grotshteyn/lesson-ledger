import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
const url = 'https://spfhhvkizyeyfjeulqsc.supabase.co';
assert.equal(process.env.GITHUB_REF,'refs/heads/dev/frontend');
const key = process.env.DEV_SUPABASE_PUBLISHABLE_KEY;
const email = process.env.DEV_TEST_USER_EMAIL;
const password = process.env.DEV_TEST_USER_PASSWORD;
assert.equal(process.env.DEV_SUPABASE_URL,url,'Refusing non-DEV target');
assert.equal(key,'sb_publishable_p2vBIdBboeOeZ5mVsBnMqg_THORQh4R','Unexpected DEV key');
const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
assert(email && password,'Missing dedicated DEV test credentials');
let token;
async function request(path, body) {
 const response = await fetch(url+path,{method:body===undefined?'GET':'POST',redirect:'error',headers:{apikey:key, 'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(30000)});
 const raw=await response.text();
 const data=raw?JSON.parse(raw):null;
 if(!response.ok) throw new Error(path+' HTTP '+response.status+' '+(data.code??'')+' '+(path.startsWith('/auth/')?'authentication failed':data.message??''));
 return data;
}
const rpc=(name,args)=>request('/rest/v1/rpc/'+name,args);
const session=await request('/auth/v1/token?grant_type=password',{email,password});
const owner=session.user.id;
assert(uuid.test(owner));
assert.notEqual(owner,'feb42e04-41d2-4e71-a377-ec882c3ea99b');
token=session.access_token;
await rpc('ensure_my_ledger',{});
const ledgers=await request('/rest/v1/ledgers?select=id,owner_id');
assert.equal(ledgers.length,1);
const ledger=ledgers[0].id;
assert(uuid.test(ledger));
assert.notEqual(ledger,'93def825-755a-4619-879c-d776e2e8db67');
assert.deepEqual(ledgers,[{id:ledger,owner_id:owner}],'Unexpected visible ledgers');
console.log('PASS authenticated dedicated ledger');
const settings=await request('/rest/v1/billing_settings_versions?select=id&ledger_id=eq.'+ledger);
if(settings.length===0){
 await request('/rest/v1/billing_settings_versions',{
  ledger_id:ledger,teacher_name:'DEV Regression Test',
  teacher_address:{street:'Testweg 1',postcode:'12345',city:'Teststadt'},
  teacher_email:'regression@example.invalid',tax_number:'123/456/78901',
  iban:'DE00000000000000000000',vat_mode:'small_business'
 });
 console.log('PASS synthetic initial billing settings');
}
const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Europe/Berlin',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const month=today.slice(0,7)+'-01';
const d=new Date(month+'T00:00:00Z');d.setUTCMonth(d.getUTCMonth()-1);
const past=d.toISOString().slice(0,10);
const tag='REGRESSION '+randomUUID();
// Fictional fixture identities; no real contact data. Run UUID remains in logs only.
const profiles=[
  [
    "Lena Hoffmann",
    "Julia Hoffmann",
    "Mathematik",
    "Lindenweg 12",
    "60433",
    "Frankfurt am Main"
  ],
  [
    "Emil Weber",
    "Martin Weber",
    "Englisch",
    "Ahornstraße 8",
    "64283",
    "Darmstadt"
  ],
  [
    "Mia Schneider",
    "Anna Schneider",
    "Deutsch",
    "Rosenweg 24",
    "63065",
    "Offenbach am Main"
  ],
  [
    "Noah Fischer",
    "Daniel Fischer",
    "Mathematik",
    "Buchenstraße 17",
    "65185",
    "Wiesbaden"
  ],
  [
    "Sophie Wagner",
    "Katharina Wagner",
    "Französisch",
    "Gartenstraße 9",
    "55116",
    "Mainz"
  ],
  [
    "Paul Becker",
    "Thomas Becker",
    "Physik",
    "Birkenweg 5",
    "61348",
    "Bad Homburg"
  ],
  [
    "Clara Schulz",
    "Eva Schulz",
    "Englisch",
    "Feldstraße 31",
    "61118",
    "Bad Vilbel"
  ],
  [
    "Jonas Richter",
    "Michael Richter",
    "Chemie",
    "Wiesenweg 14",
    "63450",
    "Hanau"
  ],
  [
    "Emma Klein",
    "Laura Klein",
    "Deutsch",
    "Parkstraße 22",
    "65760",
    "Eschborn"
  ],
  [
    "Leon Wolf",
    "Stefan Wolf",
    "Mathematik",
    "Mühlenweg 6",
    "63263",
    "Neu-Isenburg"
  ],
  [
    "Hannah Neumann",
    "Sarah Neumann",
    "Biologie",
    "Schulstraße 19",
    "61440",
    "Oberursel"
  ],
  [
    "Felix Braun",
    "Andreas Braun",
    "Physik",
    "Eichenweg 11",
    "63303",
    "Dreieich"
  ],
  [
    "Amelie Krüger",
    "Nina Krüger",
    "Englisch",
    "Bergstraße 27",
    "65812",
    "Bad Soden"
  ],
  [
    "Oskar Hartmann",
    "Christian Hartmann",
    "Mathematik",
    "Kirchweg 4",
    "65719",
    "Hofheim am Taunus"
  ],
  [
    "Ida Lange",
    "Susanne Lange",
    "Deutsch",
    "Talstraße 16",
    "65428",
    "Rüsselsheim am Main"
  ],
  [
    "Theo Schmitt",
    "Markus Schmitt",
    "Französisch",
    "Kastanienweg 7",
    "63128",
    "Dietzenbach"
  ],
  [
    "Marie Werner",
    "Sandra Werner",
    "Mathematik",
    "Lessingstraße 23",
    "60316",
    "Frankfurt am Main"
  ],
  [
    "Ben König",
    "Alexander König",
    "Englisch",
    "Goethestraße 18",
    "60313",
    "Frankfurt am Main"
  ]
];
const students=[];
const invoices=new Set();
const preview=(s,m)=>rpc('get_invoice_preview',{p_student_id:s,p_billing_month:m});
async function gross(s,m,n){const p=await preview(s,m);assert.equal(Number(p.gross_amount),n);return p;}
async function student(mode,price,start=past){
 const [student_name,payer_name,subject,street,postcode,city]=profiles[students.length];
 const s=await rpc('create_student',{p_details:{student_name:student_name+' '+tag,subject,start_date:start,minutes:60,lessons_per_week:1,billing_mode:mode,price,payer_name,payer_email:'familie.'+student_name.split(' ').at(-1).toLowerCase().replace('ü','ue')+'@example.com',payer_address:{street,postcode,city},location:'online'}});
 students.push(s);console.log('Created test student '+s);return s;
}
async function lesson(s,date,rate){return rpc('log_lesson_v2',{p_student_id:s,p_lesson_date:date,p_rate:rate,p_minutes:60,p_status:'held',p_confirm_duplicate:true,p_idempotency_key:randomUUID()});}
async function issue(s,m,k=randomUUID()){
 const a=await rpc('issue_invoice',{p_student_id:s,p_billing_month:m,p_idempotency_key:k});
 assert(a.invoice_id,'Missing invoice ID');invoices.add(a.invoice_id);return a;
}
async function cancel(id){await rpc('cancel_invoice',{p_invoice_id:id,p_idempotency_key:randomUUID()});invoices.delete(id);}
async function rejects(fn,pattern){await assert.rejects(fn,pattern);}
const shift=(m,n)=>{const x=new Date(m+'T00:00:00Z');x.setUTCMonth(x.getUTCMonth()+n);return x.toISOString().slice(0,10);};
let failed=false;
try{
 const s=await student('per_lesson',40);
 await lesson(s,past,40);
 const p=await gross(s,past,40);
 assert.deepEqual(p.validation_errors,[],'Complete billing settings required on test ledger');
 const a=await issue(s,past);
 await lesson(s,past.slice(0,8)+'02',50);
 await lesson(s,month,30);
 await gross(s,past,0);await gross(s,month,80);
 const k=randomUUID(),b=await issue(s,month,k);
 assert.equal((await issue(s,month,k)).invoice_id,b.invoice_id);
 await gross(s,month,0);
 await cancel(a.invoice_id);await gross(s,past,40);
 await cancel(b.invoice_id);await gross(s,past,90);await gross(s,month,30);
 console.log('PASS supplemental allocation, replay, cancellation');
 const f=await student('monthly_flat',120);
 const full=await gross(f,past,120);
 assert.equal(full.lines.length,1);
 assert.equal(full.lines[0].description,'Monatspauschale '+past.slice(5,7)+'.'+past.slice(0,4));
 const c=await issue(f,past);await gross(f,past,0);
 await cancel(c.invoice_id);await gross(f,past,120);
 const e=await issue(f,past);assert.notEqual(c.invoice_id,e.invoice_id);
 console.log('PASS flat fee and reissue');
 await rejects(()=>lesson(f,past,120),/Monthly flat has no per-lesson charge/);
 await lesson(f,past,null);await gross(f,past,0);
 console.log('PASS flat fee unaffected by additional lesson');
 const q=await student('per_lesson',40);
 await lesson(q,month,40);
 const results=await Promise.allSettled([issue(q,month),issue(q,month)]);
 assert.equal(results.filter(x=>x.status==='fulfilled').length,1);
 assert.match(results.find(x=>x.status==='rejected').reason.message,/no_billable_items|invoice_not_ready/);
 await gross(q,month,0);
 await rejects(()=>issue(q,month),/no_billable_items|invoice_not_ready/);
 await lesson(q,month,50);const second=await issue(q,month);
 await lesson(q,month,60);const third=await issue(q,month);
 assert.notEqual(second.invoice_id,third.invoice_id);
 await gross(q,month,0);
 console.log('PASS concurrent issuance, empty draft, second and third current invoices');
 const ck=randomUUID();
 const ca=await rpc('cancel_invoice',{p_invoice_id:second.invoice_id,p_idempotency_key:ck});
 invoices.delete(second.invoice_id);
 const cb=await rpc('cancel_invoice',{p_invoice_id:second.invoice_id,p_idempotency_key:ck});
 assert.equal(ca.replayed,false);
 assert.equal(cb.replayed,true);
 assert.deepEqual({...ca,replayed:true},cb);
 await rejects(()=>rpc('cancel_invoice',{p_invoice_id:second.invoice_id,p_idempotency_key:randomUUID()}),/already_cancelled/);
 await gross(q,month,50);
 console.log('PASS cancellation replay and remaining valid invoices');
 const old=shift(month,-25),future=shift(month,1);
 const h=await student('per_lesson',40,old);
 await lesson(h,old,40);await gross(h,old,40);
 const fp=await preview(h,future);assert(fp.validation_errors.includes('month_not_finished'));
 await rejects(()=>issue(h,future),/invoice_not_ready|month_not_finished/);
 await gross(h,old,40);
 console.log('PASS older than 24 months, future month rejection and retained draft');
 const z=await student('per_lesson',40);
 await lesson(z,past,40);
 const before=await preview(z,past);
 await lesson(z,past,50);
 assert.equal(Number(before.gross_amount),40);
 await gross(z,past,90);
 const zi=await issue(z,past);
 const detail=await rpc('get_invoice',{p_invoice_id:zi.invoice_id});
 await lesson(z,past,60);
 assert.deepEqual(await rpc('get_invoice',{p_invoice_id:zi.invoice_id}),detail);
 await gross(z,month,60);
 console.log('PASS stale preview recomputation and historical invoice unchanged');
 const pz=await student('monthly_flat',100);
 await rpc('set_student_status',{p_student_id:pz,p_event:'pause',p_effective_from:past,p_pause_until:month});
 await gross(pz,past,0);await gross(pz,month,100);
 console.log('PASS fully paused month and restart');

 const price=await student('monthly_flat',100);
 await rpc('change_student',{p_student_id:price,p_effective_from:month,p_changes:{price:150}});
 await gross(price,past,100);await gross(price,month,150);
 const mode=await student('per_lesson',40);
 await lesson(mode,past,40);
 await rpc('change_student',{p_student_id:mode,p_effective_from:month,p_changes:{billing_mode:'monthly_flat',price:130}});
 await gross(mode,past,40);await gross(mode,month,130);
 console.log('PASS historical flat price and billing mode transition');
 const v=await student('per_lesson',40);
 await lesson(v,past,0);
 await rpc('log_lesson_v2',{p_student_id:v,p_lesson_date:past,p_status:'cancelled_billable',p_rate:40,p_minutes:60,p_confirm_duplicate:true,p_idempotency_key:randomUUID()});
 const voided=await lesson(v,past,70);
 await rpc('void_lesson',{p_lesson_id:voided.id,p_reason:'edit',p_idempotency_key:randomUUID()});
 await gross(v,past,40);
 console.log('PASS zero rate, billable cancellation and void exclusion');
 const n=await student('per_lesson',40);
 const number=()=>rpc('get_invoice_numbering',{});
 const n0=await number();
 await rejects(()=>issue(n,past),/no_billable_items|invoice_not_ready/);
 assert.deepEqual(await number(),n0);
 await lesson(n,past,40);
 const ni=await issue(n,past);
 assert.equal(ni.invoice_number,n0.next_invoice_number);
 assert.equal((await number()).next_number,n0.next_number+1);
 console.log('PASS rejected issuance leaves counter unchanged and next number is contiguous');
 const batch=await student('per_lesson',40);
 await lesson(batch,past,40);
 const sel={student_id:batch,billing_month:past};
 const bk=randomUUID(),bn=await number();
 const br=await rpc('issue_invoices',{p_selections:[sel,sel],p_idempotency_key:bk});
 for(const item of br.results)if(item.invoice_id)invoices.add(item.invoice_id);
 assert.equal(br.results.length,2);
 assert(br.results[0].invoice_id);
 assert.equal(br.results[0].invoice_id,br.results[1].invoice_id);
 assert.equal((await number()).next_number,bn.next_number+1);
 await gross(batch,past,0);
 console.log('PASS duplicate batch selections issue only one invoice');

 {
 // #163: calendar-day proration, including leap February.
 const day=(m,n)=>m.slice(0,8)+String(n).padStart(2,'0');
 const status=(s,event,date,until=null)=>rpc('set_student_status',{p_student_id:s,p_event:event,p_effective_from:date,p_pause_until:until});
 const change=(s,date,changes)=>rpc('change_student',{p_student_id:s,p_effective_from:date,p_changes:changes});
 const details=async(s,date)=>(await rpc('student_details_at',{p_student_id:s,p_at:date}))[0];
 const log=(s,date,rate)=>rpc('log_lesson_v2',{p_student_id:s,p_lesson_date:date,p_rate:rate,p_confirm_inactive:true,p_confirm_duplicate:true,p_idempotency_key:randomUUID()});
 for(const [m,days] of [['2023-02-01',28],['2024-02-01',29],['2024-04-01',30],['2024-01-01',31]]){
  const a=await student('monthly_flat',days*10,day(m,3));
  await status(a,'pause',day(m,5),day(m,8));
  await status(a,'pause',day(m,12),day(m,14));
  const partial=await gross(a,m,(days-7)*10);
  assert.equal(partial.lines.length,3);
  assert.deepEqual(partial.lines.map(x=>Number(x.gross_amount)),[20,40,(days-13)*10]);
  assert(partial.lines.every(x=>x.description.includes('von '+days+' Tagen')));
  const partialInvoice=await issue(a,m);await cancel(partialInvoice.invoice_id);
  await rejects(()=>log(a,day(m,4),10),/Monthly flat/);
  await log(a,day(m,5),25);
  await log(a,day(m,1),15);
  await log(a,day(m,6),null);
  await gross(a,m,(days-7)*10+40);
  await change(a,day(m,10),{price:days*20});
  await gross(a,m,(days-7)*10+(days-11)*10+40);
  console.log('PASS #163 calendar month '+days+' days, pauses, prestart and immutable rates');
 }
 const a=await student('per_lesson',40);
 const futureDate=shift(month,2);
 await change(a,futureDate,{student_name:'Marie Werner-Schulz '+tag,nickname:'Mia',price:70,subject:'Physik'});
 await change(a,day(past,15),{student_name:'Marie Schulz '+tag,price:55,payer_name:'Sandra Schulz'});
 const fd=await details(a,futureDate);
 assert.equal(fd.student_name,'Marie Schulz '+tag);assert.equal(Number(fd.rate),55);assert.equal(fd.nickname,'Mia');assert.equal(fd.subject,'Physik');assert.equal(fd.payer_name,'Sandra Schulz');
 await log(a,day(past,16),null);
 await change(a,day(past,15),{price:80});
 await gross(a,past,55);
 await rejects(()=>rpc('change_student_with_repricing',{p_student_id:a,p_effective_from:past,p_changes:{price:90},p_reprice:true,p_idempotency_key:randomUUID()}),/repricing/i);
 await status(a,'pause',futureDate);
 await status(a,'end',day(past,20));
 assert.equal(await rpc('student_status_at',{p_student_id:a,p_at:futureDate}),'ended');
 console.log('PASS #163 future field and status supersession, immutable lesson price');
 const mixed=await student('monthly_flat',310,'2024-01-01');
 await change(mixed,'2024-01-11',{billing_mode:'per_lesson',price:40});
 await log(mixed,'2024-01-12',null);
 await gross(mixed,'2024-01-01',140);
 const mi=await issue(mixed,'2024-01-01');
 const snap=await rpc('get_invoice',{p_invoice_id:mi.invoice_id});
 await change(mixed,'2024-01-05',{price:620});
 assert.deepEqual(await rpc('get_invoice',{p_invoice_id:mi.invoice_id}),snap);
 await cancel(mi.invoice_id);
 await gross(mixed,'2024-01-01',200);
 console.log('PASS #163 model switch, invoice immutability and cancellation recalculation');

 }
 const t=performance.now();
 const overview=await rpc('list_invoice_overview',{p_through_month:month});
 const elapsed=Math.round(performance.now()-t);
 const oldRow=overview.months.find(x=>x.billing_month===old);
 assert.equal(Number(oldRow?.candidates.find(x=>x.student_id===h)?.gross_amount),40);
 console.log('PASS overview includes old open lesson; elapsed_ms='+elapsed+' months='+overview.months.length);
}catch(e){failed=true;console.error(e.stack??e.message);}
finally{
 for(const id of invoices){try{await cancel(id);}catch(e){failed=true;console.error('Cleanup invoice '+id+': '+e.message);}}
 for(const s of students){try{const state=await rpc('student_status_at',{p_student_id:s,p_at:month});if(state==='ended'||state==='removed')continue;await rpc('set_student_status',{p_student_id:s,p_event:'end',p_effective_from:month});}catch(e){failed=true;console.error('Cleanup student '+s+': '+e.message);}}
 console.log('Historical synthetic records retained; run '+tag);
}
if(failed)process.exitCode=1;
