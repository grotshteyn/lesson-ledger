drop trigger enforce_monthly_student_version_date on public.student_versions;
CREATE OR REPLACE FUNCTION public.change_student(p_student_id uuid, p_effective_from date, p_changes jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 old public.student_versions%rowtype;
 v_ledger uuid;
 v_id uuid;
 v_mode text;
 v_price numeric;
 v_name text;
 v_payer text;
 v_subject text;
 v_email text;
 v_minutes integer;
 v_frequency numeric;
 v_address jsonb;
 v_location text;
begin
 select s.ledger_id into v_ledger from public.students s
 join public.ledgers l on l.id=s.ledger_id
 where s.id=p_student_id and l.owner_id=(select auth.uid()) for update of s;
 if v_ledger is null then raise exception 'Student not found'; end if;
 p_effective_from:=coalesce(p_effective_from,(now() at time zone 'Europe/Berlin')::date);
 select * into old from public.student_details_at(p_student_id,p_effective_from);
 if old.id is null then
  -- Backdated student versions inherit missing fields from earliest recorded version.
  select * into old from public.student_versions
   where student_id=p_student_id
   order by effective_from asc, created_at asc, id asc limit 1;
 end if;
 if p_changes ? 'student_name' and nullif(btrim(p_changes->>'student_name'),'') is null then raise exception 'Student name cannot be blank'; end if;
 if (p_changes ? 'subject' and nullif(btrim(p_changes->>'subject'),'') is null)
 or (p_changes ? 'payer_name' and nullif(btrim(p_changes->>'payer_name'),'') is null)
 then raise exception 'Subject and payer name cannot be blank'; end if;
 v_mode:=coalesce(p_changes->>'billing_mode',old.billing_mode);
 v_price:=case when p_changes ? 'price' then (p_changes->>'price')::numeric
               when v_mode=old.billing_mode then coalesce(old.rate,old.monthly_fee)
               else null end;
 v_name:=coalesce(nullif(btrim(p_changes->>'student_name'),''),old.student_name);
 v_subject:=coalesce(nullif(btrim(p_changes->>'subject'),''),old.subject);
 v_payer:=coalesce(nullif(btrim(p_changes->>'payer_name'),''),old.payer_name);
 v_email:=case when p_changes ? 'payer_email' then nullif(btrim(p_changes->>'payer_email'),'') else old.payer_email end;
 v_minutes:=coalesce((p_changes->>'minutes')::integer,old.minutes);
 v_frequency:=coalesce((p_changes->>'lessons_per_week')::numeric,old.lessons_per_week);
 v_address:=case when p_changes ? 'payer_address' then p_changes->'payer_address' else old.payer_address end;
 v_location:=case when p_changes ? 'location' then nullif(p_changes->>'location','') else old.location end;
 if v_mode not in ('per_lesson','monthly_flat') or v_price is null or v_price<=0
 or v_minutes<=0 or v_frequency<=0 or btrim(v_subject)='' or btrim(v_payer)=''
 then raise exception 'Invalid student details'; end if;
 if v_email is not null and v_email !~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
 then raise exception 'Invalid payer email'; end if;

 insert into public.student_versions(student_id,ledger_id,effective_from,student_name,nickname,subject,
 minutes,lessons_per_week,billing_mode,rate,monthly_fee,payer_name,payer_address,payer_email,location,cancellation_rule,no_show_billable)
 values(p_student_id,v_ledger,p_effective_from,v_name,
 case when p_changes ? 'nickname' then nullif(btrim(p_changes->>'nickname'),'') else old.nickname end,
 v_subject,v_minutes,v_frequency,v_mode,
 case when v_mode='per_lesson' then v_price end,
 case when v_mode='monthly_flat' then v_price end,
 v_payer,v_address,v_email,v_location,old.cancellation_rule,
 case when p_changes ? 'no_show_billable' then (p_changes->>'no_show_billable')::boolean else old.no_show_billable end) returning id into v_id;
 update public.student_versions set student_name=case when p_changes ? 'student_name' then v_name else student_name end,
nickname=case when p_changes ? 'nickname' then nullif(btrim(p_changes->>'nickname'),'') else nickname end,
subject=case when p_changes ? 'subject' then v_subject else subject end,
payer_name=case when p_changes ? 'payer_name' then v_payer else payer_name end,
payer_email=case when p_changes ? 'payer_email' then v_email else payer_email end,
minutes=case when p_changes ? 'minutes' then v_minutes else minutes end,
lessons_per_week=case when p_changes ? 'lessons_per_week' then v_frequency else lessons_per_week end,
payer_address=case when p_changes ? 'payer_address' then v_address else payer_address end,
location=case when p_changes ? 'location' then v_location else location end,
no_show_billable=case when p_changes ? 'no_show_billable' then (p_changes->>'no_show_billable')::boolean else no_show_billable end,
billing_mode=case when p_changes ? 'billing_mode' or p_changes ? 'price' then v_mode else billing_mode end,
rate=case when p_changes ? 'billing_mode' or p_changes ? 'price' then case when v_mode='per_lesson' then v_price end else rate end,
monthly_fee=case when p_changes ? 'billing_mode' or p_changes ? 'price' then case when v_mode='monthly_flat' then v_price end else monthly_fee end where student_id=p_student_id and effective_from>p_effective_from;
 return v_id;
end $function$
;
CREATE OR REPLACE FUNCTION public.set_student_status(p_student_id uuid, p_event text, p_effective_from date, p_pause_until date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_ledger uuid;
 v_current text;
 v_billing text;
 v_id uuid;
 v_start date;
 v_has_lessons boolean;
begin
 select s.ledger_id into v_ledger from public.students s join public.ledgers l on l.id=s.ledger_id
 where s.id=p_student_id and l.owner_id=(select auth.uid()) for update of s;
 if v_ledger is null then raise exception 'Student not found'; end if;
 p_effective_from:=coalesce(p_effective_from,(now() at time zone 'Europe/Berlin')::date);
 select min(v.effective_from) into v_start from public.student_versions v where v.student_id=p_student_id;
 if p_effective_from<v_start then raise exception 'Date precedes student start'; end if;
 v_current:=public.student_status_at(p_student_id,p_effective_from);
 select v.billing_mode into v_billing from public.student_details_at(p_student_id,p_effective_from) v;
 if p_event not in ('pause','restart','end','remove') or p_event is null then raise exception 'Invalid event'; end if;
 if p_event='pause' and v_current<>'active' then raise exception 'Only active students can be paused'; end if;
 if p_event='restart' and v_current not in ('paused','ended') then raise exception 'Only paused or ended students can restart'; end if;
 if p_event='end' and v_current not in ('active','paused') then raise exception 'Student already ended'; end if;
 if p_event='remove' then
  if p_effective_from<>v_start then raise exception 'Remove must start on first student date'; end if;
  if exists(select 1 from public.student_status_events e where e.student_id=p_student_id)
  then raise exception 'Student already has status history'; end if;
  if to_regclass('public.lessons') is not null then
   execute 'select exists(select 1 from public.lessons where student_id=$1)' into v_has_lessons using p_student_id;
   if v_has_lessons then raise exception 'Student has lessons; end instead of remove'; end if;
  end if;
 end if;

 if p_event='pause' and p_pause_until is not null and p_pause_until<=p_effective_from
 then raise exception 'Pause end must be after start'; end if;
 if p_event<>'pause' and p_pause_until is not null then raise exception 'Pause end only allowed for pause'; end if;

 delete from public.student_status_events where student_id=p_student_id and effective_from>=p_effective_from;
 insert into public.student_status_events(student_id,ledger_id,effective_from,event_type,pause_until)
 values(p_student_id,v_ledger,p_effective_from,p_event,p_pause_until) returning id into v_id;
 return v_id;
end $function$
;
CREATE OR REPLACE FUNCTION public.change_student_with_repricing(p_student_id uuid, p_effective_from date, p_changes jsonb, p_reprice boolean, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_ledger uuid; v_batch public.lesson_reprice_batches%rowtype;
 v_version_id uuid; v_old public.lessons%rowtype;
 v_settings public.student_versions%rowtype; v_new_id uuid;
 v_rate numeric; v_mode text; v_count integer:=0;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if p_idempotency_key is null then raise exception 'Idempotency key required'; end if;
 select s.ledger_id into v_ledger from public.students s
 join public.ledgers l on l.id=s.ledger_id and l.owner_id=auth.uid()
 where s.id=p_student_id for update of s;
 if v_ledger is null then raise exception 'Student not found'; end if;
 select * into v_batch from public.lesson_reprice_batches
 where ledger_id=v_ledger and idempotency_key=p_idempotency_key;
 if v_batch.id is not null then
  if v_batch.student_id<>p_student_id then raise exception 'Idempotency key reused'; end if;
  return jsonb_build_object('state','saved','version_id',v_batch.version_id,'replaced_count',v_batch.replaced_count,'replayed',true);
 end if;
 if p_reprice then raise exception 'Retroactive repricing is not supported'; end if;
 -- E2 version write and E3 replacements share the same PostgreSQL transaction.
 v_version_id:=public.change_student(p_student_id,p_effective_from,p_changes);

 insert into public.lesson_reprice_batches(ledger_id,student_id,idempotency_key,version_id,replaced_count)
 values(v_ledger,p_student_id,p_idempotency_key,v_version_id,v_count);
 return jsonb_build_object('state','saved','version_id',v_version_id,'replaced_count',v_count,'replayed',false);
end $function$
;
