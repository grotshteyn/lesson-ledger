CREATE OR REPLACE FUNCTION public.log_lesson(p_student_id uuid, p_lesson_date date, p_status text DEFAULT 'held'::text, p_minutes integer DEFAULT NULL::integer, p_rate numeric DEFAULT NULL::numeric, p_cancelled_by text DEFAULT NULL::text, p_cancelled_in_time boolean DEFAULT NULL::boolean, p_charge_override text DEFAULT NULL::text, p_confirm_duplicate boolean DEFAULT false, p_idempotency_key uuid DEFAULT NULL::uuid, p_channel text DEFAULT 'web'::text, p_confirm_inactive boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_ledger uuid; v_version public.student_versions%rowtype; v_id uuid;
 v_existing uuid; v_status text; v_rate numeric; v_minutes integer;
 v_bill text; v_no_show boolean;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if p_idempotency_key is null then raise exception 'Idempotency key required'; end if;
 if p_lesson_date is null or p_lesson_date > current_date + 365 then raise exception 'Invalid lesson date'; end if;
 if p_status='held' and p_lesson_date>current_date then raise exception 'Held lessons cannot be future-dated'; end if;
 if p_status is null or p_status not in ('held','cancelled','no_show') then raise exception 'Invalid status'; end if;
 if p_channel is null or p_channel not in ('web','mcp') then raise exception 'Invalid channel'; end if;
 select s.ledger_id into v_ledger from public.students s
 join public.ledgers l on l.id=s.ledger_id and l.owner_id=auth.uid()
 where s.id=p_student_id;
 if v_ledger is null then raise exception 'Student not found'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_student_id::text||p_lesson_date::text,0));
 select id into v_id from public.lessons where ledger_id=v_ledger and idempotency_key=p_idempotency_key;
 if v_id is not null then return jsonb_build_object('state','saved','id',v_id,'replayed',true); end if;
 select * into v_version from public.student_details_at(p_student_id,p_lesson_date);
 if v_version.id is null then
  select * into v_version from public.student_versions where student_id=p_student_id
  order by effective_from asc, created_at asc, id asc limit 1;
  if v_version.id is null then raise exception 'No student settings available'; end if;
  v_status:='not_started';
 else
  select public.student_status_at(p_student_id,p_lesson_date) into v_status;
 end if;
 if v_status is distinct from 'active' and not p_confirm_inactive then
  return jsonb_build_object('state','inactive','student_status',coalesce(v_status,'unknown'));
 end if;
 select x.id into v_existing from public.lessons x where x.student_id=p_student_id
 and x.lesson_date=p_lesson_date and not exists
 (select 1 from public.lesson_voids z where z.lesson_id=x.id)
 order by x.created_at desc limit 1;
 if v_existing is not null and not p_confirm_duplicate then
  return jsonb_build_object('state','duplicate','existing_id',v_existing);
 end if;
 v_bill:=v_version.billing_mode;
 v_minutes:=coalesce(p_minutes,v_version.minutes);
 if v_minutes not between 5 and 240 then raise exception 'Length must be 5 to 240 minutes'; end if;
 v_rate:=case when v_bill='monthly_flat' then coalesce(p_rate,0) else coalesce(p_rate,v_version.rate) end;
 if v_rate is null or v_rate<0 then raise exception 'Nonnegative price required'; end if;
 if v_bill='monthly_flat' and (p_charge_override is not null or (v_status='active' and v_rate<>0)) then raise exception 'Active monthly flat has no per-lesson charge'; end if;
 if p_charge_override is not null and p_charge_override not in ('charged','not_charged') then raise exception 'Invalid override'; end if;
 if p_status='cancelled' then
  if p_cancelled_by not in ('student','teacher') then raise exception 'Who cancelled is required'; end if;
  if p_cancelled_by='student' and p_cancelled_in_time is null then raise exception 'Cancellation timing required'; end if;
 elsif p_cancelled_by is not null or p_cancelled_in_time is not null then
  raise exception 'Cancellation answers only allowed for cancellation';
 end if;
 v_no_show:=p_status='no_show';
 v_status:=case when p_status='held' then 'held'
 when (v_no_show and v_version.no_show_billable) or (p_cancelled_by='student' and not p_cancelled_in_time) then 'cancelled_billable'
 else 'cancelled_free' end;
 insert into public.lessons (ledger_id,student_id,lesson_date,minutes,rate,billing_mode,status,no_show,charge_override,cancelled_by,cancelled_in_time,channel,idempotency_key)
 values(v_ledger,p_student_id,p_lesson_date,v_minutes,v_rate,v_bill,v_status,v_no_show,p_charge_override,p_cancelled_by,p_cancelled_in_time,p_channel,p_idempotency_key)
 returning id into v_id;
 return jsonb_build_object('state','saved','id',v_id,'replayed',false);
end $function$
