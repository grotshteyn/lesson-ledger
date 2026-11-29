create table public.invoice_payment_events (
 event_id bigint generated always as identity primary key,
 invoice_id uuid not null references public.invoices(id),
 paid_date date,
 recorded_at timestamptz not null default clock_timestamp(),
 recorded_by uuid not null
);
create index invoice_payment_events_latest on public.invoice_payment_events(invoice_id,event_id desc);
alter table public.invoice_payment_events enable row level security;
revoke all on public.invoice_payment_events from public,anon,authenticated;
grant select on public.invoice_payment_events to authenticated;
create policy invoice_payment_read on public.invoice_payment_events for select to authenticated using (exists(select 1 from public.invoices i join public.ledgers l on l.id=i.ledger_id where i.id=invoice_id and l.owner_id=(select auth.uid())));
create or replace function public.set_invoice_payment(p_invoice_id uuid,p_payment_status text,p_paid_date date default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare v public.invoices%rowtype; prior date; target date; changed boolean;
begin
 if auth.uid() is null then raise exception 'unauthenticated'; end if;
 if p_invoice_id is null or p_payment_status is null or p_payment_status not in ('open','paid') or (p_payment_status='open' and p_paid_date is not null) then raise exception 'invalid_arguments'; end if;
 select i.* into v from public.invoices i join public.ledgers l on l.id=i.ledger_id where i.id=p_invoice_id and l.owner_id=auth.uid();
 if not found then raise exception 'not_found'; end if;
 perform 1 from public.ledgers where id=v.ledger_id for update;
 if v.kind<>'standard' or exists(select 1 from public.invoices where original_invoice_id=v.id and kind='cancellation') then raise exception 'invoice_not_payable'; end if;
 select paid_date into prior from public.invoice_payment_events where invoice_id=v.id order by event_id desc limit 1;
 target:=case when p_payment_status='paid' then coalesce(p_paid_date,prior,(now() at time zone 'Europe/Berlin')::date) end;
 if target is not null and not isfinite(target) then raise exception 'invalid_paid_date'; end if;
 changed:=prior is distinct from target;
 if changed then insert into public.invoice_payment_events(invoice_id,paid_date,recorded_by) values(v.id,target,auth.uid()); end if;
 return jsonb_build_object('invoice_id',v.id,'payment_status',p_payment_status,'paid_date',target,'changed',changed);
end $$;
revoke all on function public.set_invoice_payment(uuid,text,date) from public,anon;
grant execute on function public.set_invoice_payment(uuid,text,date) to authenticated;
create or replace function public.list_student_open_invoices(p_student_id uuid) returns jsonb language plpgsql stable set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null then raise exception 'unauthenticated'; end if;
 if not exists(select 1 from public.students s join public.ledgers l on l.id=s.ledger_id where s.id=p_student_id and l.owner_id=auth.uid()) then raise exception 'not_found'; end if;
 select jsonb_build_object('student_id',p_student_id,'count',count(*),'total_amount',to_char(coalesce(sum(i.gross_amount),0),'FM999999999990.00'),'invoices',coalesce(jsonb_agg(jsonb_build_object('invoice_id',i.id,'student_id',i.student_id,'invoice_number',i.invoice_number,'billing_month',i.billing_month,'gross_amount',to_char(i.gross_amount,'FM999999999990.00')) order by i.billing_month,i.invoice_sequence),'[]'::jsonb)) into result
 from public.invoices i left join lateral (select paid_date from public.invoice_payment_events where invoice_id=i.id order by event_id desc limit 1) p on true
 where i.student_id=p_student_id and i.kind='standard' and p.paid_date is null and not exists(select 1 from public.invoices c where c.original_invoice_id=i.id and c.kind='cancellation');
 return result;
end $$;
revoke all on function public.list_student_open_invoices(uuid) from public,anon;
grant execute on function public.list_student_open_invoices(uuid) to authenticated;
CREATE OR REPLACE FUNCTION public.get_invoice(p_invoice_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare v public.invoices%rowtype; v_lines jsonb; v_cancel uuid; p public.invoice_payment_events%rowtype;
begin
 if (select auth.uid()) is null then raise exception 'unauthenticated'; end if;
 select i.* into v from public.invoices i join public.ledgers l on l.id=i.ledger_id
 where i.id=p_invoice_id and l.owner_id=(select auth.uid());
 if not found then raise exception 'not_found'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'line_number',il.line_number,'description',il.description,
  'lesson_date',il.lesson_date,'billing_month',il.billing_month,
  'gross_amount',to_char(il.gross_amount,'FM999999999990.00'),
  'net_amount',to_char(il.net_amount,'FM999999999990.00'),
  'vat_amount',to_char(il.vat_amount,'FM999999999990.00'),
  'lesson_id',il.lesson_id) order by il.line_number),'[]'::jsonb)
 into v_lines from public.invoice_lines il where il.invoice_id=v.id;
 select id into v_cancel from public.invoices
 where original_invoice_id=v.id and kind='cancellation';
 select * into p from public.invoice_payment_events where invoice_id=v.id order by event_id desc limit 1;
 return jsonb_build_object('invoice_id',v.id,'invoice_number',v.invoice_number,
  'kind',v.kind,'original_invoice_id',v.original_invoice_id,
  'student_id',v.student_id,'billing_month',v.billing_month,
  'issued_on',v.issued_on,'due_on',v.due_on,
  'net_amount',to_char(v.net_amount,'FM999999999990.00'),
  'vat_amount',to_char(v.vat_amount,'FM999999999990.00'),
  'gross_amount',to_char(v.gross_amount,'FM999999999990.00'),
  'vat_mode',v.vat_mode,'snapshot',v.snapshot,'lines',v_lines,
  'status',case when v_cancel is not null then 'cancelled' else 'issued' end,
  'payment_status',case when v.kind<>'standard' then null when p.paid_date is null then 'open' else 'paid' end,'paid_date',p.paid_date,'cancellation_invoice_id',v_cancel,'pdf_status','on_demand');
end;
$function$
;
CREATE OR REPLACE FUNCTION public.list_invoice_overview(p_through_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare v_ledger uuid; v_month date; v_start date; v_rows jsonb:='[]'::jsonb;
 v_candidates jsonb; v_issued jsonb; v_student record; v_preview jsonb;
begin
 if (select auth.uid()) is null then raise exception 'unauthenticated'; end if;
 if p_through_month is null or extract(day from p_through_month)<>1
    or p_through_month>date_trunc('month',(now() at time zone 'Europe/Berlin')::date)::date
 then raise exception 'invalid_month'; end if;
 select id into v_ledger from public.ledgers where owner_id=(select auth.uid());
 if v_ledger is null then raise exception 'not_found'; end if;
 -- Include older service and contract months; no silent history cutoff.
 v_start:=(least(p_through_month,(date_trunc('month',(now() at time zone 'Europe/Berlin')::date)-interval '1 month')::date)-interval '23 months')::date;
 select least(v_start,coalesce(min(d),v_start)) into v_start from (select date_trunc('month',lesson_date)::date d from public.lessons where ledger_id=v_ledger and invoice_id is null union all select date_trunc('month',effective_from)::date from public.student_versions where ledger_id=v_ledger and billing_mode='monthly_flat' union all select billing_month from public.invoices where ledger_id=v_ledger) dates;
 for v_month in select g::date from generate_series(v_start,p_through_month,'1 month') g
 loop
   v_candidates:='[]'::jsonb;
   for v_student in
     select s.id from public.students s where s.ledger_id=v_ledger

   loop
     v_preview:=public.get_invoice_preview(v_student.id,v_month);
     if (v_preview->>'gross_amount')::numeric>0 then
       v_candidates:=v_candidates||jsonb_build_array(jsonb_build_object(
         'student_id',v_student.id,'student_name',v_preview->>'student_name',
         'billing_month',v_month,'gross_amount',v_preview->>'gross_amount',
         'status',case when jsonb_array_length(v_preview->'validation_errors')=0 then 'ready' when jsonb_array_length(v_preview->'validation_errors')=0
            then 'ready' else 'missing_details' end,
         'validation_errors',v_preview->'validation_errors'));
     end if;
   end loop;
   select coalesce(jsonb_agg(jsonb_build_object(
     'invoice_id',i.id,'student_id',i.student_id,'invoice_number',i.invoice_number,
     'kind',i.kind,'original_invoice_id',i.original_invoice_id,'issued_on',i.issued_on,
     'gross_amount',to_char(i.gross_amount,'FM999999999990.00'),
     'payment_status',case when i.kind<>'standard' then null when p.paid_date is null then 'open' else 'paid' end,'paid_date',p.paid_date,
     'status',case when exists(select 1 from public.invoices c
        where c.original_invoice_id=i.id) then 'cancelled' else 'issued' end)
      order by i.issued_on,i.invoice_sequence),'[]'::jsonb)
   into v_issued from public.invoices i left join lateral (select paid_date from public.invoice_payment_events where invoice_id=i.id order by event_id desc limit 1) p on true
   where i.ledger_id=v_ledger and i.billing_month=v_month;
   if jsonb_array_length(v_candidates)>0 or jsonb_array_length(v_issued)>0 then
     v_rows:=v_rows||jsonb_build_array(jsonb_build_object(
       'billing_month',v_month,'candidates',v_candidates,'issued',v_issued));
   end if;
 end loop;
 return jsonb_build_object('months',v_rows);
end;
$function$
;