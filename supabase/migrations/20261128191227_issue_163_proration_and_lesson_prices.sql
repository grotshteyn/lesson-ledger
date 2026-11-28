alter table public.lessons drop constraint lesson_flat_charge, add constraint lesson_flat_charge check (billing_mode <> 'monthly_flat' or charge_override is null);
CREATE OR REPLACE FUNCTION public.log_lesson_v2(p_student_id uuid, p_lesson_date date, p_status text DEFAULT 'held'::text, p_minutes integer DEFAULT NULL::integer, p_rate numeric DEFAULT NULL::numeric, p_confirm_duplicate boolean DEFAULT false, p_idempotency_key uuid DEFAULT NULL::uuid, p_confirm_inactive boolean DEFAULT false, p_channel text DEFAULT 'web'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_ledger uuid; v_version public.student_versions%rowtype;
 v_id uuid; v_existing uuid; v_status text; v_rate numeric;
 v_minutes integer; v_mode text;
begin
 if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
 if p_idempotency_key is null then raise exception 'Idempotency key required'; end if;
 if p_student_id is null or p_lesson_date is null
 then raise exception 'Invalid lesson date or student'; end if;
 if p_status is null or p_status not in ('held','cancelled_billable')
 then raise exception 'Invalid status'; end if;
 if p_channel is null or p_channel not in ('web','mcp')
 then raise exception 'Invalid channel'; end if;
 select s.ledger_id into v_ledger from public.students s
 join public.ledgers l on l.id=s.ledger_id and l.owner_id=(select auth.uid())
 where s.id=p_student_id;
 if v_ledger is null then raise exception 'Student not found'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_student_id::text||p_lesson_date::text,0));
 select id into v_id from public.lessons
 where ledger_id=v_ledger and idempotency_key=p_idempotency_key;
 if v_id is not null then
  -- A retry key must not silently refer to a different lesson or payload.
  if not exists (select 1 from public.lessons x where x.id=v_id
     and x.student_id=p_student_id and x.lesson_date=p_lesson_date
     and x.status=p_status and (p_minutes is null or x.minutes=p_minutes)
     and (p_rate is null or x.rate=p_rate)) then
    raise exception 'Idempotency key reused with different lesson';
  end if;
  return jsonb_build_object('state','saved','id',v_id,'replayed',true);
 end if;
 select * into v_version from public.student_details_at(p_student_id,p_lesson_date);
 if v_version.id is null then
  select * into v_version from public.student_versions where student_id=p_student_id
  order by effective_from,created_at,id limit 1;
  if v_version.id is null then raise exception 'No student settings available'; end if;
  v_status:='not_started';
 else
  v_status:=public.student_status_at(p_student_id,p_lesson_date);
 end if;
 if v_status is distinct from 'active' and not coalesce(p_confirm_inactive,false) then
  return jsonb_build_object('state','inactive','student_status',coalesce(v_status,'unknown'));
 end if;
 select x.id into v_existing from public.lessons x
 where x.student_id=p_student_id and x.lesson_date=p_lesson_date
 and not exists(select 1 from public.lesson_voids z where z.lesson_id=x.id)
 order by x.created_at desc,x.id desc limit 1;
 if v_existing is not null and not coalesce(p_confirm_duplicate,false) then
  return jsonb_build_object('state','duplicate','existing_id',v_existing);
 end if;
 v_mode:=v_version.billing_mode;
 v_minutes:=coalesce(p_minutes,v_version.minutes);
 if v_minutes not between 5 and 240 then raise exception 'Length must be 5 to 240 minutes'; end if;
 if v_mode not in ('per_lesson','monthly_flat') or v_mode is null
 then raise exception 'Invalid billing mode'; end if;
 if v_mode='monthly_flat' then
  if v_status='active' and coalesce(p_rate,0)<>0 then raise exception 'Monthly flat has no per-lesson charge'; end if;
  v_rate:=coalesce(p_rate,0);
  if v_rate<0 then raise exception 'Price must be nonnegative'; end if;
 else
  v_rate:=coalesce(p_rate,v_version.rate);
  if v_rate is null or v_rate<0 then raise exception 'Price must be nonnegative'; end if;
 end if;
 insert into public.lessons
 (ledger_id,student_id,lesson_date,minutes,rate,billing_mode,status,no_show,
  charge_override,cancelled_by,cancelled_in_time,channel,idempotency_key)
 values(v_ledger,p_student_id,p_lesson_date,v_minutes,v_rate,v_mode,p_status,false,
  null,null,null,p_channel,p_idempotency_key)
 returning id into v_id;
 return jsonb_build_object('state','saved','id',v_id,'replayed',false);
end $function$
;
CREATE OR REPLACE FUNCTION public.get_invoice_preview(p_student_id uuid, p_billing_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ledger uuid;
  v_student public.student_versions%rowtype;
  v_payer public.student_versions%rowtype;
  v_settings public.billing_settings_versions%rowtype;
  v_lines jsonb := '[]'::jsonb;
  v_excluded jsonb := '[]'::jsonb;
  v_errors jsonb := '[]'::jsonb;
  v_gross numeric(14,2) := 0;
  v_net numeric(14,2);
  v_vat numeric(14,2);
  v_month_end date;
  v_issued_on date := (now() at time zone 'Europe/Berlin')::date;
  v_lesson record;
  v_billable boolean;
  v_has_flat boolean := false;
  v_flat_amount numeric;
begin
  if (select auth.uid()) is null then
    raise exception 'unauthenticated';
  end if;
  if p_student_id is null or p_billing_month is null
     or extract(day from p_billing_month) <> 1 then
    raise exception 'invalid_month';
  end if;
  v_month_end := (p_billing_month + interval '1 month')::date;
  select s.ledger_id into v_ledger
    from public.students s
    join public.ledgers l on l.id=s.ledger_id
    where s.id=p_student_id and l.owner_id=(select auth.uid());
  if v_ledger is null then raise exception 'not_found'; end if;

  select * into v_student from public.student_details_at(p_student_id,p_billing_month);
  -- A student beginning mid-month has no first-of-month version. Use the
  -- first effective version in that month without backdating earlier months.
  if v_student.id is null then
    select sv.* into v_student from public.student_versions sv
      where sv.student_id=p_student_id
        and sv.effective_from>=p_billing_month
        and sv.effective_from<v_month_end
      order by sv.effective_from,sv.created_at,sv.id limit 1;
  end if;
  -- Legacy lessons may predate the first student_versions record. For per-lesson invoices, use current student identity only; lesson rates are immutable snapshots. Never backdate a monthly flat fee.
  if v_student.id is null and exists (select 1 from public.lessons x where x.student_id=p_student_id and x.lesson_date>=p_billing_month and x.lesson_date<v_month_end and x.rate>0) then
    select * into v_student from public.student_versions where student_id=p_student_id order by effective_from,created_at,id limit 1;
  end if;
  select * into v_payer from public.student_details_at(p_student_id,v_issued_on);
  if v_payer.id is null then v_payer := v_student; end if;
  select * into v_settings from public.ledger_settings_at(v_ledger,v_issued_on);
  if v_student.id is null then
    v_errors := v_errors || '["student_details_missing"]'::jsonb;
  end if;
  if v_settings.id is null then
    v_errors := v_errors || '["teacher_settings_missing"]'::jsonb;
  else
    if nullif(btrim(v_settings.tax_number),'') is null then
      v_errors := v_errors || '["teacher_tax_number_missing"]'::jsonb;
    end if;
    if nullif(btrim(v_settings.iban),'') is null then
      v_errors := v_errors || '["teacher_iban_missing"]'::jsonb;
    end if;
    if v_settings.vat_mode not in ('small_business','exempt_teaching','regular_19') then
      v_errors := v_errors || '["teacher_vat_mode_missing"]'::jsonb;
    end if;
  end if;
  if v_student.id is not null then
    if nullif(btrim(v_payer.payer_name),'') is null then
      v_errors := v_errors || '["payer_name_missing"]'::jsonb;
    end if;
    if v_payer.payer_address is null
       or nullif(btrim(v_payer.payer_address->>'street'),'') is null
       or nullif(btrim(v_payer.payer_address->>'postcode'),'') is null
       or nullif(btrim(v_payer.payer_address->>'city'),'') is null then
      v_errors := v_errors || '["payer_address_missing"]'::jsonb;
    end if;
  end if;

  if v_student.id is not null then
    -- The monthly fee is billed for the whole month; a fully paused month is excluded.
    -- A cancelled original does not prevent ordinary re-invoicing.
    v_has_flat := not exists (
      select 1 from public.invoice_lines il
      join public.invoices i on i.id=il.invoice_id
      where i.ledger_id=v_ledger and i.student_id=p_student_id
        and i.kind='standard'
        and il.billing_month=p_billing_month and il.lesson_id is null
        and not exists (select 1 from public.invoices c
                        where c.original_invoice_id=i.id and c.kind='cancellation')
    );
    select round(coalesce(sum(v.monthly_fee),0)/(v_month_end-p_billing_month),2) into v_flat_amount
    from generate_series(0,v_month_end-p_billing_month-1) d
    cross join lateral public.student_details_at(p_student_id,p_billing_month+d) v
    where v.billing_mode='monthly_flat' and public.student_status_at(p_student_id,p_billing_month+d)='active';
    if v_has_flat and v_flat_amount>0 then
      v_gross := v_flat_amount;
      v_lines := jsonb_build_array(jsonb_build_object(
        'lesson_id',null,'billing_month',p_billing_month,
        'description','Monatspauschale ' || to_char(p_billing_month,'MM.YYYY'),
        'gross_amount',to_char(v_gross,'FM999999999990.00')));
    end if;
  end if;

  for v_lesson in
    select x.id,x.lesson_date,x.minutes,x.rate,x.billing_mode,x.status,
           x.invoice_id, x.student_id
      from public.lessons x
      where x.ledger_id=v_ledger and x.student_id=p_student_id
        and x.lesson_date<v_month_end
        and x.lesson_date<=v_issued_on
        and public.invoice_allocation_month(date_trunc('month',x.lesson_date)::date,date_trunc('month',v_issued_on)::date, x.rate>0 and x.status in ('held','cancelled_billable') and exists(select 1 from public.invoices i where i.ledger_id=v_ledger and i.student_id=p_student_id and i.billing_month=date_trunc('month',x.lesson_date)::date and i.kind='standard' and not exists(select 1 from public.invoices c where c.original_invoice_id=i.id and c.kind='cancellation')))=p_billing_month
        and not exists(select 1 from public.lesson_voids z where z.lesson_id=x.id)
        and (x.invoice_id is null or exists(
          select 1 from public.invoices c
          where c.kind='cancellation' and c.original_invoice_id=x.invoice_id))
      order by x.lesson_date,x.created_at,x.id
  loop
    v_billable := v_lesson.status in ('held','cancelled_billable')
      and v_lesson.rate>0;
    if v_billable then
      v_gross := v_gross + round(v_lesson.rate,2);
      v_lines := v_lines || jsonb_build_array(jsonb_build_object(
        'lesson_id',v_lesson.id,
        'lesson_date',v_lesson.lesson_date,
        'description',case when v_lesson.status='cancelled_billable'
           then 'Kurzfristig abgesagte Unterrichtsstunde '
           else 'Unterrichtsstunde ' end || to_char(v_lesson.lesson_date,'DD.MM.YYYY'),
        'gross_amount',to_char(round(v_lesson.rate,2),'FM999999999990.00')));
    else
      v_excluded := v_excluded || jsonb_build_array(jsonb_build_object(
        'lesson_id',v_lesson.id,'lesson_date',v_lesson.lesson_date,
        'reason',case when v_lesson.rate=0 then 'zero_price'
          when v_lesson.billing_mode='monthly_flat' then 'monthly_flat'
          else 'not_billable' end));
    end if;
  end loop;
  if jsonb_array_length(v_lines)=0 then
    v_errors := v_errors || '["no_billable_items"]'::jsonb;
  end if;
  if p_billing_month>date_trunc('month',v_issued_on)::date then
    v_errors := v_errors || '["month_not_finished"]'::jsonb;
  end if;
  if v_settings.vat_mode='regular_19' then
    v_net := round(v_gross / 1.19,2);
    v_vat := v_gross-v_net;
  else
    v_net := v_gross;
    v_vat := 0;
  end if;
  return jsonb_build_object(
    'student_id',p_student_id,'billing_month',p_billing_month,
    'invoice_date',v_issued_on,
    'due_date',v_issued_on+coalesce(v_settings.payment_days,14),
    'student_name',v_student.student_name,
    'teacher',case when v_settings.id is null then null else jsonb_build_object(
      'name',v_settings.teacher_name,'address',v_settings.teacher_address,
      'email',v_settings.teacher_email,'tax_number',v_settings.tax_number,
      'iban',v_settings.iban,'bank_name',v_settings.bank_name,
      'phone',v_settings.phone) end,
    'payer',case when v_student.id is null then null else jsonb_build_object(
      'name',v_payer.payer_name,'address',v_payer.payer_address,
      'email',v_payer.payer_email) end,
    'vat_mode',v_settings.vat_mode,'lines',v_lines,
    'excluded_lessons',v_excluded,
    'net_amount',to_char(v_net,'FM999999999990.00'),
    'vat_amount',to_char(v_vat,'FM999999999990.00'),
    'gross_amount',to_char(v_gross,'FM999999999990.00'),
    'validation_errors',v_errors,'warnings',case when p_billing_month=date_trunc('month',v_issued_on)::date then '["month_not_finished"]'::jsonb else '[]'::jsonb end);
end;
$function$
;
