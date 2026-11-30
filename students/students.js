import {confirmAction} from '../frontend/confirmation.js?v=162-dialog';
import {floatingAction} from '../frontend/floating-action.js?v=162';
import {germanBackendError,isStudentNameDuplicate,studentNameDuplicateMessage} from '../frontend/backend-errors.js?v=student-name-conflict';
import {actionBar} from '../frontend/action-bar.js';
// E2 Students screens. Mount only after the shell has selected the Schüler route.
// All writes use existing tenant-scoped Supabase RPCs; no direct DB mutations.
export const STUDENT_STORIES = ['ST-1','ST-3','ST-4','ST-6','ST-6.5'];
const escape = value => String(value ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export const normalize = value => String(value ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLocaleLowerCase('de').trim();
export const money = value => Number(value || 0).toLocaleString('de-DE',{style:'currency',currency:'EUR'});
export const studentOverviewPrice = s => s.billing_mode === 'monthly_flat' ? 'monatlich' : `${Number(s.rate ?? s.price ?? 0).toLocaleString('de-DE',{maximumFractionDigits:2})} €`;
export const studentPrice = s => s.billing_mode === 'monthly_flat' ? money(s.monthly_fee ?? s.price) + ' / Monat' : money(s.rate ?? s.price) + ' / Stunde';
export const matchingStudents = (students,query) => students.filter(s=>!normalize(query)||normalize(s.student_name).includes(normalize(query))||normalize(s.nickname).includes(normalize(query)));
export const basicsChanges = values => ({nickname:String(values.nickname??'').trim(),subject:String(values.subject??'').trim()});
const nameKey = value => String(value ?? '').normalize('NFC').trim().replace(/\s+/g,' ').toLocaleLowerCase('de');
export const duplicateNames = (students,name,excludeId) => students.some(s=>(excludeId==null||s.student_id!==excludeId)&&nameKey(s.student_name)===nameKey(name));
export const groupStudents = students => ['active','paused','ended'].map(status => ({status,items:students.filter(s=>s.status===status).sort((a,b)=>String(a.student_name).localeCompare(String(b.student_name),'de'))}));
export const groupLessons = lessons => Object.entries(lessons.reduce((groups,lesson)=>{const key=String(lesson.lesson_date).slice(0,7);(groups[key] ||= []).push(lesson);return groups;},{})).sort(([a],[b])=>b.localeCompare(a)).map(([month,items])=>({month,items:items.sort((a,b)=>String(b.lesson_date).localeCompare(String(a.lesson_date)))}));
const statusNames={active:'Aktiv',paused:'Pausiert',ended:'Beendet'};
const locationNames={my_place:'Bei mir',student_home:'Beim Schüler',online:'Online'};
const dateLabel = value => value ? new Date(String(value).slice(0,10)+'T12:00:00').toLocaleDateString('de-DE',{day:'2-digit',month:'short',year:'numeric'}) : '';
const input = (key,label,value='',type='text',required=false) => `<label class="e2-field"><span class="e2-field-label">${escape(label.replace(/ \*$/,""))}${required?'<small>Pflichtfeld</small>':''}</span><input name="${key}" type="${type}" value="${escape(value)}" ${required?'required':''}></label>`;
const select = (key,label,options,value) => `<label class="e2-field">${escape(label)}<select name="${key}">${options.map(([v,l])=>`<option value="${escape(v)}" ${String(value)===String(v)?'selected':''}>${escape(l)}</option>`).join('')}</select></label>`;
const segmented = (key,label,options,value) => '<div class="e2-choice-field"><span class="e2-choice-label">'+escape(label)+'</span><div class="e2-segment" role="group" aria-label="'+escape(label)+'">'+options.map(([v,l])=>'<button type="button" data-choice="'+escape(key)+'" data-value="'+escape(v)+'" aria-pressed="'+(String(value)===String(v))+'">'+escape(l)+'</button>').join('')+'</div><input type="hidden" name="'+escape(key)+'" value="'+escape(value)+'"></div>';
const lessonLength = (value=45) => {
 const standard=[30,45,60,90].includes(Number(value));
 return segmented('length_choice','Dauer der Stunde',[['30','30'],['45','45'],['60','60'],['90','90'],['other','Andere']],standard?String(value):'other')+
 '<div class="e2-other-length" '+(standard?'hidden':'')+'>'+input('minutes','Andere Dauer (Minuten)',value,'number',true)+'</div>'+
 '<input type="hidden" name="minutes" value="'+escape(value)+'" '+(standard?'':'disabled')+'>';
};
const billingChoice = value => segmented('billing_mode','Abrechnung',[['per_lesson','Pro Stunde'],['monthly_flat','Monatspauschale']],value);
const locationChoice = value => segmented('location','Unterrichtsort',[['my_place','Bei mir'],['online','Online'],['student_home','Beim Schüler']],locationNames[value]?value:'my_place');
const sectionTitles={basics:'Grundlagen',pricing:'Stunden und Preis',payer:'Rechnungsangaben'};
const basicsFields=(v={})=>input('student_name','Name',v.student_name??'','text',true)+input('subject','Fach',v.subject??'','text',true);
const pricingFields=(v={},contractStart='')=>lessonLength(v.minutes??45)+billingChoice(v.billing_mode??'per_lesson')+contractStart+input('price',v.billing_mode==='monthly_flat'?'Monatspauschale (€)':'Preis pro Stunde (€)',v.billing_mode==='monthly_flat'?v.monthly_fee??'':v.rate??'','number',true)+locationChoice(v.location??'');
const payerFields=(v={})=>input('payer_name','Name des Rechnungsempfängers',v.payer_name??'','text',true)+input('payer_email','E-Mail',v.payer_email??'','email')+input('payer_street','Straße und Hausnummer',v.payer_address?.street??'')+input('payer_postcode','Postleitzahl',v.payer_address?.postcode??'')+input('payer_city','Ort',v.payer_address?.city??'');
const effectiveChoice = date => {
 const standard=date===todayLocal()||date===nextMonthStart(todayLocal());
 return segmented('effective_choice','Gültig ab',[['today','Heute'],['next','1. des nächsten Monats'],['other','Anderes Datum']],date===todayLocal()?'today':date===nextMonthStart(todayLocal())?'next':'other')+
 '<div class="e2-effective-display">'+escape(dateLabel(date))+'</div>'+
 '<div class="e2-effective-date" '+(standard?'hidden':'')+'>'+input('effective_from','Datum',date,'date',true)+'</div>'+
 '<input type="hidden" name="effective_from" value="'+escape(date)+'" '+(standard?'':'disabled')+'>';
};
const card = (heading,body,edit='') => `<section class="e2-card"><div class="e2-card-heading"><h2>${heading}</h2>${edit}</div>${body}</section>`;
const detail = (label,value) => `<div class="e2-detail"><dt>${escape(label)}</dt><dd>${escape(value||'Nicht angegeben')}</dd></div>`;
const fieldValue=(form,key)=>String(new FormData(form).get(key)||'').trim();
const number=(form,key)=>Number(fieldValue(form,key));
const emailValid=v=>!v||/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v);
const todayLocal=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Europe/Berlin',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const monthStart=date=>date.slice(0,7)+'-01';
const nextMonthStart=date=>{const [y,m]=date.split('-').map(Number);return new Date(Date.UTC(y,m,1)).toISOString().slice(0,10)};
const nextMonthStart=date=>{const d=new Date(date+'T12:00:00');d.setMonth(d.getMonth()+1,1);return [d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),'01'].join('-')};
export function mountStudents({root,supabase,onBack=()=>{},onLessonCreate=()=>{},onLessonOpen=()=>{},onInvoiceOpen=()=>{},onSubpageChange=()=>{},today=todayLocal}){
 if(!root||!supabase)throw new Error('Schüleransicht benötigt ein Element und Supabase');
 let alive=true,sequence=0,search='',selected=null,view='lessons';
 let sheet=null;
 const bindChoices=(scope)=>{
   scope.querySelectorAll('[data-choice]').forEach(button=>button.addEventListener('click',()=>{
     const group=button.closest('.e2-choice-field'),key=button.dataset.choice,value=button.dataset.value;
     group.querySelector('input[name="'+key+'"]').value=value;
     group.querySelectorAll('[data-choice]').forEach(b=>b.setAttribute('aria-pressed',String(b===button)));
     if(key==='length_choice'){
       const other=scope.querySelector('.e2-other-length'),hidden=scope.querySelector('input[type="hidden"][name="minutes"]');
       if(other)other.hidden=value!=='other';
       if(hidden){hidden.disabled=value==='other';if(value!=='other')hidden.value=value;}
       if(value==='other'&&!other.querySelector('input[name="minutes"]')){other.innerHTML='<label class="e2-field">Andere Dauer (Minuten)<input name="minutes" type="number" min="5" max="240" required></label>';}
       const otherInput=other?.querySelector('input[name="minutes"]');
       if(otherInput)otherInput.disabled=value!=='other';
     }
     if(key==='billing_mode'){
       const price=scope.querySelector('[name="price"]');
       const label=price?.closest('label');if(label)label.querySelector('.e2-field-label').firstChild.textContent=value==='monthly_flat'?'Monatspauschale (€)':'Preis pro Stunde (€)';
       const start=scope.querySelector('.e2-contract-start');if(start){start.hidden=value!=='monthly_flat';start.querySelector('input').disabled=start.hidden;}
     }
     if(key==='effective_choice'){
       const date=scope.querySelector('.e2-effective-date'),hidden=scope.querySelector('input[type="hidden"][name="effective_from"]');
       if(date)date.hidden=value!=='other';
       const dateInput=date?.querySelector('input[name="effective_from"]');
       if(dateInput)dateInput.disabled=value!=='other';
       if(hidden){hidden.disabled=value==='other';if(value!=='other')hidden.value=value==='next'?nextMonthStart(today()):today();}
       const display=scope.querySelector('.e2-effective-display');if(display)display.textContent=dateLabel(value==='other'?(dateInput?.value||today()):value==='next'?nextMonthStart(today()):today());
     }
   }));
   scope.querySelectorAll('.e2-other-length[hidden] input,.e2-effective-date[hidden] input').forEach(input=>input.disabled=true);
   scope.querySelector('.e2-effective-date input')?.addEventListener('change',e=>{const display=scope.querySelector('.e2-effective-display');if(display)display.textContent=dateLabel(e.target.value);});
 };
 const render=html=>{if(!alive)return;root.innerHTML=`<div class="e2-screen">${html}</div>`;bindChoices(root);};
 const openEdit=(title,fields,hint)=>{
  const overlay=document.createElement('div');overlay.className='ll-settings-overlay';
  overlay.innerHTML='<div class="ll-settings-sheet e2-student-sheet" role="dialog" aria-modal="true" aria-label="'+escape(title)+'"><form class="ll-setting-section"><h2>'+escape(title)+'</h2><div class="ll-student-sheet-body">'+fields+'<p class="ll-settings-hint">'+escape(hint)+'</p><p role="alert" class="ll-setting-error"></p></div>'+actionBar('<button type="button" data-cancel>Abbrechen</button><button type="submit">Speichern</button>',{context:'student-sheet'})+'</form></div>';
  const prior=document.activeElement,overflow=document.body.style.overflow;
  document.body.append(overlay);document.body.style.overflow='hidden';
  const close=()=>{overlay.remove();document.body.style.overflow=overflow;sheet=null;prior?.focus();};
  sheet={overlay,close};overlay.querySelector('[data-cancel]').onclick=close;bindChoices(overlay);overlay.querySelector('.ll-student-sheet-body').scrollTop=0;return overlay.querySelector('form');
 };
 const bind=(selector,callback)=>root.querySelector(selector)?.addEventListener('click',callback);
 const showError=error=>{const el=(sheet?.overlay||root).querySelector('[role="alert"]');if(el)el.textContent=germanBackendError(error)};
 const rpc=async(name,args)=>{const {data,error}=await supabase.rpc(name,args);if(error)throw error;return data};
 const nameTaken=async(name,excludeId,at=today())=>{
  const rows=(await Promise.all(['active','paused','ended'].map(p_status=>rpc('find_students',{p_query:'',p_status,p_at:at})))).flat();
  return duplicateNames(rows,name,excludeId);
 };
 const nameError=form=>{const field=form.elements.student_name;field.setCustomValidity(studentNameDuplicateMessage);field.addEventListener('input',()=>field.setCustomValidity(''),{once:true});field.reportValidity();};
 const backButton='<button type="button" class="e2-back" data-back aria-label="Zurück">‹</button>';
 const footer=(save='Speichern')=>actionBar(`<button type="button" class="e2-secondary" data-cancel>Abbrechen</button><button class="e2-primary" type="submit">${save}</button>`,{context:'student-edit'});
 const loading=()=>render('<p role="status">Wird geladen …</p>');
 async function list(){
   onSubpageChange(false);
  selected=null;const token=++sequence;
  render(`<label class="e2-search" hidden>Schüler suchen<input id="e2-search" type="search" placeholder="Suche nach Schülernamen" value="${escape(search)}"></label><div id="e2-results" aria-live="polite"><p>Wird geladen …</p></div><p role="alert" class="e2-error"></p>${floatingAction('Schüler hinzufügen','data-add',false,'Schüler')}`);
  const searchInput=root.querySelector('#e2-search');
  let allStudents=[];
  searchInput.addEventListener('input',()=>{search=searchInput.value;renderResults()});
  bind('[data-add]',()=>create());
  async function refreshList(){
   const request=++sequence;
   const result=root.querySelector('#e2-results');if(!result)return;
   result.textContent='Wird geladen …';
   try{
    const rows=await Promise.all(['active','paused','ended'].map(status=>rpc('find_students',{p_query:'',p_status:status,p_at:today()}).then(items=>(items||[]).map(s=>({...s,status})))));
    if(!alive||request!==sequence)return;
    allStudents=rows.flat();
    const showSearch=allStudents.length>=5;
    searchInput.closest('label').hidden=!showSearch;
    if(!showSearch){search='';searchInput.value='';}
    renderResults();
   }catch(e){if(alive&&request===sequence){result.textContent='Schüler konnten nicht geladen werden.';showError(e)}}
  }
  function renderResults(){
    const result=root.querySelector('#e2-results');if(!result)return;
    const grouped=groupStudents(matchingStudents(allStudents,search));
    result.innerHTML=grouped.map(g=>`<section class="e2-group"><h2>${statusNames[g.status]} <span>(${g.items.length})</span></h2><div class="e2-student-list">${g.items.length?g.items.map(s=>`<button class="e2-student-row" data-student="${escape(s.student_id)}"><span class="e2-row-main"><strong>${escape(s.student_name)}</strong><small>${escape([s.subject,s.minutes ? `${s.minutes} Min.` : ''].filter(Boolean).join(' · '))}</small></span><span class="e2-row-price">${escape(studentOverviewPrice(s))}</span></button>`).join(''):'<p class="e2-muted">Keine Schüler</p>'}</div></section>`).join('');
    result.querySelectorAll('[data-student]').forEach(b=>b.addEventListener('click',()=>detailPage(b.dataset.student)));
  }
  await refreshList();
 }
 function create(prefill=''){
   onSubpageChange(true);
  ++sequence;
  render(`<header class="e2-heading"><h1>Schüler hinzufügen</h1></header><form id="e2-form">${card(sectionTitles.basics,basicsFields({student_name:prefill}))}${card(sectionTitles.pricing,pricingFields({},'<div class="e2-contract-start" hidden>'+input('start_date','Startmonat',today().slice(0,7),'month',true)+'</div>'))}${card(sectionTitles.payer,payerFields({payer_name:prefill}))}<p role="alert" class="e2-error"></p>${footer('Speichern')}</form>`);
  bind('[data-back]',list);bind('[data-cancel]',list);
  const form=root.querySelector('#e2-form');
  form.querySelector('.e2-contract-start input').disabled=true;
  let payerEdited=false;
  form.elements.payer_name.addEventListener('input',()=>{payerEdited=true});
  form.elements.student_name.addEventListener('input',()=>{if(!payerEdited)form.elements.payer_name.value=form.elements.student_name.value});
  root.querySelector('#e2-form').addEventListener('submit',async e=>{
   e.preventDefault();const form=e.currentTarget,price=number(form,'price'),minutes=number(form,'minutes');
   if(!fieldValue(form,'student_name')||!fieldValue(form,'subject')||!fieldValue(form,'payer_name')||(fieldValue(form,'billing_mode')==='monthly_flat'&&!fieldValue(form,'start_date')))return showError('Bitte alle Pflichtfelder ausfüllen.');
   if(!Number.isInteger(minutes)||minutes<=0||!Number.isFinite(price)||price<=0)return showError('Dauer und Preis müssen größer als null sein.');
   if(!emailValid(fieldValue(form,'payer_email')))return showError('Bitte eine gültige E-Mail-Adresse eingeben.');
   const name=fieldValue(form,'student_name');
   const payload={student_name:name,subject:fieldValue(form,'subject'),start_date:fieldValue(form,'billing_mode')==='monthly_flat'?fieldValue(form,'start_date')+'-01':monthStart(today()),minutes,billing_mode:fieldValue(form,'billing_mode'),price:String(price),location:fieldValue(form,'location'),payer_name:fieldValue(form,'payer_name'),payer_email:fieldValue(form,'payer_email'),payer_address:{street:fieldValue(form,'payer_street'),postcode:fieldValue(form,'payer_postcode'),city:fieldValue(form,'payer_city'),country:'Deutschland'}};
   const submit=form.querySelector('[type="submit"]');submit.disabled=true;
   try{
    if(await nameTaken(name))return nameError(form);
    await rpc('create_student',{p_details:payload});await list();
   }catch(error){if(form.elements.student_name&&isStudentNameDuplicate(error))nameError(form);else showError(error)}finally{if(submit.isConnected)submit.disabled=false}
  });
 }
 let openCardStudent=null,openCardExpanded=null;
 async function detailPage(id,tab='lessons'){
 if(openCardStudent!==id){openCardStudent=id;openCardExpanded=null;}
   onSubpageChange(true);
  selected=id;view=tab;const token=++sequence;loading();
  try{
   const [current,status,versions,events,openInvoices]=await Promise.all([
    rpc('student_details_at',{p_student_id:id,p_at:today()}),
    rpc('student_status_at',{p_student_id:id,p_at:today()}),
    supabase.from('student_versions').select('*').eq('student_id',id).order('effective_from',{ascending:false}).order('created_at',{ascending:false}),
    supabase.from('student_status_events').select('*').eq('student_id',id).order('effective_from',{ascending:false}),
    rpc('list_student_open_invoices',{p_student_id:id}).catch(error=>({error}))
   ]);
   if(versions.error||events.error)throw versions.error||events.error;
   if(!alive||token!==sequence)return;
   const v=(Array.isArray(current)?current[0]:current)||versions.data?.[0];if(!v)throw new Error('Schüler nicht gefunden.');
   const isDetails=tab==='details',payer=v.payer_address||{};
   if(openCardExpanded===null)openCardExpanded=Number(openInvoices?.count)<=2;
   const openCard=openInvoices?.error?'<p role="alert">Offene Rechnungen konnten nicht geladen werden.</p>':openInvoices?.count?`<details class="e5-open-invoices" ${openCardExpanded?'open':''}><summary><span>Offene Rechnungen (${escape(openInvoices.count)})</span><strong>${escape(money(openInvoices.total_amount))}</strong></summary><div class="e4-rows">${openInvoices.invoices.map(r=>`<div class="e4-line issued"><button type="button" data-open-invoice="${escape(r.invoice_id)}"><span class="e4-line-top"><span class="e4-student-name">${escape(r.invoice_number)}</span><strong>${escape(money(r.gross_amount))}</strong></span><span class="e4-line-bottom"><span class="e4-line-meta">${escape(new Date(r.billing_month+'T12:00:00').toLocaleDateString('de-DE',{month:'long',year:'numeric'}))}</span><small>Ausgestellt</small></span></button></div>`).join('')}</div></details>`:'';
   const editButton=section=>`<button class="e2-edit" data-edit="${section}">Bearbeiten</button>`;
   render(`<header class="e2-heading"><div><h1>${escape(v.student_name)}</h1><p class="e2-muted">${escape(v.subject)} · ${escape(studentPrice(v))} · ${escape(statusNames[status]||'Noch nicht begonnen')}</p></div></header>${openCard}<div class="e2-tabs e2-single-select" role="group" aria-label="Schüleransicht"><button type="button" data-tab="lessons" aria-pressed="${!isDetails}">Stunden</button><button type="button" data-tab="details" aria-pressed="${isDetails}">Details</button></div>${isDetails?
    card(sectionTitles.basics,`<dl>${detail('Name',v.student_name)}${detail('Fach',v.subject)}</dl>`,editButton('basics'))+
    card(sectionTitles.pricing,`<dl>${detail('Dauer der Stunde',v.minutes+' Minuten')}${detail('Abrechnung',v.billing_mode==='monthly_flat'?'Monatspauschale':'Pro Stunde')}${v.billing_mode==='monthly_flat'?detail('Startmonat',new Date(v.start_date+'T12:00:00').toLocaleDateString('de-DE',{month:'long',year:'numeric'})):''}${detail(v.billing_mode==='monthly_flat'?'Monatspauschale':'Preis pro Stunde',studentPrice(v))}${detail('Unterrichtsort',locationNames[v.location])}</dl>`,editButton('pricing'))+
    card(sectionTitles.payer,`<dl>${detail('Name des Rechnungsempfängers',v.payer_name)}${detail('E-Mail',v.payer_email)}${detail('Straße und Hausnummer',payer.street)}${detail('Postleitzahl',payer.postcode)}${detail('Ort',payer.city)}</dl>`,editButton('payer'))+
    card('Status',`<p>${escape(statusNames[status]||'Noch nicht begonnen')}</p>`,'<button type="button" class="e2-edit" data-status>Bearbeiten</button>')+
    card('Verlauf',`<ol class="e2-history">${(versions.data||[]).map(x=>`<li>Angaben gültig ab ${escape(dateLabel(x.effective_from))} · ${escape(studentPrice(x))}</li>`).join('')}${(events.data||[]).map(x=>`<li>${escape(x.event_type)} ab ${escape(dateLabel(x.effective_from))}</li>`).join('')}</ol>`):
    `<div id="e2-lessons" aria-live="polite">Stunden werden geladen …</div>`}
    <p role="alert" class="e2-error"></p>${actionBar('<button type="button" class="e2-secondary" data-done>Zurück</button>'+(!isDetails?'<button type="button" class="e2-primary" data-new-lesson>Neue Stunde</button>':''),{count:isDetails?1:2,context:'student-detail'})}`);
   bind('[data-done]',()=>{openCardStudent=null;list();});
   root.querySelector('.e5-open-invoices')?.addEventListener('toggle',e=>{openCardExpanded=e.currentTarget.open;});
   root.querySelectorAll('[data-open-invoice]').forEach(b=>b.addEventListener('click',()=>onInvoiceOpen(b.dataset.openInvoice,id,tab)));
   root.querySelectorAll('[data-tab]').forEach(b=>b.addEventListener('click',()=>detailPage(id,b.dataset.tab)));
   root.querySelectorAll('[data-edit]').forEach(b=>b.addEventListener('click',()=>editSection(id,v,b.dataset.edit)));
   bind('[data-status]',()=>editStatus(id,v,status));
   bind('[data-new-lesson]',()=>onLessonCreate(id));
   if(!isDetails)await loadLessons(id,token);
  }catch(error){if(token===sequence){render(`<p role="alert" class="e2-error">${escape(germanBackendError(error))}</p><button class="e2-secondary" data-back>Zurück</button>`);bind('[data-back]',list)}}
 }
 async function loadLessons(id,token){
  const box=root.querySelector('#e2-lessons');if(!box)return;
  const response=await supabase.from('active_lessons').select('*').eq('student_id',id).order('lesson_date',{ascending:false}).limit(250);
  if(!alive||token!==sequence)return;
  if(response.error){box.textContent=germanBackendError(response.error);return}
  const groups=groupLessons(response.data||[]);
  box.innerHTML=groups.length?groups.map(g=>card(new Date(g.month+'-01T12:00:00').toLocaleDateString('de-DE',{month:'long',year:'numeric'}),g.items.map(l=>`<button class="e2-student-row" data-lesson="${escape(l.id)}"><span class="e2-row-main"><strong>${escape(dateLabel(l.lesson_date))}</strong><small>${escape(l.status==='held'?'Gehalten':l.status==='cancelled_billable'?'Spät abgesagt':'Abgesagt')} · ${escape(l.minutes)} Min.${l.invoice_id?' · Abgerechnet':''}</small></span><span class="e2-row-price">${escape(l.billing_mode==='monthly_flat'&&Number(l.rate)===0?'monatlich':money(l.charge_override==='not_charged'?0:l.rate))}</span></button>`).join(''))).join(''):'<p class="e2-muted">Noch keine Stunden erfasst.</p>';
  box.querySelectorAll('[data-lesson]').forEach(b=>b.addEventListener('click',()=>onLessonOpen(b.dataset.lesson,id)));
 }
 function editSection(id,v,section){
  const address=v.payer_address||{};
  const basics=basicsFields(v);
  const pricing=pricingFields(v,v.billing_mode==='monthly_flat'?'':'<div class="e2-contract-start" hidden>'+input('start_date','Startmonat',nextMonthStart(today()).slice(0,7),'month',true)+'</div>');
  const payer=payerFields(v);
  const labels=sectionTitles;
  const editForm=openEdit(labels[section],{basics,pricing,payer}[section],'');
  const contractInput=editForm.querySelector('.e2-contract-start input');if(contractInput){contractInput.disabled=true;contractInput.min=(today()===monthStart(today())?today():nextMonthStart(today())).slice(0,7);}
  if(section==='pricing'&&v.billing_mode==='monthly_flat'){const hint=document.createElement('p');hint.className='e2-muted';hint.textContent='Änderungen der Monatspauschale gelten ab dem nächsten Monatsersten.';editForm.querySelector('.e2-field')?.before(hint);}
  editForm.addEventListener('submit',async e=>{
   e.preventDefault();const form=e.currentTarget,changes={};
   const newContract=section==='pricing'&&v.billing_mode!=='monthly_flat'&&fieldValue(form,'billing_mode')==='monthly_flat';
   let at=newContract?(fieldValue(form,'start_date')?fieldValue(form,'start_date')+'-01':''):today();
   if(!at)return showError('Bitte einen Startmonat angeben.');
   if(section==='basics'){changes.subject=fieldValue(form,'subject');changes.student_name=fieldValue(form,'student_name');if(!changes.subject||!changes.student_name)return showError('Name und Fach sind erforderlich.')}
   if(section==='payer'){changes.payer_name=fieldValue(form,'payer_name');changes.payer_email=fieldValue(form,'payer_email');changes.payer_address={...address,street:fieldValue(form,'payer_street'),postcode:fieldValue(form,'payer_postcode'),city:fieldValue(form,'payer_city')};if(!changes.payer_name||!emailValid(changes.payer_email))return showError('Bitte Name und E-Mail prüfen.')}
   if(section==='pricing'){
    changes.minutes=number(form,'minutes');changes.location=fieldValue(form,'location');
    if(!Number.isInteger(changes.minutes)||changes.minutes<=0)return showError('Die Dauer muss eine positive ganze Zahl sein.');
    changes.billing_mode=fieldValue(form,'billing_mode');changes.price=String(number(form,'price'));
    if(!(Number(changes.price)>0))return showError('Bitte einen Preis größer als null angeben.');
    if(newContract&&(at<today()||at!==monthStart(at)))return showError('Bitte einen zukünftigen Startmonat wählen.');
    if(v.billing_mode==='monthly_flat'&&(changes.billing_mode!==v.billing_mode||Number(changes.price)!==Number(v.monthly_fee)))at=today()===monthStart(today())?today():nextMonthStart(today());

   }
   const submit=form.querySelector('[type="submit"]');submit.disabled=true;
   try{
    if(section==='basics'&&nameKey(changes.student_name)!==nameKey(v.student_name)&&(await nameTaken(changes.student_name,id,at)||await nameTaken(changes.student_name,id)))return nameError(form);
    if(section==='pricing'){
     // The existing RPC handles price and billing-mode changes atomically.
     const {price,billing_mode,...other}=changes;
     const pricingChanges={price,...(billing_mode!==v.billing_mode?{billing_mode}:{})};
     Object.assign(pricingChanges,other);
     await rpc('change_student_with_repricing',{p_student_id:id,p_effective_from:at,p_changes:pricingChanges,p_reprice:false,p_idempotency_key:crypto.randomUUID()});
    }else await rpc('change_student',{p_student_id:id,p_effective_from:at,p_changes:changes});
    sheet?.close();await detailPage(id,'details');
   }catch(error){if(form.elements.student_name&&isStudentNameDuplicate(error))nameError(form);else showError(error)}finally{if(submit.isConnected)submit.disabled=false}
  });
 }
 function editStatus(id,v,current){
  const effective=today();
  const form=openEdit('Status ändern',select('event','Aktion',[['pause','Pausieren'],['restart','Wieder starten'],['end','Beenden']],current==='paused'||current==='ended'?'restart':'pause')+input('effective_from','Gültig ab',effective,'date',true)+input('pause_until','Pause bis (optional)','','date'),'Statusänderungen gelten einschließlich des gewählten Datums.');
  const update=()=>{form.elements.pause_until.closest('label').hidden=form.elements.event.value!=='pause'};form.elements.event.addEventListener('change',update);update();
  form.addEventListener('submit',async e=>{
   e.preventDefault();const event=fieldValue(form,'event'),at=fieldValue(form,'effective_from'),until=fieldValue(form,'pause_until');
   if(!at||until&&until<at)return showError('Bitte die Gültigkeitsdaten prüfen.');

   if(!(await confirmAction('Statusänderung speichern?',{action:'Speichern'})))return;
   const submit=form.querySelector('[type="submit"]');submit.disabled=true;
   try{await rpc('set_student_status',{p_student_id:id,p_event:event,p_effective_from:at,p_pause_until:event==='pause'&&until?until:null});sheet?.close();await detailPage(id,'details')}
   catch(error){showError(error)}finally{if(submit.isConnected)submit.disabled=false}
  });
 }
 void onBack; // Shell owns navigation away from the Students tab.
 list();
 const dispose=()=>{alive=false;sequence++;sheet?.close();root.replaceChildren()};
 // The shell restores a student after returning from the Lessons module.
 // Expose the existing detail renderer without changing the disposal contract.
 dispose.open=(id,tab='lessons')=>detailPage(id,tab);
 dispose.create=()=>create();
 return dispose;
}
