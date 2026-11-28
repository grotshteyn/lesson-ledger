import {actionBar} from './frontend/action-bar.js';
import {sectionSummary,openSectionSheet,saveBillingSection,parseSection} from './frontend/settings-sections.js?v=numbering-payment-89';
import {shellMarkup,bindShell} from './frontend/shell.js?v=fab-162';
import {mountStudents} from './students/students.js?v=action-rules-162';
import {mountLessons} from './lessons/lessons.js?v=action-rules-162';
import {mountInvoices,supabaseInvoiceAdapter} from './invoices/invoices.js?v=action-rules-162';
import {createClient} from 'https://esm.sh/@supabase/supabase-js@2.57.0';
const supabase=createClient('https://zcszskoegwgcjgqsfmfx.supabase.co','sb_publishable_7U5badP6_IAFBOOYKNNF6A_ZW4XqSK0',{auth:{detectSessionInUrl:true,autoRefreshToken:true,persistSession:true}});
const root=document.querySelector('#app');let user=null,ledger=null,settings=null,step=0,draft={},editing=false;const today=()=>{const d=new Date();return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`};
const nextMonthFirst=()=>{const d=new Date();return `${d.getFullYear()+(d.getMonth()===11?1:0)}-${String((d.getMonth()+1)%12+1).padStart(2,'0')}-01`};
const steps=[['teacher_name','Welcher Name soll auf deinen Rechnungen stehen?'],['teacher_address','Wie lautet deine Postanschrift?'],['teacher_email','Unter welcher E-Mail-Adresse können dich Zahlende erreichen?'],['tax_number','Wie lautet deine Steuernummer?'],['vat_mode','Wie berechnest du Umsatzsteuer?'],['iban','Wohin sollen Zahlende überweisen?'],['payment_days','Wie viele Tage haben Zahlende zum Bezahlen?'],['cancellation_rule','Deine Stornoregel'],['invoice_numbering','Rechnungsnummerierung'],['summary','Alles richtig?']];
const escapeHTML=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const $=id=>document.getElementById(id);
const button=(label,id,kind='primary')=>'<button type="button" id="'+id+'" class="'+kind+'">'+label+'</button>';
const frame=(html,screen='')=>{document.body.className=screen;root.innerHTML='<main class="shell">'+html+'</main>'};
const germanError=e=>{const message=String(e?.message||e||'');if(/invalid login credentials/i.test(message))return 'E-Mail-Adresse oder Passwort ist falsch.';if(/email not confirmed/i.test(message))return 'Bitte bestätige zuerst deine E-Mail-Adresse.';if(/rate limit|too many requests|over_email_send_rate_limit/i.test(message))return 'Zu viele Versuche. Bitte warte und versuche es später erneut.';if(/failed to fetch|network|fetch failed/i.test(message))return 'Verbindung fehlgeschlagen. Bitte prüfe deine Internetverbindung.';return 'Die Aktion konnte nicht abgeschlossen werden. Bitte versuche es erneut.';};
const err=e=>{const n=$('error');if(n)n.textContent=germanError(e)};
const addr=()=>draft.teacher_address||{street:'',postcode:'',city:'',country:'Deutschland'};
const ibanValid=s=>{let v=(s||'').replace(/\s/g,'').toUpperCase();if(!/^[A-Z]{2}[0-9A-Z]{13,32}$/.test(v))return false;v=v.slice(4)+v.slice(0,4);let r=0;for(const c of v){const str=/[A-Z]/.test(c)?String(c.charCodeAt(0)-55):c;for(const digit of str)r=(r*10+Number(digit))%97}return r===1};
const missing=s=>[['tax_number','Steuernummer'],['vat_mode','Umsatzsteuer'],['iban','IBAN']].filter(([k])=>!s?.[k]||s[k]==='unsure');
const draftKey=()=>`ll-draft:${user?.id||'guest'}`;const stepKey=()=>`ll-step:${user?.id||'guest'}`;const lastUseKey=()=>`ll-last-use:${user?.id||'guest'}`;const DAY=86400000;let otpSentAt=0,recoveryMode=false;const defaultDraft=()=>({teacher_name:'',teacher_address:{street:'',postcode:'',city:'',country:'Deutschland'},teacher_email:user?.email||'',tax_number:'',vat_mode:'',iban:'',bank_name:'',payment_days:14,cancellation_rule:'24h',phone:''});
function login(){
 frame('<div class="auth-heading"><div class="auth-mark" aria-hidden="true"></div><h1>Lesson Ledger</h1><p class="muted">Unterricht, Notizen und Rechnungen für Privatlehrkräfte.</p></div>'+
 '<form id="loginForm" class="card auth-card"><h2>Anmelden</h2>'+
 '<label class="field">E-Mail<input id="email" type="email" autocomplete="email" required placeholder="name@beispiel.de"></label>'+
 '<label class="field">Passwort<input id="password" type="password" autocomplete="current-password" required></label>'+
 '<button class="primary" type="submit" id="passwordBtn">Anmelden</button>'+
 '<p id="error" class="error" role="alert"></p>'+
 '<button type="button" class="link" id="forgotPassword">Passwort festlegen oder zurücksetzen</button>'+
 '<button type="button" class="link" id="emailFallback">Stattdessen E-Mail-Code verwenden</button>'+
 '<p class="muted small">Noch kein Konto? <button type="button" class="link" id="createAccount">Konto erstellen</button></p></form>','setup-screen');
 $('loginForm').onsubmit=async e=>{
  e.preventDefault();const email=$('email').value.trim(),password=$('password').value;
  $('passwordBtn').disabled=true;
  const {error}=await supabase.auth.signInWithPassword({email,password});
  if(error){$('passwordBtn').disabled=false;return err(error);}
  await load();
 };
 $('forgotPassword').onclick=()=>passwordRecovery();
 $('emailFallback').onclick=()=>emailCodeLogin();
 $('createAccount').onclick=()=>register();
}
function emailCodeLogin(){
 frame('<h1>Mit E-Mail anmelden</h1><p class="muted">Wir senden einen Anmeldecode oder Link per E-Mail. Es gelten Versandlimits.</p><div class="card">'+
 '<label class="field">E-Mail<input id="email" type="email" autocomplete="email"></label>'+
 button('Anmelde-E-Mail senden','emailBtn')+'<p id="error" class="error" role="alert"></p>'+button('Zurück zur Passwortanmeldung','backLogin','secondary')+'</div>','setup-screen');
 $('backLogin').onclick=login;
 $('emailBtn').onclick=async()=>{
  const email=$('email').value.trim();
  if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))return err('Bitte eine gültige E-Mail-Adresse eingeben.');
  $('emailBtn').disabled=true;
  const {error}=await supabase.auth.signInWithOtp({email,options:{emailRedirectTo:location.href.split('?')[0].split('#')[0],shouldCreateUser:false}});
  if(error){$('emailBtn').disabled=false;return err(error);}
  otpSentAt=Date.now();verify(email);
 };
}
function passwordRecovery(){
 frame('<h1>Passwort festlegen oder zurücksetzen</h1><p class="muted">Verwende die E-Mail-Adresse deines bestehenden Kontos, damit Schüler und Einstellungen erhalten bleiben. Wir senden einen Wiederherstellungslink.</p>'+
 '<form id="recoveryForm" class="card"><label class="field">E-Mail-Adresse des Kontos<input id="recoveryEmail" type="email" autocomplete="email" required></label>'+
 '<button type="submit" class="primary" id="sendRecovery">Wiederherstellungslink senden</button><p id="error" class="error" role="alert"></p>'+
 button('Zurück zur Anmeldung','backLogin','secondary')+'</form>','setup-screen');
 $('backLogin').onclick=login;
 $('recoveryForm').onsubmit=async e=>{
  e.preventDefault();const email=$('recoveryEmail').value.trim();$('sendRecovery').disabled=true;
  const {error}=await supabase.auth.resetPasswordForEmail(email,{redirectTo:location.origin+location.pathname});
  if(error){$('sendRecovery').disabled=false;return err(error);}
  frame('<h1>Prüfe dein Postfach</h1><p>Öffne den Link in der E-Mail, um ein Passwort festzulegen. Falls das Versandlimit erreicht ist, warte vor einem neuen Versuch.</p>'+button('Zurück zur Anmeldung','backLogin','secondary'),'setup-screen');
  $('backLogin').onclick=login;
 };
}
function choosePassword(){
 frame('<h1>Passwort festlegen</h1><p class="muted">Dein bestehendes Konto und deine Daten bleiben erhalten.</p>'+
 '<form id="newPasswordForm" class="card">'+
 '<label class="field">Neues Passwort<input id="newPassword" type="password" autocomplete="new-password" minlength="12" required></label>'+
 '<label class="field">Passwort bestätigen<input id="confirmPassword" type="password" autocomplete="new-password" minlength="12" required></label>'+
 '<p id="error" class="error" role="alert"></p><button type="submit" id="savePassword" class="primary">Passwort speichern</button></form>','setup-screen');
 $('newPasswordForm').onsubmit=async e=>{
  e.preventDefault();const password=$('newPassword').value;
  if(password.length<12)return err('Bitte mindestens 12 Zeichen verwenden.');
  if(password!==$('confirmPassword').value)return err('Die Passwörter stimmen nicht überein.');
  $('savePassword').disabled=true;
  const {error}=await supabase.auth.updateUser({password});
  if(error){$('savePassword').disabled=false;return err(error);}
  recoveryMode=false;await load();
 };
}
function register(){
 frame('<h1>Konto erstellen</h1><p class="muted">Du hast bereits ein Konto? Gehe zurück und wähle „Passwort festlegen oder zurücksetzen“, damit deine Daten erhalten bleiben.</p>'+
 '<form id="registerForm" class="card"><label class="field">E-Mail<input id="registerEmail" type="email" autocomplete="email" required></label>'+
 '<label class="field">Passwort (mindestens 12 Zeichen)<input id="registerPassword" type="password" autocomplete="new-password" minlength="12" required></label>'+
 '<p id="error" class="error" role="alert"></p><button class="primary" id="registerBtn" type="submit">Konto erstellen</button>'+
 button('Zurück zur Anmeldung','backLogin','secondary')+'</form>','setup-screen');
 $('backLogin').onclick=login;
 $('registerForm').onsubmit=async e=>{
  e.preventDefault();$('registerBtn').disabled=true;
  const {data,error}=await supabase.auth.signUp({email:$('registerEmail').value.trim(),password:$('registerPassword').value,options:{emailRedirectTo:location.origin+location.pathname}});
  if(error){$('registerBtn').disabled=false;return err(error);}
  if(data.session)return load();
  frame('<h1>Prüfe dein Postfach</h1><p>Bestätige bei einem neuen Konto deine E-Mail-Adresse. Bestehende Nutzer sollten stattdessen ihr Passwort zurücksetzen.</p>'+button('Zurück zur Anmeldung','backLogin','secondary'),'setup-screen');
  $('backLogin').onclick=login;
 };
}

function verify(email){frame('<p class="eyebrow">Anmeldung</p><h1>Prüfe dein Postfach</h1><p>Wir haben eine Anmeldung an <strong>'+escapeHTML(email)+'</strong> geschickt.</p><p class="muted">Öffne den Link oder gib den sechsstelligen Code ein.</p><div class="card"><label class="field">Bestätigungscode<input id="otp" inputmode="numeric" maxlength="6" autocomplete="one-time-code"></label>'+button('Code bestätigen','check')+'<p id="error" class="error" role="alert"></p><button class="link" id="resend">Code erneut senden</button><button class="link" id="wrong">Falsche Adresse?</button></div>');$('wrong').onclick=login;$('resend').onclick=async()=>{if(Date.now()-otpSentAt<60000)return err('Bitte warte 60 Sekunden, bevor du einen neuen Code anforderst.');const {error}=await supabase.auth.signInWithOtp({email,options:{emailRedirectTo:location.href.split('?')[0].split('#')[0],shouldCreateUser:false}});if(error)return err(error);otpSentAt=Date.now();$('error').textContent='Ein neuer Code wurde angefordert.'};$('check').onclick=async()=>{const {error}=await supabase.auth.verifyOtp({email,token:$('otp').value.trim(),type:'email'});if(error)err(error);else await load()}}
async function load(){if(recoveryMode)return;const {data:{user:u}}=await supabase.auth.getUser();if(recoveryMode)return;user=u;if(!u)return login();const last=Number(localStorage.getItem(lastUseKey())||0);if(last&&Date.now()-last>30*DAY){await supabase.auth.signOut({scope:'local'});user=null;return login()}localStorage.setItem(lastUseKey(),String(Date.now()));let r=await supabase.rpc('ensure_my_ledger');if(r.error)return frame('<h1>Verbindung fehlgeschlagen</h1><p class="error">'+escapeHTML(r.error.message)+'</p>');ledger=r.data;const q=await supabase.from('billing_settings_versions').select('*').eq('ledger_id',ledger).lte('effective_from',today()).order('effective_from',{ascending:false}).order('created_at',{ascending:false}).limit(1);if(q.error)return frame('<p class="error">'+escapeHTML(q.error.message)+'</p>');settings=q.data?.[0]||null;if(settings)routeTab('lessons');else{draft=JSON.parse(localStorage.getItem(draftKey())||'null')||defaultDraft();step=Math.min(steps.length-1,Math.max(0,Number(localStorage.getItem(stepKey())||0)));setup()}}
function field(key,label,value='',type='text'){return '<label class="field">'+label+'<input id="'+key+'" type="'+type+'" value="'+escapeHTML(value)+'"></label>'}
function setupFieldError(target,message){const el=typeof target==='string'?$(target):target;if(!el)return;const holder=el.closest('label')||el;const id='setup-error-'+(el.id||el.name||'choice');let msg=$(id);if(!msg){msg=document.createElement('span');msg.id=id;msg.className='setup-field-error';msg.setAttribute('role','alert');holder.append(msg);}msg.textContent=message;el.setAttribute('aria-invalid','true');el.setAttribute('aria-describedby',id);const clear=()=>{msg.remove();el.removeAttribute('aria-invalid');el.removeAttribute('aria-describedby');};el.addEventListener('input',clear,{once:true});el.addEventListener('change',clear,{once:true});}
async function setup(){const [key,title]=steps[step];let body='';let numbering=null;if(key==='invoice_numbering'){try{numbering=await readNumbering();}catch(e){body='<p class="error">'+escapeHTML(numberingError(e))+'</p>';}}if(key==='invoice_numbering'){if(numbering)body=numberingFields(numbering,draft.invoiceNumbering?.number??numbering.next_number);}else if(key==='teacher_address'){const a=addr();body=field('street','Straße und Hausnummer',a.street)+field('postcode','Postleitzahl',a.postcode)+field('city','Ort',a.city)+field('country','Land',a.country||'Deutschland')}
else if(key==='vat_mode'){body=[['small_business','Kleinunternehmer (§ 19 UStG)','Ich berechne keine Umsatzsteuer.'],['exempt_teaching','Steuerfreier Unterricht (§ 4 Nr. 21 UStG)','Ich habe eine entsprechende Bescheinigung.'],['regular_19','Regulär 19 %','Meine Preise enthalten Umsatzsteuer.'],['unsure','Ich bin mir nicht sicher','Rechnungen bleiben gesperrt, bis du dich entschieden hast.']].map(([v,l,d])=>'<label class="choice"><input type="radio" name="vat_mode" value="'+v+'" '+(draft.vat_mode===v?'checked':'')+'><strong>'+l+'</strong><p class="muted small">'+d+'</p></label>').join('')}
else if(key==='iban')body=field('iban','IBAN',draft.iban)+field('bank_name','Bankname (optional)',draft.bank_name);
else if(key==='cancellation_rule')body='<div class="notice">Kostenlos bis 24 Stunden vor dem Termin. Danach wird die Stunde berechnet.</div>';
else if(key==='summary')body='<p class="muted small">Mit Zurück kannst du Angaben vor dem Speichern korrigieren.</p>'+Object.entries({Name:draft.teacher_name,Adresse:Object.values(addr()).join(', '),Kontakt:draft.teacher_email,Steuernummer:draft.tax_number||'Fehlt',Umsatzsteuer:({small_business:'Kleinunternehmer (§ 19 UStG)',exempt_teaching:'Steuerfreier Unterricht (§ 4 Nr. 21 UStG)',regular_19:'Regulär 19 %',unsure:'Noch nicht festgelegt'})[draft.vat_mode]||'Noch nicht festgelegt',IBAN:draft.iban||'Fehlt',Zahlungsfrist:draft.payment_days+' Tage',Stornoregel:'24 Stunden', 'Erste Rechnungsnummer':draft.invoiceNumbering?.display||'Wird vom Backend vergeben'}).map(([k,v])=>'<div class="summary"><strong>'+escapeHTML(k)+'</strong><span>'+escapeHTML(v)+'</span></div>').join('');
else body=field(key,key==='teacher_name'?'Name':key==='teacher_email'?'Kontakt-E-Mail':key==='tax_number'?'Steuernummer':'Tage',draft[key],key==='teacher_email'?'email':key==='payment_days'?'number':'text');
frame('<p class="eyebrow">Einrichtung · Schritt '+(step+1)+' von '+steps.length+'</p><div class="progress"><div style="width:'+((step+1)/steps.length*100)+'%"></div></div><h1>'+title+'</h1><div class="card">'+body+'<p id="error" class="error" role="alert"></p><div class="actions">'+button('Zurück','back','secondary')+'<div class="setup-next-column">'+button(key==='summary'?'Bestätigen':'Weiter','next')+(key==='tax_number'||key==='vat_mode'||key==='iban'?'<button type="button" id="skip" class="link">Überspringen</button>':'')+'</div></div>'+'</div>','setup-screen');if(key==='invoice_numbering'&&numbering)bindNumbering(root);$('back').onclick=()=>{if(step>0){step--;persist();setup()}};$('skip')?.addEventListener('click',()=>{if(key==='iban'){draft.iban='';draft.bank_name=''}else draft[key]='';step++;persist();setup()});$('next').onclick=async()=>{if(key==='summary')return save();if(key==='invoice_numbering'){if(!numbering)return setup();try{const n=numbering.editable?numberingValue(root,numbering):numbering.next_number;draft.invoiceNumbering={number:n,year:numbering.year,display:numbering.editable?formatNumbering(numbering,n):numbering.next_invoice_number,editable:numbering.editable};}catch(e){setupFieldError(root.querySelector('[name=invoice_start]'),numberingError(e));return;}}else if(key==='teacher_address'){const a={street:$('street').value.trim(),postcode:$('postcode').value.trim(),city:$('city').value.trim(),country:$('country').value.trim()||'Deutschland'};let invalid=false;if(!a.street){setupFieldError('street','Bitte Straße und Hausnummer eingeben.');invalid=true;}if(!/^[0-9]{5}$/.test(a.postcode)){setupFieldError('postcode','Bitte eine fünfstellige Postleitzahl eingeben.');invalid=true;}if(!a.city){setupFieldError('city','Bitte Ort eingeben.');invalid=true;}if(invalid)return;draft.teacher_address=a}
else if(key==='vat_mode'){const v=document.querySelector('input[name=vat_mode]:checked');if(!v){const first=root.querySelector('input[name=vat_mode]');setupFieldError(first,'Bitte eine Umsatzsteueroption auswählen.');root.querySelectorAll('input[name=vat_mode]').forEach(x=>x.addEventListener('change',()=>{ $('setup-error-vat_mode')?.remove();first.removeAttribute('aria-invalid');first.removeAttribute('aria-describedby');},{once:true}));return;}draft.vat_mode=v.value}
else if(key==='iban'){const v=$('iban').value.trim();if(v&&!ibanValid(v))return setupFieldError('iban','Die IBAN ist ungültig. Bitte prüfe sie.');draft.iban=v.replace(/\s/g,'').toUpperCase();draft.bank_name=$('bank_name').value.trim()}
else if(key!=='cancellation_rule'){const v=$(key).value.trim();if((key==='teacher_name'||key==='teacher_email')&&!v)return setupFieldError(key,key==='teacher_name'?'Bitte deinen Namen eingeben.':'Bitte deine Kontakt-E-Mail eingeben.');if(key==='teacher_email'&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v))return setupFieldError(key,'Bitte eine gültige E-Mail-Adresse eingeben.');if(key==='payment_days'&&(!Number.isInteger(Number(v))||Number(v)<1||Number(v)>365))return setupFieldError(key,'Bitte eine ganze Zahl zwischen 1 und 365 eingeben.');draft[key]=key==='payment_days'?Number(v):v}step++;persist();setup()}}
function persist(){localStorage.setItem(draftKey(),JSON.stringify(draft));localStorage.setItem(stepKey(),String(step))}
async function save(){const next=$('next');if(next.disabled)return;next.disabled=true;const {invoiceNumbering,...billingDraft}=draft;try{if(invoiceNumbering?.editable)await writeNumbering(invoiceNumbering.number,invoiceNumbering.year);}catch(e){$('error').textContent=numberingError(e);next.disabled=false;return;}const data={...billingDraft,vat_mode:draft.vat_mode||'unsure',ledger_id:ledger,effective_from:today()};const {error}=await supabase.from('billing_settings_versions').insert(data);if(error){next.disabled=false;return err(error);}localStorage.removeItem(draftKey());localStorage.removeItem(stepKey());editing=false;await load()}
function lessonSummary(x){
 const status=x.no_show?'Nicht erschienen':x.status==='held'?'Gehalten':x.status==='cancelled_billable'?'Spät abgesagt':'Rechtzeitig abgesagt';
 const date=new Date(x.lesson_date+'T12:00:00').toLocaleDateString('de-DE',{day:'2-digit',month:'2-digit',year:'numeric'});
 return escapeHTML(date)+' · '+escapeHTML(status)+' · '+escapeHTML(String(x.minutes))+' Min.';
}
async function lessonStudentNames(){
 const {data,error}=await supabase.from('student_versions').select('student_id,student_name,effective_from,created_at').lte('effective_from',today()).order('effective_from',{ascending:false}).order('created_at',{ascending:false});
 if(error)throw error;
 const names=new Map();
 for(const v of data||[])if(!names.has(v.student_id))names.set(v.student_id,v.student_name);
 return names;
}
function lessonRow(x,names){
 return '<button class="student-item" data-lesson="'+escapeHTML(x.id)+'" data-student="'+escapeHTML(x.student_id)+'"><span><strong>'+escapeHTML(names.get(x.student_id)||'Unbekannter Schüler')+'</strong><span>'+lessonSummary(x)+'</span></span><span aria-hidden="true">›</span></button>';
}
function wireLessonRows(target){
 target.querySelectorAll('[data-lesson]').forEach(b=>b.onclick=()=>lessonDetails(b.dataset.lesson,b.dataset.student));
}
function lessonGroups(lessons,reference=today()){
 const current=new Date(reference+'T12:00:00');
 const monday=new Date(current);monday.setDate(current.getDate()-(current.getDay()+6)%7);
 const lastMonday=new Date(monday);lastMonday.setDate(monday.getDate()-7);
 const monthStart=new Date(current.getFullYear(),current.getMonth(),1);
 const lastMonthStart=new Date(current.getFullYear(),current.getMonth()-1,1);
 const day=d=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');
 const groups=[
  {title:'Diese Woche',items:[]},
  {title:'Letzte Woche',items:[]},
  {title:'Seit Anfang des Monats',items:[]},
  {title:'Letzter Monat',items:[]},
  {title:'Ältere Stunden',items:[]}
 ];
 for(const x of lessons){
  const d=x.lesson_date;
  const index=d>=day(monday)?0:d>=day(lastMonday)?1:d>=day(monthStart)?2:d>=day(lastMonthStart)?3:4;
  groups[index].items.push(x);
 }
 return groups.filter(g=>g.items.length);
}
let activeModule=null, activeTab='lessons';
function disposeModule(){if(activeModule){const old=activeModule;activeModule=null;if(typeof old==='function')old();else old.destroy?.();}}
function renderTab(tab,content='',actionLabel=''){
 disposeModule();activeTab=tab;
 frame(shellMarkup({tab,content:'<div id="ll-module-root">'+content+'</div>',actionLabel}),'tab-screen');
 bindShell(root,{navigate:routeTab,settings:()=>{disposeModule();settingsPage();},create:()=>{if(tab==='students')activeModule?.create?.();else if(tab==='lessons')activeModule?.createLesson?.();else if(tab==='invoices')activeModule?.create?.();}});
}
function routeTab(tab,options={}){

 renderTab(tab);
 const mountRoot=$('ll-module-root');
 if(tab==='invoices'){
  activeModule=mountInvoices({root:mountRoot,adapter:supabaseInvoiceAdapter(supabase),initialInvoiceId:options.invoiceId,onBack:options.returnLessonId?()=>routeTab('lessons',{lessonId:options.returnLessonId,studentId:options.returnStudentId}):null,onSubpageChange:hidden=>{root.querySelector('.ll-tabs')?.classList.toggle('ll-hidden',hidden);root.querySelector('.ll-header')?.classList.toggle('ll-hidden',hidden);}});
 }else if(tab==='students'){
  activeModule=mountStudents({root:mountRoot,supabase,today,onSubpageChange:hidden=>{root.querySelector('.ll-tabs')?.classList.toggle('ll-hidden',hidden);root.querySelector('.ll-header')?.classList.toggle('ll-hidden',hidden);},onLessonCreate:id=>routeTab('lessons',{studentId:id}),onLessonOpen:(id,studentId)=>routeTab('lessons',{lessonId:id,studentId})});
  if(options.studentId)activeModule.open?.(options.studentId,'lessons');
 }else{
  activeModule=mountLessons({root:mountRoot,supabase,today,onSubpageChange:hidden=>{root.querySelector('.ll-tabs')?.classList.toggle('ll-hidden',hidden);root.querySelector('.ll-header')?.classList.toggle('ll-hidden',hidden);},initialStudentId:options.studentId,initialLessonId:options.lessonId,onInvoiceOpen:(invoiceId,lessonId,studentId)=>routeTab('invoices',{invoiceId,returnLessonId:lessonId,returnStudentId:studentId}),onBack:()=>options.studentId?routeTab('students',{studentId:options.studentId}):routeTab('lessons')});
  if(options.lessonId)activeModule.openLesson(options.lessonId,options.studentId);
  else if(options.studentId)activeModule.createLesson(options.studentId);
 }
}
function invoicesPage(){routeTab('invoices');}
function home(){return routeTab('lessons');}
function legacyHome(){
 frame('<div class="row"><h1>Hallo, '+escapeHTML(settings.teacher_name.split(/\\s+/)[0])+'</h1><button class="secondary" id="settingsBtn">Einstellungen</button></div>'+
 '<section class="card dashboard-card"><div class="row dashboard-card-heading"><h2>Stunden</h2>'+button('Alle anzeigen','homeAllLessons','secondary')+'</div><div id="homeLessons" aria-live="polite"><p class="muted">Stunden werden geladen …</p></div></section>'+
 '<section class="card dashboard-card"><button id="addStudent" class="student-directory-button">Alle Schüler anzeigen <span aria-hidden="true">›</span></button></section>'+
 '<section class="card dashboard-card"><h2>Rechnungen</h2><p class="muted">Die Rechnungsfunktion kommt bald.</p></section>');
 $('settingsBtn').onclick=settingsPage;
 $('homeAllLessons').onclick=allLessonsPage;
 $('addStudent').onclick=()=>studentsPage();
 Promise.all([
  supabase.from('active_lessons').select('id,student_id,lesson_date,status,no_show,minutes').order('lesson_date',{ascending:false}).order('created_at',{ascending:false}).limit(3),
  lessonStudentNames()
 ]).then(([lessons,names])=>{
  const target=$('homeLessons');if(!target)return;
  if(lessons.error)throw lessons.error;
  target.innerHTML=(lessons.data||[]).length?lessons.data.map(x=>lessonRow(x,names)).join(''):'<p class="muted">Noch keine Stunden erfasst.</p>';
  wireLessonRows(target);
 }).catch(()=>{if($('homeLessons'))$('homeLessons').textContent='Stunden konnten nicht geladen werden.';});
}
async function allLessonsPage(){
 renderTab('lessons','<section class="card"><div id="allLessonsList" aria-live="polite"><p class="muted">Stunden werden geladen …</p></div></section>', '+ Stunde erfassen');
 try{
  const [lessons,names]=await Promise.all([
   supabase.from('active_lessons').select('id,student_id,lesson_date,status,no_show,minutes').order('lesson_date',{ascending:false}).order('created_at',{ascending:false}).limit(500),
   lessonStudentNames()
  ]);
  const target=$('allLessonsList');if(!target)return;
  if(lessons.error)throw lessons.error;
  target.innerHTML=(lessons.data||[]).length?lessonGroups(lessons.data).map(g=>'<section class="lesson-week-group"><h2>'+g.title+'</h2>'+g.items.map(x=>lessonRow(x,names)).join('')+'</section>').join(''):'<p class="muted">Noch keine Stunden erfasst.</p>';
  wireLessonRows(target);
 }catch(error){if($('allLessonsList'))$('allLessonsList').textContent='Stunden konnten nicht geladen werden.';}
}

async function readNumbering(){const {data,error}=await supabase.rpc('get_invoice_numbering');if(error)throw error;return data;}
async function writeNumbering(number,year){const {data,error}=await supabase.rpc('set_invoice_numbering',{p_next_number:number,p_expected_year:year});if(error)throw error;return data;}
function numberingError(e){return ({invalid_next_number:'Bitte eine gültige Rechnungsnummer zwischen 0001 und 9999 eingeben.',invoice_year_changed:'Das Rechnungsjahr hat sich geändert. Bitte öffne die Einstellung erneut.',invoice_numbering_locked:'Die Nummerierung kann nach der ersten Rechnung nicht mehr geändert werden.'})[e.message]||germanError(e);}
function formatNumbering(n,value){return String(n.next_invoice_number||'').slice(0,-4)+String(value).padStart(4,'0');}
function numberingFields(n,value){if(!n.editable||n.exhausted)return '<p>'+escapeHTML(n.exhausted?'Nummernkreis ausgeschöpft':n.next_invoice_number)+'</p>';const custom=value!==1;return '<div class="ll-status-segment ll-segment ll-number-segment" role="group" aria-label="Rechnungsnummerierung"><button type="button" data-number-mode="yes" aria-pressed="'+(!custom)+'">Neu beginnen</button><button type="button" data-number-mode="no" aria-pressed="'+custom+'">Fortführen</button></div><div data-number-field '+(custom?'':'hidden')+'><label class="ll-setting-field"><span>Nächste Rechnungsnummer</span><input name="invoice_start" value="'+escapeHTML(formatNumbering(n,value))+'"></label></div>';}
function bindNumbering(el){const buttons=el.querySelectorAll('[data-number-mode]');buttons.forEach(b=>b.onclick=()=>{buttons.forEach(x=>x.setAttribute('aria-pressed',String(x===b)));el.querySelector('[data-number-field]').hidden=b.dataset.numberMode==='yes';});}
function numberingValue(el,n){if(el.querySelector('[data-number-mode="yes"]').getAttribute('aria-pressed')==='true')return 1;const value=el.querySelector('[name="invoice_start"]').value.trim(),prefix=String(n.next_invoice_number).slice(0,-4),suffix=value.slice(prefix.length);if(!value.startsWith(prefix)||!/^\d{1,4}$/.test(suffix)||Number(suffix)<1)throw Error('invalid_next_number');return Number(suffix);}
async function settingsPage(){
 const previousScreen=root.firstElementChild;let numbering=null;try{numbering=await readNumbering();}catch(e){numbering={editable:false,next_invoice_number:'Nicht verfügbar'};}if(root.firstElementChild!==previousScreen)return;
 const account='<section class="ll-setting-section"><div class="ll-setting-heading"><h2>Konto</h2><button type="button" id="ll-account-edit">Bearbeiten</button></div><div class="ll-setting-summary"><span>Anmelde-E-Mail</span><strong>'+escapeHTML(user.email)+'</strong></div><p id="ll-account-status" role="status"></p><button type="button" class="ll-setting-save ll-setting-secondary" id="ll-logout">Abmelden</button><button type="button" class="ll-setting-save ll-setting-secondary" id="ll-logout-all">Überall abmelden</button></section>';
 frame('<div class="ll-settings-page"><header class="ll-settings-heading"><h1>Einstellungen</h1></header>'+account+sectionSummary('contact',settings)+sectionSummary('payment',{...settings,invoiceNumbering:numbering})+actionBar('<button type="button" id="ll-settings-close">Zurück</button>',{count:1,context:'settings'})+'</div>','settings-screen');
 $('ll-settings-close').onclick=()=>routeTab(activeTab);
 $('ll-account-edit').onclick=()=>openSectionSheet({section:'account',data:{email:user.email},onSave:async form=>{
  const email=form.elements.email.value.trim(),password=form.elements.password.value,confirmation=form.elements.confirm_password.value;
  if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))throw Error('Bitte eine gültige E-Mail-Adresse eingeben.');
  if(password||confirmation){if(password.length<12)throw Error('Bitte mindestens 12 Zeichen verwenden.');if(password!==confirmation)throw Error('Die Passwörter stimmen nicht überein.');}
  const changes={};if(email!==user.email)changes.email=email;if(password)changes.password=password;
  if(!Object.keys(changes).length)return '';
  const {data,error}=await supabase.auth.updateUser(changes);if(error)throw error;if(data?.user)user=data.user;
  return [changes.email?'Bitte bestätige die neue E-Mail-Adresse.':'',changes.password?'Passwort gespeichert.':''].filter(Boolean).join(' ');
 },onSaved:async message=>{await settingsPage();if($('ll-account-status'))$('ll-account-status').textContent=message;}});

 $('ll-logout').onclick=async()=>{await supabase.auth.signOut({scope:'local'});user=null;login();};
 $('ll-logout-all').onclick=async()=>{await supabase.auth.signOut({scope:'global'});user=null;login();};

 document.querySelectorAll('[data-edit-section]').forEach(button=>button.onclick=()=>{
  const section=button.dataset.editSection;
  openSectionSheet({section,data:{...settings,invoiceNumbering:numbering},onSave:async form=>{
   const field=form.elements.namedItem('invoice_start');
   if(field){const value=field.value.trim(),prefix=String(numbering.next_invoice_number).slice(0,-4),suffix=value.slice(prefix.length);if(!value.startsWith(prefix)||!/^\d{1,4}$/.test(suffix)||Number(suffix)<1)throw Error(numberingError(Error('invalid_next_number')));if(Number(suffix)!==numbering.next_number){parseSection(form,section,settings);try{numbering=await writeNumbering(Number(suffix),numbering.year);}catch(e){throw Error(numberingError(e));}}}
   return saveBillingSection(supabase,ledger,section,form,settings);
  },onSaved:result=>{settings=result;settingsPage();}});
 });
}

const normalizeStudentText=s=>String(s||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLocaleLowerCase('de').trim();
function editDistance(a,b){const prev=Array.from({length:b.length+1},(_,i)=>i);for(let i=1;i<=a.length;i++){let diagonal=prev[0];prev[0]=i;for(let j=1;j<=b.length;j++){const above=prev[j];prev[j]=Math.min(prev[j]+1,prev[j-1]+1,diagonal+(a[i-1]===b[j-1]?0:1));diagonal=above;}}return prev[b.length]}
function studentSearchRank(student,term){
 if(!term)return 0;
 const fields=[student.student_name,student.nickname].filter(Boolean).map(normalizeStudentText);
 const tokens=fields.flatMap(x=>x.split(/\s+/)).concat(fields);
 if(tokens.some(x=>x===term))return 0;
 if(tokens.some(x=>x.startsWith(term)))return 1;
 if(tokens.some(x=>x.includes(term)))return 2;
 const tolerance=term.length>=5?2:term.length>=3?1:0;
 return tokens.some(x=>Math.abs(x.length-term.length)<=tolerance&&editDistance(x,term)<=tolerance)?3:Infinity;
}
async function studentsPage(initialSearch=''){
 renderTab('students',
 '<label class="field">Suche<input id="studentSearch" placeholder="Name oder Kurzname" value="'+escapeHTML(typeof initialSearch==='string'?initialSearch:'')+'"></label>'+
 '<div class="student-filter-bar" role="group" aria-label="Schülerstatus">'+
 '<button class="filter-pill" data-filter="all" aria-pressed="true">Alle</button><button class="filter-pill" data-filter="active" aria-pressed="false">Aktiv</button>'+
 '<button class="filter-pill" data-filter="paused" aria-pressed="false">Pausiert</button>'+
 '<button class="filter-pill" data-filter="ended" aria-pressed="false">Beendet</button></div>'+
 '<div id="studentResults" class="student-list" aria-live="polite"></div><p id="error" class="error"></p>', '+ Schüler hinzufügen');
 let serial=0,selected='all';
 async function render(){
  const current=++serial,search=$('studentSearch').value.trim();
  const responses=await Promise.all(['active','paused','ended'].map(status=>supabase.rpc('find_students',{p_query:search,p_status:status,p_at:today()})));
  if(current!==serial)return;
  const error=responses.find(x=>x.error)?.error;
  if(error){$('studentResults').innerHTML='';return err(error);}
  const statuses=['active','paused','ended'];
  const all=responses.flatMap((r,i)=>(r.data||[]).map(x=>({...x,status:statuses[i]})));
  document.querySelectorAll('[data-filter]').forEach(b=>{const status=b.dataset.filter;b.textContent=({all:'Alle',active:'Aktiv',paused:'Pausiert',ended:'Beendet'})[status]+' ('+(status==='all'?all.length:(responses[statuses.indexOf(status)].data||[]).length)+')';b.setAttribute('aria-pressed',String(status===selected));});
  const matches=selected==='all'?all:responses[statuses.indexOf(selected)].data||[];
  $('studentResults').innerHTML=matches.length?matches.map(x=>'<div class="lesson-student-row"><button class="student-item" data-student="'+escapeHTML(x.student_id)+'"><span><strong>'+escapeHTML(x.student_name)+'</strong><span>'+escapeHTML(x.subject)+' · '+escapeHTML(x.minutes||'')+' Min.</span></span><span class="student-price">'+escapeHTML(x.billing_mode==='monthly_flat'?x.monthly_fee+' € / Monat':x.rate+' € / Stunde')+'</span></button></div>').join(''):'<p class="muted">Keine Schüler gefunden.</p>'+button('+ Schüler hinzufügen','addFromSearch','secondary');
  document.querySelectorAll('[data-student]').forEach(b=>b.onclick=()=>studentPage(b.dataset.student));
  if($('addFromSearch'))$('addFromSearch').onclick=()=>studentForm($('studentSearch').value.trim());
 }
 $('studentSearch').oninput=render;
 document.querySelectorAll('[data-filter]').forEach(b=>b.onclick=()=>{selected=b.dataset.filter;render()});
 render();
}

function studentForm(prefill=''){
 frame('<div class="row"><button id="backStudents" class="secondary" aria-label="Zurück zur Schülerübersicht">←</button><h1>Schüler hinzufügen</h1></div><div class="card">'+
 field('student_name',"Name des Schülers *",prefill)+field('nickname','Kurzname (optional)')+field('subject','Fach *')+
 '<label class="field">Unterrichtsdauer *</label><div class="segment" id="minutesSegment">'+[30,45,60,90,'Andere'].map(n=>'<button type="button" data-minutes="'+n+'" aria-pressed="'+(n===45)+'">'+n+'</button>').join('')+'</div><input type="hidden" id="minutes" value="45">'+field('customMinutes','Andere Dauer in Minuten','','number')+
 field('lessons_per_week','Stunden pro Woche',1,'number')+
 '<label class="field">Abrechnung *</label><div class="segment" id="billingSegment"><button type="button" data-billing="per_lesson" aria-pressed="true">Pro Stunde</button><button type="button" data-billing="monthly_flat" aria-pressed="false">Monatspauschale</button></div><input type="hidden" id="billing_mode" value="per_lesson">'+
 field('price','Preis pro Stunde (€) *','','number')+
 '<fieldset><legend>Wer bezahlt?</legend><label class="choice"><input type="checkbox" id="studentPays"> Schüler bezahlt selbst</label>'+
 field('payer_name','Name der zahlenden Person *')+
 field('payer_email','E-Mail (vor Rechnungsversand erforderlich)','', 'email')+
 field('payer_street','Straße und Hausnummer (vor erster Rechnung erforderlich)')+field('payer_postcode','PLZ (optional)')+field('payer_city','Ort (optional)')+'</fieldset>'+
 '<label class="field">Unterrichtsort</label><div class="segment" id="locationSegment"><button type="button" data-location="my_place" aria-pressed="false">Bei mir</button><button type="button" data-location="student_home" aria-pressed="false">Beim Schüler</button><button type="button" data-location="online" aria-pressed="false">Online</button></div><input type="hidden" id="location" value="">'+
 field('start_date','Startdatum *',today(),'date')+
 '<div class="notice">Stornoregel: Bis 24 Stunden vorher kostenlos, danach kostenpflichtig.</div>'+
 '<p id="error" class="error" role="alert"></p>'+button('Schüler speichern','saveStudent')+'</div>','student-form-screen');
 $('backStudents').onclick=()=>studentsPage();
 $('customMinutes').closest('label').hidden=true;
 document.querySelectorAll('[data-minutes]').forEach(b=>b.onclick=()=>{$('minutes').value=b.dataset.minutes==='Andere'?'custom':b.dataset.minutes;document.querySelectorAll('[data-minutes]').forEach(x=>x.setAttribute('aria-pressed',String(x===b)));$('customMinutes').closest('label').hidden=$('minutes').value!=='custom'});
 document.querySelectorAll('[data-billing]').forEach(b=>b.onclick=()=>{$('billing_mode').value=b.dataset.billing;document.querySelectorAll('[data-billing]').forEach(x=>x.setAttribute('aria-pressed',String(x===b)));$('price').closest('label').firstChild.textContent=b.dataset.billing==='monthly_flat'?'Monatspauschale (€) *':'Preis pro Stunde (€) *'});
 document.querySelectorAll('[data-location]').forEach(b=>b.onclick=()=>{$('location').value=b.dataset.location;document.querySelectorAll('[data-location]').forEach(x=>x.setAttribute('aria-pressed',String(x===b)))});
 $('studentPays').onchange=()=>{$('payer_name').value=$('studentPays').checked?$('student_name').value:''};

 $('saveStudent').onclick=async()=>{
  const get=id=>$(id).value.trim();
  const errors=[];
  if(!get('student_name'))errors.push('Name');
  if(!get('subject'))errors.push('Fach');
  if(!get('payer_name')&&!$('studentPays').checked)errors.push('Zahlende Person');
  if(!get('start_date'))errors.push('Beginn');
  if(!(Number(get('price'))>0))errors.push('Preis über 0 €');
  const duration=get('minutes')==='custom'?Number(get('customMinutes')):Number(get('minutes'));
  if(!Number.isInteger(duration)||duration<=0)errors.push('Unterrichtsdauer');
  if(!(Number(get('lessons_per_week'))>0))errors.push('Stunden pro Woche');
  if(errors.length)return err('Bitte prüfen: '+errors.join(', ')+'.');
  if(get('payer_email')&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(get('payer_email')))return err('Bitte eine gültige E-Mail-Adresse eingeben.');
  const duplicateCheck=await supabase.rpc('find_students',{p_query:get('student_name'),p_status:'active',p_at:today()});
  if(duplicateCheck.error)return err(duplicateCheck.error);
  const duplicate=(duplicateCheck.data||[]).some(x=>normalizeStudentText(x.student_name)===normalizeStudentText(get('student_name')));
  if(duplicate&&!confirm('Ein Schüler mit diesem Namen ist bereits vorhanden. Bitte prüfe, ob ein Kurzname hilft. Trotzdem speichern?'))return;
  const details={student_name:get('student_name'),nickname:get('nickname'),subject:get('subject'),minutes:duration,lessons_per_week:Number(get('lessons_per_week')),billing_mode:get('billing_mode'),price:get('price'),payer_name:$('studentPays').checked?get('student_name'):get('payer_name'),payer_email:get('payer_email'),payer_address:{street:get('payer_street'),postcode:get('payer_postcode'),city:get('payer_city'),country:'Deutschland'},location:get('location'),start_date:get('start_date')};
  $('saveStudent').disabled=true;
  const {data,error}=await supabase.rpc('create_student',{p_details:details});
  if(error){$('saveStudent').disabled=false;return err(error);}
  alert('Gespeichert: '+details.student_name+', '+details.subject+', '+details.minutes+' Min., '+details.price+' € '+(details.billing_mode==='monthly_flat'?'pro Monat':'pro Stunde'));
  studentPage(data);
 };
}

async function studentPage(id,view='lessons'){
 const [detail,status,history,events]=await Promise.all([
  supabase.rpc('student_details_at',{p_student_id:id,p_at:today()}),
  supabase.rpc('student_status_at',{p_student_id:id,p_at:today()}),
  supabase.from('student_versions').select('*').eq('student_id',id).order('effective_from',{ascending:false}).order('created_at',{ascending:false}),
  supabase.from('student_status_events').select('*').eq('student_id',id).order('effective_from',{ascending:false})
 ]);
 const error=detail.error||status.error||history.error||events.error;
 if(error){frame('<p class="error">'+escapeHTML(germanError(error))+'</p>'+button('Zurück','backStudents'));$('backStudents').onclick=()=>studentsPage();return;}
 const v=detail.data?.[0]||(history.data||[]).slice().sort((a,b)=>a.effective_from.localeCompare(b.effective_from))[0];if(!v)return studentsPage();
 const pending=(history.data||[]).filter(x=>x.effective_from>today());
 const pendingEvents=(events.data||[]).filter(x=>x.effective_from>today());
 const niceDate=d=>{if(!d)return '';const [y,m,day]=d.slice(0,10).split('-');return new Date(Number(y),Number(m)-1,Number(day)).toLocaleDateString('de-DE',{day:'numeric',month:'short',year:'numeric'});};
 const statusLabel={active:'Aktiv',paused:'Pausiert',ended:'Beendet',removed:'Entfernt'}[status.data]||'Noch nicht begonnen';
 const startDate=(history.data||[]).reduce((d,x)=>!d||x.effective_from<d?x.effective_from:d,null);
 const locationLabel={my_place:'Bei mir',student_home:'Beim Schüler',online:'Online'}[v.location]||'Nicht angegeben';
 const moneyLabel=x=>x.billing_mode==='monthly_flat'?x.monthly_fee+' € pro Monat':x.rate+' € pro Stunde';
 const isSetup=view==='setup';
 frame('<div class="student-page-heading"><div class="row"><button id="backStudents" class="secondary" aria-label="Zurück zu Schülern">←</button><div style="flex:1;min-width:0"><h1>'+escapeHTML(v.student_name)+'</h1><p class="muted">'+statusLabel+' · '+escapeHTML(v.subject)+'</p></div>'+button(isSetup?'Stunden':'Setup','toggleStudentView','secondary')+'</div></div>'+
 (isSetup?
 '<section class="card student-details-card"><h2>Schülerdetails</h2>'+
 [
  ['nickname','Kurzname',v.nickname],
  ['subject','Fach',v.subject],
  ['minutes','Unterrichtsdauer',v.minutes+' Minuten'],
  ['lessons_per_week','Stunden pro Woche',String(v.lessons_per_week)],
  ['billing_mode','Kosten und Abrechnung',moneyLabel(v)],
  ['payer_name','Zahlende Person',v.payer_name],
  ['payer_email','E-Mail der zahlenden Person',v.payer_email],
  ['payer_street','Straße und Hausnummer',v.payer_address?.street],
  ['payer_postcode','Postleitzahl',v.payer_address?.postcode],
  ['payer_city','Ort der zahlenden Person',v.payer_address?.city],
  ['location','Unterrichtsort',v.location?locationLabel:''],
  ['no_show_billable','Nicht erschienen',v.no_show_billable===false?'Nicht berechnen':'Berechnen']
 ].map(([key,label,value])=>'<div class="settings-row"><div><div class="muted">'+escapeHTML(label)+'</div><div>'+escapeHTML(value||'Nicht angegeben')+'</div></div>'+editStudentButton(key,value)+'</div>').join('')+
 '<div class="settings-row"><div><div class="muted">Stornoregel</div><div>Bis 24 Stunden vorher kostenlos, danach kostenpflichtig</div></div></div>'+
 (pending.length||pendingEvents.length?'<div class="scheduled-note">'+pending.map(x=>'<div>Ab '+niceDate(x.effective_from)+': '+escapeHTML(moneyLabel(x))+'</div>').join('')+pendingEvents.map(x=>'<div>Ab '+niceDate(x.effective_from)+': '+escapeHTML(x.event_type)+'</div>').join('')+'</div>':'')+'</section>'+
 '<div class="actions">'+button('Status ändern','statusStudent','secondary')+'</div>'+
 '<section class="card"><h2>Verlauf</h2>'+
 (history.data||[]).map((x,i)=>'<div class="history-entry">'+(i===(history.data||[]).length-1?'Schüler hinzugefügt':'Angaben gültig ab '+niceDate(x.effective_from)+': '+escapeHTML(moneyLabel(x)))+'<div class="muted">erfasst am '+niceDate(x.created_at)+'</div></div>').join('')+
 (events.data||[]).map(x=>'<div class="history-entry">'+escapeHTML(x.event_type)+' ab '+niceDate(x.effective_from)+'<div class="muted">erfasst am '+niceDate(x.created_at)+'</div></div>').join('')+'</section>'+
 '<div style="margin-top:24px">'+button('Versehentlich hinzugefügten Schüler entfernen','removeStudent','secondary')+'</div>'
 :
 '<div class="actions">'+button('+ Stunde erfassen','studentLog')+'</div>'+
 '<section class="card"><h2>Stunden</h2><div id="lessonHistory">Wird geladen …</div></section>'));
 
 $('backStudents').onclick=()=>studentsPage();
 $('toggleStudentView').onclick=()=>studentPage(id,isSetup?'lessons':'setup');
 if(isSetup){
  document.querySelectorAll('[data-direct-edit]').forEach(b=>b.onclick=()=>studentChangeForm(id,v,b.dataset.directEdit));
  $('statusStudent').onclick=()=>studentStatusForm(id,v,status.data);
  $('removeStudent').onclick=async()=>{if(!confirm('Nur entfernen, wenn noch keine Stunde erfasst wurde. Der Datensatz bleibt zur Nachvollziehbarkeit erhalten. Fortfahren?'))return;const earliest=(history.data||[]).reduce((d,x)=>!d||x.effective_from<d?x.effective_from:d,null);const {error}=await supabase.rpc('set_student_status',{p_student_id:id,p_event:'remove',p_effective_from:earliest,p_pause_until:null});if(error)return alert(germanError(error));studentsPage();};
  if(status.data==='removed')$('removeStudent').hidden=true;
 }else{
  $('studentLog').onclick=()=>logLessonSheet(id);
  loadLessonHistory(id);
 }
}
const editStudentButton=(key,value)=>'<button type="button" class="link" data-direct-edit="'+key+'" aria-label="'+(value?'Bearbeiten':'Hinzufügen')+'">'+(value?'Bearbeiten':'Hinzufügen')+'</button>';
function studentChangeForm(id,v,initialKey='billing_mode'){
 const money=v.billing_mode==='monthly_flat'?v.monthly_fee:v.rate;
 const a=v.payer_address||{};
 const changeFields=[
  ['subject','Fach',v.subject],
  ['nickname','Kurzname',v.nickname||''],
  ['minutes','Unterrichtsdauer (Minuten)',v.minutes,'number'],
  ['lessons_per_week','Stunden pro Woche',v.lessons_per_week,'number'],
  ['billing_mode','Kosten und Abrechnung',v.billing_mode],
  ['payer_name','Name der zahlenden Person',v.payer_name],
  ['payer_email','E-Mail der zahlenden Person',v.payer_email||'','email'],
  ['payer_street','Straße der zahlenden Person',a.street||''],
  ['payer_postcode','PLZ der zahlenden Person',a.postcode||''],
  ['payer_city','Ort der zahlenden Person',a.city||''],
  ['location','Unterrichtsort',v.location||''],
  ['no_show_billable','Nicht erschienen berechnen?',v.no_show_billable!==false]
 ];
 const editControl=([k,label,val,type])=>k==='billing_mode'?'<div class="billing-editor" data-edit="'+k+'"><label class="field">Abrechnungsart<select id="'+k+'"><option value="per_lesson">Pro Stunde</option><option value="monthly_flat">Monatspauschale</option></select></label><label class="field">Betrag (€)<input id="newBillingPrice" type="number" min="0.01" step="0.01" value="'+escapeHTML(String(money))+'"></label></div>':k==='no_show_billable'?'<div data-edit="'+k+'"><select id="'+k+'" aria-label="'+escapeHTML(label)+'"><option value="true">Berechnen</option><option value="false">Nicht berechnen</option></select></div>':k==='location'?'<div data-edit="'+k+'"><select id="'+k+'" aria-label="'+escapeHTML(label)+'"><option value="">Nicht angegeben</option><option value="my_place">Bei mir</option><option value="student_home">Beim Schüler</option><option value="online">Online</option></select></div>':'<div data-edit="'+k+'"><input id="'+k+'" aria-label="'+escapeHTML(label)+'" type="'+(type||'text')+'" value="'+escapeHTML(String(val??''))+'"></div>';

 frame('<div class="sheet-overlay"><section class="sheet" role="dialog" aria-modal="true" aria-labelledby="changeTitle"><div class="row"><h1 id="changeTitle">Ändern '+escapeHTML(v.student_name)+'</h1>'+button('×','backChange','secondary')+'</div>'+
 '<label class="field" hidden>Was ändern?<select id="changeType">'+changeFields.map(([k,label])=>'<option value="'+k+'">'+escapeHTML(label)+'</option>').join('')+'</select></label>'+
 '<div class="change-current"><div><span class="muted">Bisher</span><div class="notice" id="oldValue">'+escapeHTML(String(money))+' €</div></div><div><span class="muted">Neu</span><div id="editFields">'+changeFields.map(editControl).join('')+'</div></div></div>'+
 field('effective_from','Gültig ab',v.effective_from>today()?v.effective_from:v.billing_mode==='monthly_flat'&&today().slice(-2)!=='01'?nextMonthFirst():today(),'date')+
 '<p class="muted">Bereits abgerechnete Stunden und ausgestellte Rechnungen bleiben unverändert. Monatspauschalen und Pausen beginnen am Monatsersten.</p>'+
 '<div id="repriceSection" class="notice" hidden><p id="repriceSummary"></p><label class="choice"><input id="repriceLessons" type="checkbox"> Noch nicht abgerechnete Stunden ab diesem Datum mit dem neuen Preis neu erfassen</label></div>'+
 '<p id="error" class="error" role="alert"></p>'+button('Änderung speichern','saveChange')+'</section></div>','change-screen');
 $('billing_mode').value=v.billing_mode;$('location').value=v.location||'';$('no_show_billable').value=String(v.no_show_billable!==false);
 $('changeType').value=changeFields.some(x=>x[0]===initialKey)?initialKey:'billing_mode';
 const locationNames={my_place:'Bei mir',student_home:'Beim Schüler',online:'Online'};
 const selected=()=>changeFields.find(x=>x[0]===$('changeType').value);
 const show=()=>{const [key,label,old]=selected();document.querySelectorAll('[data-edit]').forEach(el=>el.hidden=el.dataset.edit!==key);$('changeTitle').textContent=label+' bearbeiten';$('oldValue').textContent=key==='billing_mode'?(money+' € '+(v.billing_mode==='monthly_flat'?'pro Monat':'pro Stunde')):key==='no_show_billable'?(v.no_show_billable===false?'Nicht berechnen':'Berechnen'):key==='location'?(locationNames[old]||'Nicht angegeben'):(old==null||old===''?'Nicht angegeben':String(old));};
 $('changeType').onchange=()=>{show();refreshReprice();};show();
 let repriceLoad=0;
 const refreshReprice=async()=>{
  const token=++repriceLoad,key=$('changeType').value,date=$('effective_from').value;
  const box=$('repriceSection');box.hidden=true;
  if(key!=='billing_mode'||!date||date>today())return;
  const [lessons,voids]=await Promise.all([
   supabase.from('lessons').select('id,invoice_id').eq('student_id',id).gte('lesson_date',date),
   supabase.from('lesson_voids').select('lesson_id')
  ]);
  if(token!==repriceLoad)return;
  if(lessons.error||voids.error){$('repriceSummary').textContent='Stunden konnten nicht geprüft werden.';box.hidden=false;$('repriceLessons').disabled=true;return;}
  const removed=new Set((voids.data||[]).map(x=>x.lesson_id));
  const eligible=(lessons.data||[]).filter(x=>!removed.has(x.id)&&!x.invoice_id);
  const invoiced=(lessons.data||[]).filter(x=>!removed.has(x.id)&&x.invoice_id);
  $('repriceSummary').textContent=eligible.length+' nicht abgerechnete Stunden betroffen. '+(invoiced.length?invoiced.length+' abgerechnete Stunden bleiben unverändert.':'');
  $('repriceLessons').disabled=!eligible.length;
  $('repriceLessons').checked=false;box.hidden=!eligible.length&&!invoiced.length;
 };
 $('effective_from').addEventListener('change',refreshReprice);
 $('billing_mode').addEventListener('change',()=>{if($('billing_mode').value==='monthly_flat'&&$('effective_from').value.slice(-2)!=='01')$('effective_from').value=nextMonthFirst();refreshReprice();});
 $('newBillingPrice').addEventListener('input',refreshReprice);
 refreshReprice();
 $('backChange').onclick=()=>studentPage(id,'setup');
 $('saveChange').onclick=async()=>{
  const g=k=>$(k).value.trim(),key=$('changeType').value;
  if(!g('effective_from'))return err('Bitte ein Gültigkeitsdatum wählen.');
  if(key==='billing_mode'&&!(Number(g('newBillingPrice'))>0))return err('Bitte einen Preis über 0 eingeben.');
  if(key==='billing_mode'&&(v.billing_mode==='monthly_flat'||g('billing_mode')==='monthly_flat')&&g('effective_from').slice(-2)!=='01'&&(g('billing_mode')!==v.billing_mode||Number(g('newBillingPrice'))!==Number(money)))return err('Änderungen an Monatspauschalen müssen am Monatsersten beginnen.');
  if((key==='minutes'||key==='lessons_per_week')&&!(Number(g(key))>0))return err('Bitte einen Wert über 0 eingeben.');
  if(['subject','payer_name'].includes(key)&&!g(key))return err('Dieses Feld ist erforderlich.');
  if(key==='payer_email'&&g(key)&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(g(key)))return err('Ungültige E-Mail-Adresse.');
  const changes={};
  if(key==='billing_mode'){changes.billing_mode=g('billing_mode');changes.price=g('newBillingPrice');}
  else if(key==='no_show_billable')changes.no_show_billable=g(key)==='true';
  else if(['minutes','lessons_per_week'].includes(key))changes[key]=Number(g(key));
  else if(['payer_street','payer_postcode','payer_city'].includes(key))changes.payer_address={...a,[{payer_street:'street',payer_postcode:'postcode',payer_city:'city'}[key]]:g(key)};
  else changes[key]=g(key);
  const priceChange=key==='billing_mode';
  const reprice=priceChange&&!!$('repriceLessons')?.checked;
  if(reprice&&!confirm('Alle nicht abgerechneten Stunden ab dem gewählten Datum neu bewerten? Die alten Einträge bleiben im Verlauf.'))return;
  $('saveChange').disabled=true;
  const rpc=priceChange?'change_student_with_repricing':'change_student';
  const params={p_student_id:id,p_effective_from:g('effective_from'),p_changes:changes};
  if(priceChange){params.p_reprice=reprice;params.p_idempotency_key=crypto.randomUUID();}
  const {error}=await supabase.rpc(rpc,params);
  if(error){$('saveChange').disabled=false;return err(error);}
  studentPage(id,'setup');
 };
}

function studentStatusForm(id,v,current){
 frame('<div class="row"><button id="backStatus" class="secondary" aria-label="Zurück zum Schüler">←</button><h1>Status ändern</h1></div><div class="card">'+
 '<p>'+escapeHTML(v.student_name)+' · aktuell: '+escapeHTML(current)+'</p>'+
 '<label class="field">Aktion<select id="statusEvent"><option value="pause">Pausieren</option><option value="restart">Wieder starten</option><option value="end">Beenden</option></select></label>'+
 field('statusDate','Gültig ab',v.billing_mode==='monthly_flat'&&today().slice(-2)!=='01'?nextMonthFirst():today(),'date')+field('pauseUntil','Pause bis (optional)','','date')+
 '<p class="muted small">Bei Monatspauschalen gelten Statusänderungen ab dem Monatsersten.</p>'+
 '<p id="error" class="error" role="alert"></p>'+button('Status speichern','saveStatus')+'</div>');
 $('backStatus').onclick=()=>studentPage(id,'setup');
 $('statusEvent').value=current==='paused'||current==='ended'?'restart':'pause';
 const toggle=()=>{$('pauseUntil').closest('label').hidden=$('statusEvent').value!=='pause';};
 $('statusEvent').onchange=toggle;toggle();
 $('saveStatus').onclick=async()=>{
  const action=$('statusEvent').value,date=$('statusDate').value,until=$('pauseUntil').value||null;
  if(!date)return err('Bitte ein Datum angeben.');
  if(!confirm('Statusänderung '+action+' ab '+date+' speichern?'))return;
  $('saveStatus').disabled=true;
  const {error}=await supabase.rpc('set_student_status',{p_student_id:id,p_event:action,p_effective_from:date,p_pause_until:action==='pause'?until:null});
  if(error){$('saveStatus').disabled=false;return err(error);}
  studentPage(id,'setup');
 };
}


async function quickLogLesson(studentId,button,key=crypto.randomUUID()){button.disabled=true;
 const args={p_student_id:studentId,p_lesson_date:today(),p_idempotency_key:key};
 let {data,error}=await supabase.rpc('log_lesson',args);
 if(!error&&data?.state==='inactive'){
  if(confirm('Schülerstatus an diesem Datum: '+data.student_status+'. Trotzdem speichern?')){args.p_confirm_inactive=true;({data,error}=await supabase.rpc('log_lesson',args));}
  else{button.disabled=false;return;}
 }
 if(!error&&data?.state==='duplicate'){
  if(confirm('Für heute ist bereits eine Stunde erfasst. Eine zweite speichern?')){args.p_confirm_duplicate=true;({data,error}=await supabase.rpc('log_lesson',args));}
  else{button.disabled=false;return;}
 }
 button.disabled=false;
 if(error){const retry=confirm('Nicht gespeichert: '+germanError(error)+' Erneut versuchen?');if(retry)return quickLogLesson(studentId,button,key);return;}
 if(data?.state!=='saved'){alert('Stunde nicht gespeichert. Bitte die Angaben prüfen.');return;}
 const row=button.closest('.lesson-student-row'),notice=document.createElement('div');
 notice.className='notice lesson-save-notice';
 const name=row?.querySelector('strong')?.textContent||'Schüler';
 const {data:defaults}=await supabase.rpc('student_details_at',{p_student_id:studentId,p_at:today()});
 const v=defaults?.[0];
 notice.textContent='Gespeichert: '+name+', '+new Date(today()+'T12:00:00').toLocaleDateString('de-DE',{day:'numeric',month:'short'})+', '+(v?.minutes||'')+' Min., '+(v?.billing_mode==='monthly_flat'?'Monatspauschale':(v?.rate??'')+' €')+'. ';
 const undo=document.createElement('button');undo.className='link';undo.textContent='Rückgängig';notice.append(undo);
 row?.after(notice);
 let allowed=true;
 const timer=setTimeout(()=>{allowed=false;undo.remove();},10000);
 undo.onclick=async()=>{if(!allowed)return;allowed=false;clearTimeout(timer);undo.disabled=true;const {error}=await supabase.rpc('void_lesson',{p_lesson_id:data.id,p_reason:'undo',p_idempotency_key:crypto.randomUUID()});notice.textContent=error?'Rückgängig fehlgeschlagen: '+germanError(error):'Stunde entfernt';};
}
const lessonMoney=x=>x.billing_mode==='monthly_flat'?0:(x.charge_override==='not_charged'?0:x.charge_override==='charged'?Number(x.rate):x.status==='cancelled_free'?0:Number(x.rate));
async function loadLessonHistory(id){
 const target=$('lessonHistory');if(!target)return;
 const [a,b,all]=await Promise.all([supabase.from('active_lessons').select('*').eq('student_id',id).order('lesson_date',{ascending:false}).limit(100),supabase.from('lesson_voids').select('lesson_id').limit(500),supabase.from('lessons').select('*').eq('student_id',id).order('lesson_date',{ascending:false}).limit(100)]);
 if(a.error||b.error||all.error){target.textContent=(a.error||b.error||all.error).message;return;}
 const voided=new Set((b.data||[]).map(x=>x.lesson_id));
 const from=new Date();from.setDate(1);from.setMonth(from.getMonth()-1);
 const cutoff=[from.getFullYear(),String(from.getMonth()+1).padStart(2,'0'),'01'].join('-');
 const lessons=(a.data||[]).filter(x=>x.lesson_date>=cutoff);
 target.innerHTML=(lessons.length?lessons.map(x=>'<button class="student-item" data-lesson="'+escapeHTML(x.id)+'"><span><strong>'+escapeHTML(x.lesson_date)+'</strong><span>'+escapeHTML(x.no_show?'Nicht erschienen':x.status==='held'?'Gehalten':x.status==='cancelled_billable'?'Spät abgesagt':'Rechtzeitig abgesagt')+' · '+x.minutes+' Min.'+(x.charge_override?' · '+(x.charge_override==='charged'?'Berechnen':'Nicht berechnen'):'')+'</span></span><span>'+lessonMoney(x).toLocaleString('de-DE',{style:'currency',currency:'EUR'})+'</span></button>').join(''):'<p class="muted">Keine Stunden im aktuellen oder vorherigen Monat.</p>')+
 '<button class="link" id="toggleLessonHistory">Verlauf einschließlich entfernter Stunden anzeigen</button><div id="voidedLessonHistory" hidden></div>';
 $('toggleLessonHistory').onclick=()=>{
  const el=$('voidedLessonHistory');el.hidden=!el.hidden;
  if(!el.hidden)el.innerHTML=(all.data||[]).map(x=>'<div class="history-entry">'+escapeHTML(x.lesson_date)+' · '+x.minutes+' Min. · '+escapeHTML(x.status)+(voided.has(x.id)?' · Entfernt':'')+'</div>').join('')||'Kein Verlauf';
 };
 target.querySelectorAll('[data-lesson]').forEach(b=>b.onclick=()=>lessonDetails(b.dataset.lesson,id));
}
async function lessonDetails(lessonId,studentId){
 const {data:x,error}=await supabase.from('lessons').select('*').eq('id',lessonId).single();
 if(error)return alert(error.message);
 frame('<div class="row"><h1>Stunde '+escapeHTML(x.lesson_date)+'</h1>'+button('Zurück','backLesson','secondary')+'</div><section class="card"><p>Status: '+escapeHTML(x.no_show?'Nicht erschienen':x.status)+'</p><p>Dauer: '+x.minutes+' Minuten</p><p>Preis: '+x.rate+' €</p><p>Berechnet: '+lessonMoney(x).toLocaleString('de-DE',{style:'currency',currency:'EUR'})+'</p><p>Abweichende Berechnung: '+escapeHTML(x.charge_override==='charged'?'Berechnen':x.charge_override==='not_charged'?'Nicht berechnen':'Keine')+'</p><p>Erfasst: '+escapeHTML(x.created_at)+'</p></section>'+(x.invoice_id?'<p class="notice">Diese Stunde ist abgerechnet. Bitte die Rechnung korrigieren. Rechnungs-ID: '+escapeHTML(x.invoice_id)+'</p>':'<div class="actions">'+button('Bearbeiten','editLesson')+button('Entfernen','removeLesson','secondary')+'</div>')+'<p id="error" class="error"></p>');
 $('backLesson').onclick=()=>studentPage(studentId);
 const remove=async(reason)=>{if(x.invoice_id)return err({message:'Bereits abgerechnet. Bitte Rechnung korrigieren.'});if(!confirm('Stunde stornieren? Der Verlauf bleibt erhalten.'))return;const {error}=await supabase.rpc('void_lesson',{p_lesson_id:lessonId,p_reason:reason,p_idempotency_key:crypto.randomUUID()});if(error)return err(error);studentPage(studentId);};
 if($('removeLesson'))$('removeLesson').onclick=()=>remove('remove');
 if($('editLesson'))$('editLesson').onclick=()=>{if(x.invoice_id)return err({message:'Bereits abgerechnet.'});logLessonSheet(studentId,x);};
}
async function logLessonSheet(studentId,original=null){
 const {data,error}=await supabase.rpc('student_details_at',{p_student_id:studentId,p_at:original?.lesson_date||today()});
 if(error||!data?.length)return alert(error?germanError(error):'Keine Schülerdaten');
 const v=data[0],flat=v.billing_mode==='monthly_flat';
 frame('<div class="sheet-overlay"><section class="sheet" role="dialog" aria-modal="true"><div class="row"><h1>Log: '+escapeHTML(v.student_name)+'</h1>'+button('×','closeLog','secondary')+'</div>'+
 '<label class="field">Art<select id="lessonStatus"><option value="held">Gehalten</option><option value="cancelled">Abgesagt</option><option value="no_show">Nicht erschienen</option></select></label>'+
 '<div class="row lesson-date-quick"><button type="button" class="secondary" id="lessonToday">Heute</button><button type="button" class="secondary" id="lessonYesterday">Gestern</button></div>'+field('lessonDate','Datum',original?.lesson_date||today(),'date')+field('lessonMinutes','Dauer (Minuten)',original?.minutes||v.minutes,'number')+
 (flat?'':'<div id="lessonPriceField">'+field('lessonRate','Preis (€)',original?.rate||v.rate,'number')+'</div>')+
 '<div id="lessonCancellation" hidden><label class="field">Wer hat abgesagt?<select id="cancelBy"><option value="student">Schüler</option><option value="teacher">Ich</option></select></label><label class="field" id="cancelTimingField">Mindestens 24 Stunden vorher?<select id="cancelInTime"><option value="false">Nein</option><option value="true">Ja</option></select></label></div>'+
 (flat?'':'<label class="field" id="lessonOverrideRow">Berechnung<select id="lessonOverride"><option value="">Nach Regel</option><option value="not_charged">Nicht berechnen</option><option value="charged">Trotzdem berechnen</option></select></label>')+
 '<p class="muted" id="lessonBillingPreview" aria-live="polite"></p><section class="lesson-recent"><h2>Letzte 14 Tage</h2><div id="recentLessons" class="muted">Wird geladen …</div></section>'+ 
 '<p id="error" class="error"></p>'+button('Speichern','saveLesson')+'</section></div>','change-screen');
 $('closeLog').onclick=()=>studentPage(studentId);
 const yesterday=()=>{const d=new Date();d.setDate(d.getDate()-1);return [d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-');};
 $('lessonToday').onclick=()=>{$('lessonDate').value=today();$('lessonDate').dispatchEvent(new Event('change'));};
 $('lessonYesterday').onclick=()=>{$('lessonDate').value=yesterday();$('lessonDate').dispatchEvent(new Event('change'));};
 const recentSince=new Date(Date.now()-13*86400000).toISOString().slice(0,10);
 const refreshRecent=async()=>{
  const [a,b]=await Promise.all([supabase.from('active_lessons').select('id,lesson_date,minutes,status,rate').eq('student_id',studentId).gte('lesson_date',recentSince).order('lesson_date',{ascending:false}).limit(50),supabase.from('lesson_voids').select('lesson_id')]);
  const el=$('recentLessons');if(!el)return;
  if(a.error||b.error){el.textContent=(a.error||b.error).message;return;}
  const voided=new Set((b.data||[]).map(x=>x.lesson_id));
  const active=(a.data||[]).filter(x=>!voided.has(x.id));
  const date=$('lessonDate')?.value;
  const draftRow={lesson_date:date,minutes:Number($('lessonMinutes').value)||0,status:$('lessonStatus').value,rate:flat?0:Number($('lessonRate').value)||0,isDraft:true};
  const rows=[...active,draftRow].filter(x=>x.lesson_date).sort((a,b)=>b.lesson_date.localeCompare(a.lesson_date)||Number(!!b.isDraft)-Number(!!a.isDraft));
  el.innerHTML=rows.map(x=>'<div class="history-entry'+(x.isDraft?' lesson-draft':'')+'" data-recent-date="'+escapeHTML(x.lesson_date)+'">'+(x.isDraft?'Neu: ':'')+escapeHTML(x.lesson_date)+' · '+x.minutes+' Min. · '+escapeHTML(x.status)+' · '+x.rate+' €</div>').join('');
  el.querySelectorAll('[data-recent-date]').forEach(x=>x.classList.toggle('lesson-duplicate',!x.classList.contains('lesson-draft')&&x.dataset.recentDate===date));
 };
 $('lessonDate').addEventListener('change',async()=>{
  const date=$('lessonDate').value;
  if(!original){
   const {data}=await supabase.rpc('student_details_at',{p_student_id:studentId,p_at:date});
   if(data?.length){$('lessonMinutes').value=data[0].minutes;if(!flat)$('lessonRate').value=data[0].rate;v.no_show_billable=data[0].no_show_billable;refresh();}
  }
  refreshRecent();
 });
 refreshRecent();

 if(original){$('lessonStatus').value=original.no_show?'no_show':original.status==='held'?'held':'cancelled';if($('lessonOverride'))$('lessonOverride').value=original.charge_override||'';if(original.cancelled_by)$('cancelBy').value=original.cancelled_by;if(original.cancelled_in_time!==null)$('cancelInTime').value=String(original.cancelled_in_time);}
 const refresh=()=>{
  $('lessonCancellation').hidden=$('lessonStatus').value!=='cancelled';
  $('cancelTimingField').hidden=$('cancelBy').value!=='student';
  const preview=$('lessonBillingPreview');if(!preview)return;
  const status=$('lessonStatus').value,override=$('lessonOverride')?.value||'';
  const billable=override==='charged'||(override!=='not_charged'&&(status==='held'||(status==='no_show'&&v.no_show_billable!==false)||(status==='cancelled'&&$('cancelBy').value==='student'&&$('cancelInTime').value==='false')));
  const cancelledFree=status==='cancelled'&&($('cancelBy').value==='teacher'||$('cancelInTime').value==='true');
  const noShowFree=status==='no_show'&&v.no_show_billable===false;
  const label=status==='held'?'Gehalten':status==='no_show'?'Nicht erschienen':cancelledFree?'Rechtzeitig / durch Lehrkraft abgesagt':'Spät abgesagt';
  const amount=(Number($('lessonRate')?.value)||0).toLocaleString('de-DE',{style:'currency',currency:'EUR'});
  preview.textContent='Wird gespeichert als: '+label+' · '+(flat?'Monatspauschale, keine zusätzliche Berechnung':billable?amount+' berechnet'+(override?' (manuell)':''):'Nicht berechnet'+(override?' (manuell)':''));
  if(noShowFree&&override!=='charged')preview.textContent+=' · No-show-Regel: kostenlos';
 };
 $('lessonStatus').onchange=()=>{refresh();refreshRecent();};$('lessonMinutes').oninput=refreshRecent;if($('lessonRate'))$('lessonRate').oninput=()=>{refresh();refreshRecent();};$('cancelBy').onchange=refresh;$('cancelInTime').onchange=refresh;if($('lessonOverride'))$('lessonOverride').onchange=refresh;if($('lessonRate'))$('lessonRate').oninput=refresh;refresh();
 let key=crypto.randomUUID();
 $('saveLesson').onclick=async()=>{
  $('saveLesson').disabled=true;
  const status=$('lessonStatus').value;
  const date=$('lessonDate').value,minutes=Number($('lessonMinutes').value);
  if(!date){$('saveLesson').disabled=false;return err({message:'Bitte ein Datum auswählen.'});}
  if(status==='held'&&date>today()){$('saveLesson').disabled=false;return err({message:'Nur Absagen dürfen in der Zukunft liegen.'});}
  if(!Number.isInteger(minutes)||minutes<5||minutes>240){$('saveLesson').disabled=false;return err({message:'Bitte eine ganze Dauer zwischen 5 und 240 Minuten eingeben.'});}
  if(!flat&&!(Number($('lessonRate').value)>0)){$('saveLesson').disabled=false;return err({message:'Der Preis muss größer als 0 € sein. Bitte stattdessen „Nicht berechnen“ wählen.'});}
  const params={p_student_id:studentId,p_lesson_date:$('lessonDate').value,p_status:status,p_minutes:Number($('lessonMinutes').value),p_rate:flat?null:Number($('lessonRate').value),p_cancelled_by:status==='cancelled'?$('cancelBy').value:null,p_cancelled_in_time:status==='cancelled'&&$('cancelBy').value==='student'?$('cancelInTime').value==='true':null,p_charge_override:flat?null:$('lessonOverride').value||null,p_idempotency_key:key};
  const rpc=original?'replace_lesson':'log_lesson';if(original){delete params.p_student_id;params.p_old_lesson_id=original.id;}
  let {data,error}=await supabase.rpc(rpc,params);
  if(!error&&data?.state==='inactive'){
   if(confirm('Schülerstatus an diesem Datum: '+data.student_status+'. Trotzdem speichern?')){params.p_confirm_inactive=true;({data,error}=await supabase.rpc(rpc,params));}
   else{$('saveLesson').disabled=false;return;}
  }
  if(!error&&data?.state==='duplicate'){
   if(confirm('An diesem Datum existiert bereits eine Stunde. Zweite Stunde speichern?')){params.p_confirm_duplicate=true;({data,error}=await supabase.rpc(rpc,params));}
   else{$('saveLesson').disabled=false;return;}
  }
  if(error){$('saveLesson').disabled=false;return err(error);}
  if(data?.state!=='saved'){$('saveLesson').disabled=false;return err({message:'Speichern wurde nicht bestätigt.'});}
  frame('<div class="card"><h2>'+(original?'Stunde geändert':'Stunde gespeichert')+'</h2><p>'+escapeHTML(params.p_lesson_date)+' · '+params.p_minutes+' Min.</p>'+button('Rückgängig','undoLesson','secondary')+button('Fertig','doneLesson')+'<p id="error" class="error"></p></div>');
  $('doneLesson').onclick=()=>studentPage(studentId);
  if(!original){let undoAllowed=true;setTimeout(()=>{undoAllowed=false;const b=$('undoLesson');if(b)b.remove();},10000);
  $('undoLesson').onclick=async()=>{if(!undoAllowed)return;undoAllowed=false;$('undoLesson').disabled=true;const {error}=await supabase.rpc('void_lesson',{p_lesson_id:data.id,p_reason:'undo',p_idempotency_key:crypto.randomUUID()});if(error)return err(error);studentPage(studentId);};}
 };
}

supabase.auth.onAuthStateChange((event)=>{if(event==='PASSWORD_RECOVERY'){recoveryMode=true;setTimeout(choosePassword,0);}else if(event==='SIGNED_IN'&&!user)setTimeout(load,0)});load();
