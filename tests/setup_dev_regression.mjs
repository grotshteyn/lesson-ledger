import assert from 'node:assert/strict';
const url='https://spfhhvkizyeyfjeulqsc.supabase.co';
const key=process.env.DEV_SUPABASE_PUBLISHABLE_KEY;
assert.equal(process.env.GITHUB_REF,'refs/heads/dev/frontend');
assert.equal(key,'sb_publishable_p2vBIdBboeOeZ5mVsBnMqg_THORQh4R');
assert(process.env.DEV_TEST_USER_EMAIL && process.env.DEV_TEST_USER_PASSWORD);
let token;
async function req(path,body){
 const r=await fetch(url+path,{method:body===undefined?'GET':'POST',redirect:'error',headers:{apikey:key,'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(30000)});
 if(!r.ok) throw Error('DEV setup request failed: HTTP '+r.status);
 const t=await r.text();return t?JSON.parse(t):null;
}
const session=await req('/auth/v1/token?grant_type=password',{email:process.env.DEV_TEST_USER_EMAIL,password:process.env.DEV_TEST_USER_PASSWORD});
const owner=session.user.id;
assert.notEqual(owner,'feb42e04-41d2-4e71-a377-ec882c3ea99b');
token=session.access_token;
await req('/rest/v1/rpc/ensure_my_ledger',{});
const rows=await req('/rest/v1/ledgers?select=id,owner_id');
assert.equal(rows.length,1);
assert.equal(rows[0].owner_id,owner);
const ledger=rows[0].id;
assert.notEqual(ledger,'93def825-755a-4619-879c-d776e2e8db67');
const existing=await req('/rest/v1/billing_settings_versions?select=id&ledger_id=eq.'+ledger);
if(!existing.length){
 await req('/rest/v1/billing_settings_versions',{ledger_id:ledger,effective_from:new Date().toISOString().slice(0,10),teacher_name:'DEV Regression Test',teacher_address:{street:'Test 1',postcode:'12345',city:'Teststadt'},teacher_email:'test@example.invalid',tax_number:'123/456/78901',iban:'DE89370400440532013000',vat_mode:'small_business'});
}
console.log('DEV_TEST_OWNER_ID='+owner);
console.log('DEV_TEST_LEDGER_ID='+ledger);
console.log('Existing billing settings are preserved; verify completeness before regression.');
