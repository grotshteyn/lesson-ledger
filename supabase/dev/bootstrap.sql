-- 20261129173137 e1_ledger_and_settings
create table public.ledgers (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null unique references auth.users(id) on delete cascade,
 created_at timestamptz not null default now()
);
create table public.billing_settings_versions (
 id uuid primary key default gen_random_uuid(),
 ledger_id uuid not null references public.ledgers(id),
 effective_from date not null default current_date,
 created_at timestamptz not null default now(),
 teacher_name text not null check(length(trim(teacher_name))>0),
 teacher_address jsonb not null,
 teacher_email text not null,
 tax_number text,
 vat_mode text not null check(vat_mode in ('small_business','exempt_teaching','regular_19','unsure')),
 iban text,
 bank_name text,
 payment_days integer not null default 14 check(payment_days between 1 and 365),
 cancellation_rule text not null default '24h',
 phone text,
 invoice_prefix text not null default 'YYYY',
 constraint address_object check (jsonb_typeof(teacher_address)='object')
);
create index on public.billing_settings_versions (ledger_id,effective_from desc,created_at desc);
alter table public.ledgers enable row level security;
alter table public.billing_settings_versions enable row level security;
create policy "owner reads ledger" on public.ledgers for select to authenticated using (owner_id=(select auth.uid()));
create policy "owner creates ledger" on public.ledgers for insert to authenticated with check (owner_id=(select auth.uid()));
create policy "owner reads settings" on public.billing_settings_versions for select to authenticated using (exists (select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
create policy "owner adds settings" on public.billing_settings_versions for insert to authenticated with check (exists (select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
revoke all on public.ledgers,public.billing_settings_versions from anon;
grant select,insert on public.ledgers,public.billing_settings_versions to authenticated;
create or replace function public.ensure_my_ledger()
returns uuid language plpgsql security invoker set search_path = '' as $$
declare result uuid;
begin
 insert into public.ledgers(owner_id) values ((select auth.uid()))
 on conflict(owner_id) do nothing;
 select id into result from public.ledgers where owner_id=(select auth.uid());
 return result;
end $$;
revoke all on function public.ensure_my_ledger() from public,anon;
grant execute on function public.ensure_my_ledger() to authenticated;

-- 20261129173139 e1_settings_integrity_and_effective_date
alter table public.billing_settings_versions add constraint teacher_email_format check (teacher_email ~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$');
alter table public.billing_settings_versions add constraint german_address_complete check (
 length(trim(coalesce(teacher_address->>'street','')))>0
 and coalesce(teacher_address->>'postcode','') ~ '^[0-9]{5}$'
 and length(trim(coalesce(teacher_address->>'city','')))>0
);
alter table public.billing_settings_versions add constraint iban_shape check (iban is null or iban='' or upper(regexp_replace(iban,'[[:space:]]','','g')) ~ '^[A-Z]{2}[A-Z0-9]{13,32}$');
create or replace function public.ledger_settings_at(p_ledger uuid,p_date date)
returns setof public.billing_settings_versions language sql stable security invoker set search_path='' as $$
select s.* from public.billing_settings_versions s
where s.ledger_id=p_ledger and s.effective_from<=p_date
order by s.effective_from desc,s.created_at desc limit 1
$$;
revoke all on function public.ledger_settings_at(uuid,date) from public,anon;
grant execute on function public.ledger_settings_at(uuid,date) to authenticated;
create or replace function public.block_settings_mutation() returns trigger language plpgsql security invoker set search_path='' as $$
begin raise exception 'Settings history is append-only'; end $$;
create trigger settings_no_update before update or delete on public.billing_settings_versions for each row execute function public.block_settings_mutation();
revoke update,delete on public.billing_settings_versions from authenticated;


-- 20261129173141 e1_enforce_billing_settings_effective_dates
create or replace function public.validate_new_billing_settings()
returns trigger language plpgsql security invoker set search_path='' as $$
declare prior_vat text;
begin
 if new.effective_from < current_date then
  raise exception 'Billing settings cannot be backdated';
 end if;
 if length(trim(coalesce(new.teacher_address->>'country',''))) = 0 then
  raise exception 'Address country is required';
 end if;
 if new.vat_mode = 'regular_19' and new.payment_days < 1 then
  raise exception 'Invalid payment terms';
 end if;
 select s.vat_mode into prior_vat from public.billing_settings_versions s
 where s.ledger_id = new.ledger_id and s.effective_from <= new.effective_from
 order by s.effective_from desc,s.created_at desc limit 1;
 return new;
end $$;
create trigger validate_billing_settings_before_insert before insert on public.billing_settings_versions for each row execute function public.validate_new_billing_settings();
revoke all on function public.validate_new_billing_settings() from public,anon,authenticated;

-- 20261129173150 e2_students_foundation
-- E2 WP1: student identity, dated details, lifecycle history.
-- Apply to a dedicated test database before production.
create table public.students (
 id uuid primary key default gen_random_uuid(),
 ledger_id uuid not null references public.ledgers(id),
 created_at timestamptz not null default now(),
 unique (id, ledger_id)
);
create index students_ledger_idx on public.students(ledger_id);

create table public.student_versions (
 id uuid primary key default gen_random_uuid(),
 student_id uuid not null,
 ledger_id uuid not null,
 effective_from date not null,
 created_at timestamptz not null default now(),
 student_name text not null check (length(btrim(student_name)) > 0),
 nickname text,
 subject text not null check (length(btrim(subject)) > 0),
 minutes integer not null check (minutes > 0),
 lessons_per_week numeric(5,2) not null default 1 check (lessons_per_week > 0),
 billing_mode text not null check (billing_mode in ('per_lesson','monthly_flat')),
 rate numeric(12,2),
 monthly_fee numeric(12,2),
 payer_name text not null check (length(btrim(payer_name)) > 0),
 payer_address jsonb,
 payer_email text,
 location text check (location in ('my_place','student_home','online')),
 cancellation_rule text not null default '24h' check (cancellation_rule='24h'),
 constraint student_versions_parent_fk foreign key(student_id,ledger_id)
   references public.students(id,ledger_id),
 constraint student_versions_price_chk check (
   (billing_mode='per_lesson' and rate>0 and monthly_fee is null)
   or (billing_mode='monthly_flat' and monthly_fee>0 and rate is null)),
 constraint student_versions_email_chk check (
   payer_email is null or payer_email='' or payer_email ~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$')
);
create index student_versions_asof_idx
 on public.student_versions(student_id,effective_from desc,created_at desc,id desc);

create table public.student_status_events (
 id uuid primary key default gen_random_uuid(),
 student_id uuid not null,
 ledger_id uuid not null,
 effective_from date not null,
 created_at timestamptz not null default now(),
 event_type text not null check(event_type in ('pause','restart','end','remove')),
 pause_until date,
 constraint student_status_parent_fk foreign key(student_id,ledger_id)
   references public.students(id,ledger_id),
 constraint student_status_pause_chk check (
   (event_type='pause' and (pause_until is null or pause_until>effective_from))
   or (event_type<>'pause' and pause_until is null))
);
create index student_status_asof_idx
 on public.student_status_events(student_id,effective_from desc,created_at desc,id desc);

alter table public.students enable row level security;
alter table public.student_versions enable row level security;
alter table public.student_status_events enable row level security;

create policy students_read on public.students for select to authenticated
 using (exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
create policy students_add on public.students for insert to authenticated
 with check (exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
create policy student_versions_read on public.student_versions for select to authenticated
 using (exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
create policy student_versions_add on public.student_versions for insert to authenticated
 with check (exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
create policy student_status_read on public.student_status_events for select to authenticated
 using (exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
create policy student_status_add on public.student_status_events for insert to authenticated
 with check (exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));

-- Do not grant UPDATE or DELETE to browser roles.
revoke update,delete on public.students,public.student_versions,public.student_status_events from anon,authenticated;
grant select,insert on public.students,public.student_versions,public.student_status_events to authenticated;

-- Invoker rights preserve table RLS; no client-side historical calculations.
create function public.student_details_at(p_student_id uuid,p_at date default current_date)
returns setof public.student_versions language sql stable security invoker
set search_path = '' as $$
 select v.* from public.student_versions v
 where v.student_id=p_student_id and v.effective_from<=p_at
 order by v.effective_from desc,v.created_at desc,v.id desc limit 1
$$;
create function public.student_status_at(p_student_id uuid,p_at date default current_date)
returns text language sql stable security invoker
set search_path = '' as $$
 with latest as (
  select e.* from public.student_status_events e
  where e.student_id=p_student_id and e.effective_from<=p_at
  order by e.effective_from desc,e.created_at desc,e.id desc limit 1
 )
 select case when not exists (select 1 from public.students s where s.id=p_student_id) then null
 else coalesce((select case
   when event_type='pause' and pause_until is not null and p_at>=pause_until then 'active'
   when event_type='pause' then 'paused'
   when event_type='restart' then 'active'
   when event_type='end' then 'ended'
   when event_type='remove' then 'removed'
 end from latest),'active') end
$$;
revoke all on function public.student_details_at(uuid,date),public.student_status_at(uuid,date) from public,anon;
grant execute on function public.student_details_at(uuid,date),public.student_status_at(uuid,date) to authenticated;

-- Initial monthly-flat students may start on any date; only subsequent monthly
-- changes and flat-fee pauses must be first-of-month, validated by write RPC.
-- Note: creation must use one transactional RPC before ST-1 ships.
-- Status-event conflict validation and monthly pause boundaries must be
-- enforced by the write RPC, not by trusting the browser.


-- 20261129173152 e2_create_student
-- E2: transactional student creation, owned by authenticated ledger.
create or replace function public.create_student(p_details jsonb)
returns uuid language plpgsql security invoker set search_path='' as $$
declare
 v_ledger uuid;
 v_student uuid;
 v_name text := nullif(btrim(p_details->>'student_name'),'');
 v_subject text := nullif(btrim(p_details->>'subject'),'');
 v_payer text := nullif(btrim(p_details->>'payer_name'),'');
 v_mode text := p_details->>'billing_mode';
 v_date date;
 v_minutes integer;
 v_frequency numeric;
 v_price numeric;
 v_email text := nullif(btrim(p_details->>'payer_email'),'');
begin
 if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
 select l.id into v_ledger from public.ledgers l where l.owner_id=(select auth.uid()) limit 1;
 if v_ledger is null then raise exception 'Ledger not found'; end if;
 if v_name is null or v_subject is null or v_payer is null then
   raise exception 'Student name, subject and payer name are required';
 end if;
 if v_mode not in ('per_lesson','monthly_flat') or v_mode is null then
   raise exception 'Invalid billing mode';
 end if;
 begin
  v_date := coalesce((p_details->>'start_date')::date,current_date);
  v_minutes := (p_details->>'minutes')::integer;
  v_frequency := coalesce((p_details->>'lessons_per_week')::numeric,1);
  v_price := (p_details->>'price')::numeric;
 exception when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow then
  raise exception 'Invalid date, lesson length, frequency or price';
 end;
 if v_minutes is null or v_minutes<=0 or v_frequency<=0 or v_frequency is null
    or v_price<=0 or v_price is null then
  raise exception 'Lesson length, frequency and price must be positive';
 end if;
 if v_email is not null and v_email !~* '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
  raise exception 'Invalid payer email';
 end if;
 insert into public.students(ledger_id) values(v_ledger) returning id into v_student;
 insert into public.student_versions(student_id,ledger_id,effective_from,student_name,nickname,subject,
 minutes,lessons_per_week,billing_mode,rate,monthly_fee,payer_name,payer_address,payer_email,location)
 values(v_student,v_ledger,v_date,v_name,nullif(btrim(p_details->>'nickname'),''),v_subject,
 v_minutes,v_frequency,v_mode,
 case when v_mode='per_lesson' then v_price end,
 case when v_mode='monthly_flat' then v_price end,
 v_payer,p_details->'payer_address',v_email,nullif(p_details->>'location',''));
 return v_student;
end $$;
revoke all on function public.create_student(jsonb) from public,anon;
grant execute on function public.create_student(jsonb) to authenticated;
-- Prevent partial writes by clients; all student creation goes through RPC.
revoke insert on public.students,public.student_versions from authenticated;
create index student_versions_parent_ledger_idx on public.student_versions(student_id,ledger_id);
create index student_status_parent_ledger_idx on public.student_status_events(student_id,ledger_id);


-- 20261129173154 e2_create_student_invoker_grants
grant insert on public.students,public.student_versions to authenticated;

-- 20261129173222 e2_student_changes
-- E2: effective-dated changes and lifecycle commands.
create function public.change_student(p_student_id uuid,p_effective_from date,p_changes jsonb)
returns uuid language plpgsql security invoker set search_path='' as $$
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
 where s.id=p_student_id and l.owner_id=(select auth.uid());
 if v_ledger is null then raise exception 'Student not found'; end if;
 if p_effective_from is null then raise exception 'Effective date required'; end if;
 select * into old from public.student_details_at(p_student_id,p_effective_from);
 if old.id is null then raise exception 'Date precedes student start'; end if;
 if p_changes ? 'student_name' then raise exception 'Student name changes are not supported'; end if;
 v_mode:=coalesce(p_changes->>'billing_mode',old.billing_mode);
 v_price:=case when p_changes ? 'price' then (p_changes->>'price')::numeric
               when v_mode=old.billing_mode then coalesce(old.rate,old.monthly_fee)
               else null end;
 v_name:=old.student_name;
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
 if (old.billing_mode='monthly_flat' or v_mode='monthly_flat')
 and extract(day from p_effective_from)<>1
 and (v_mode<>old.billing_mode or v_price is distinct from coalesce(old.rate,old.monthly_fee))
 then raise exception 'Monthly billing changes must start on the first day of a month'; end if;
 insert into public.student_versions(student_id,ledger_id,effective_from,student_name,nickname,subject,
 minutes,lessons_per_week,billing_mode,rate,monthly_fee,payer_name,payer_address,payer_email,location)
 values(p_student_id,v_ledger,p_effective_from,v_name,
 case when p_changes ? 'nickname' then nullif(btrim(p_changes->>'nickname'),'') else old.nickname end,
 v_subject,v_minutes,v_frequency,v_mode,
 case when v_mode='per_lesson' then v_price end,
 case when v_mode='monthly_flat' then v_price end,
 v_payer,v_address,v_email,v_location) returning id into v_id;
 return v_id;
end $$;
create function public.set_student_status(p_student_id uuid,p_event text,p_effective_from date,p_pause_until date default null)
returns uuid language plpgsql security invoker set search_path='' as $$
declare
 v_ledger uuid;
 v_current text;
 v_billing text;
 v_id uuid;
 v_start date;
begin
 select s.ledger_id into v_ledger from public.students s join public.ledgers l on l.id=s.ledger_id
 where s.id=p_student_id and l.owner_id=(select auth.uid());
 if v_ledger is null then raise exception 'Student not found'; end if;
 if p_effective_from is null then raise exception 'Effective date required'; end if;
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
  -- E3 must also check lessons before allowing removal.
 end if;
 if p_event='pause' and p_pause_until is not null and p_pause_until<=p_effective_from
 then raise exception 'Pause end must be after start'; end if;
 if p_event<>'pause' and p_pause_until is not null then raise exception 'Pause end only allowed for pause'; end if;
 if v_billing='monthly_flat' and p_event in ('pause','restart','end')
 and extract(day from p_effective_from)<>1
 then raise exception 'Monthly flat-fee status changes must start on the first of a month'; end if;
 insert into public.student_status_events(student_id,ledger_id,effective_from,event_type,pause_until)
 values(p_student_id,v_ledger,p_effective_from,p_event,p_pause_until) returning id into v_id;
 return v_id;
end $$;
revoke all on function public.change_student(uuid,date,jsonb),public.set_student_status(uuid,text,date,date) from public,anon;
grant execute on function public.change_student(uuid,date,jsonb),public.set_student_status(uuid,text,date,date) to authenticated;


-- 20261129173223 e2_harden_student_writes
-- E2: only audited RPCs may append student records.
alter function public.create_student(jsonb) security definer;
alter function public.change_student(uuid,date,jsonb) security definer;
alter function public.set_student_status(uuid,text,date,date) security definer;
revoke insert on public.students,public.student_versions,public.student_status_events from authenticated,anon;
drop policy if exists students_add on public.students;
drop policy if exists student_versions_add on public.student_versions;
drop policy if exists student_status_add on public.student_status_events;
-- Monthly flat-fee versions may only change at month boundaries, except the initial version.
create or replace function public.enforce_monthly_student_version_date()
returns trigger language plpgsql set search_path='' as $$
declare v_previous public.student_versions%rowtype;
begin
 select * into v_previous from public.student_versions v
 where v.student_id=new.student_id and v.effective_from<=new.effective_from
 order by v.effective_from desc,v.created_at desc,v.id desc limit 1;
 if v_previous.id is not null and
 (new.billing_mode='monthly_flat' or v_previous.billing_mode='monthly_flat')
 and extract(day from new.effective_from)<>1 then
 raise exception 'Monthly billing changes must start on the first day of a month';
 end if;
 return new;
end $$;
create trigger enforce_monthly_student_version_date before insert on public.student_versions
for each row execute function public.enforce_monthly_student_version_date();
-- A removed student is a permanent tombstone, not a reversible status.
create or replace function public.prevent_removed_student_restart()
returns trigger language plpgsql set search_path='' as $$
begin
 if exists(select 1 from public.student_status_events e where e.student_id=new.student_id and e.event_type='remove')
 then raise exception 'Removed students cannot be reactivated'; end if;
 return new;
end $$;
create trigger prevent_removed_student_restart before insert on public.student_status_events
for each row execute function public.prevent_removed_student_restart();


-- 20261129173225 e2_precise_event_order
-- Each append in one transaction needs distinct timestamps for as-of ordering.
alter table public.student_versions alter column created_at set default clock_timestamp();
alter table public.student_status_events alter column created_at set default clock_timestamp();


-- 20261129173227 e2_ranked_student_search
create schema if not exists extensions;
create extension if not exists unaccent with schema extensions;
create extension if not exists pg_trgm with schema extensions;
create function public.find_students(p_query text default '',p_status text default 'active',p_at date default current_date)
returns table(student_id uuid,student_name text,nickname text,subject text,payer_name text,billing_mode text,rate numeric,monthly_fee numeric,status text,match_rank integer)
language sql stable security invoker set search_path='' as $$
 with terms as (
  select extensions.unaccent(lower(btrim(coalesce(p_query,'')))) as needle
 ),
 candidates as (
  select s.id as student_id,v.student_name,v.nickname,v.subject,v.payer_name,v.billing_mode,v.rate,v.monthly_fee,
   public.student_status_at(s.id,p_at) as status,
   extensions.unaccent(lower(coalesce(v.student_name,''))) as full_name,
   extensions.unaccent(lower(coalesce(v.nickname,''))) as short_name
  from public.students s
  cross join lateral public.student_details_at(s.id,p_at) v
  where exists(select 1 from public.ledgers l where l.id=s.ledger_id and l.owner_id=(select auth.uid()))
 ),
 ranked as (
  select c.*,
  case when t.needle='' then 0
   when c.full_name=t.needle or c.short_name=t.needle or exists (
    select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w where w=t.needle) then 0
   when c.full_name like t.needle||'%' or c.short_name like t.needle||'%' or exists (
    select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w where w like t.needle||'%') then 1
   when c.full_name like '%'||t.needle||'%' or c.short_name like '%'||t.needle||'%' then 2
   when length(t.needle)>=3 and (
     extensions.similarity(c.full_name,t.needle)>=0.25
     or extensions.similarity(c.short_name,t.needle)>=0.25
     or exists(select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w
               where extensions.similarity(w,t.needle)>=0.25)
    ) then 3
   else 99 end as match_rank
  from candidates c cross join terms t
 )
 select r.student_id,r.student_name,r.nickname,r.subject,r.payer_name,r.billing_mode,r.rate,r.monthly_fee,r.status,r.match_rank
 from ranked r
 where r.match_rank<99 and r.status<>'removed'
 and (p_status is null or r.status=p_status)
 order by r.match_rank,r.student_name,r.student_id
 limit 100
$$;
revoke all on function public.find_students(text,text,date) from public,anon;
grant execute on function public.find_students(text,text,date) to authenticated;


-- 20261129173229 e2_search_typo_distance
create extension if not exists fuzzystrmatch with schema extensions;
create or replace function public.find_students(p_query text default '',p_status text default 'active',p_at date default current_date)
returns table(student_id uuid,student_name text,nickname text,subject text,payer_name text,billing_mode text,rate numeric,monthly_fee numeric,status text,match_rank integer)
language sql stable security invoker set search_path='' as $$
 with terms as (select extensions.unaccent(lower(btrim(coalesce(p_query,'')))) as needle),
 candidates as (
  select s.id as student_id,v.student_name,v.nickname,v.subject,v.payer_name,v.billing_mode,v.rate,v.monthly_fee,
   public.student_status_at(s.id,p_at) as status,
   extensions.unaccent(lower(coalesce(v.student_name,''))) as full_name,
   extensions.unaccent(lower(coalesce(v.nickname,''))) as short_name
  from public.students s cross join lateral public.student_details_at(s.id,p_at) v
  where exists(select 1 from public.ledgers l where l.id=s.ledger_id and l.owner_id=(select auth.uid()))
 ),
 ranked as (
  select c.*,
  case when t.needle='' then 0
   when c.full_name=t.needle or c.short_name=t.needle or exists (
    select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w where w=t.needle) then 0
   when c.full_name like t.needle||'%' or c.short_name like t.needle||'%' or exists (
    select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w where w like t.needle||'%') then 1
   when c.full_name like '%'||t.needle||'%' or c.short_name like '%'||t.needle||'%' then 2
   when length(t.needle)>=3 and (
    extensions.similarity(c.full_name,t.needle)>=0.25
    or extensions.similarity(c.short_name,t.needle)>=0.25
    or exists(select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w
      where (extensions.similarity(w,t.needle)>=0.25 or
        (length(w)<=255 and length(t.needle)<=255 and
         abs(length(w)-length(t.needle))<=2 and
         extensions.levenshtein_less_equal(w,t.needle,2)<=case when length(t.needle)>=5 then 2 else 1 end)))
   ) then 3 else 99 end as match_rank
  from candidates c cross join terms t
 )
 select r.student_id,r.student_name,r.nickname,r.subject,r.payer_name,r.billing_mode,r.rate,r.monthly_fee,r.status,r.match_rank
 from ranked r
 where r.match_rank<99 and r.status<>'removed' and (p_status is null or r.status=p_status)
 order by r.match_rank,r.student_name,r.student_id limit 100
$$;


-- 20261129173236 e2_search_transposition_tolerance
create extension if not exists fuzzystrmatch with schema extensions;
create or replace function public.find_students(p_query text default '',p_status text default 'active',p_at date default current_date)
returns table(student_id uuid,student_name text,nickname text,subject text,payer_name text,billing_mode text,rate numeric,monthly_fee numeric,status text,match_rank integer)
language sql stable security invoker set search_path='' as $$
 with terms as (select extensions.unaccent(lower(btrim(coalesce(p_query,'')))) as needle),
 candidates as (
  select s.id as student_id,v.student_name,v.nickname,v.subject,v.payer_name,v.billing_mode,v.rate,v.monthly_fee,
   public.student_status_at(s.id,p_at) as status,
   extensions.unaccent(lower(coalesce(v.student_name,''))) as full_name,
   extensions.unaccent(lower(coalesce(v.nickname,''))) as short_name
  from public.students s cross join lateral public.student_details_at(s.id,p_at) v
  where exists(select 1 from public.ledgers l where l.id=s.ledger_id and l.owner_id=(select auth.uid()))
 ),
 ranked as (
  select c.*,
  case when t.needle='' then 0
   when c.full_name=t.needle or c.short_name=t.needle or exists (
    select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w where w=t.needle) then 0
   when c.full_name like t.needle||'%' or c.short_name like t.needle||'%' or exists (
    select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w where w like t.needle||'%') then 1
   when c.full_name like '%'||t.needle||'%' or c.short_name like '%'||t.needle||'%' then 2
   when length(t.needle)>=3 and (
    extensions.similarity(c.full_name,t.needle)>=0.25
    or extensions.similarity(c.short_name,t.needle)>=0.25
    or exists(select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w
      where (extensions.similarity(w,t.needle)>=0.25 or
        (length(w)<=255 and length(t.needle)<=255 and
         abs(length(w)-length(t.needle))<=2 and
         extensions.levenshtein_less_equal(w,t.needle,2)<=case when length(t.needle)>=4 then 2 else 1 end)))
   ) then 3 else 99 end as match_rank
  from candidates c cross join terms t
 )
 select r.student_id,r.student_name,r.nickname,r.subject,r.payer_name,r.billing_mode,r.rate,r.monthly_fee,r.status,r.match_rank
 from ranked r
 where r.match_rank<99 and r.status<>'removed' and (p_status is null or r.status=p_status)
 order by r.match_rank,r.student_name,r.student_id limit 100
$$;


-- 20261129173238 e2_search_future_students
create extension if not exists fuzzystrmatch with schema extensions;
create or replace function public.find_students(p_query text default '',p_status text default 'active',p_at date default current_date)
returns table(student_id uuid,student_name text,nickname text,subject text,payer_name text,billing_mode text,rate numeric,monthly_fee numeric,status text,match_rank integer)
language sql stable security invoker set search_path='' as $$
 with terms as (select extensions.unaccent(lower(btrim(coalesce(p_query,'')))) as needle),
 candidates as (
  select s.id as student_id,v.student_name,v.nickname,v.subject,v.payer_name,v.billing_mode,v.rate,v.monthly_fee,
   public.student_status_at(s.id,p_at) as status,
   extensions.unaccent(lower(coalesce(v.student_name,''))) as full_name,
   extensions.unaccent(lower(coalesce(v.nickname,''))) as short_name
  from public.students s cross join lateral (
    select sv.* from public.student_versions sv where sv.student_id=s.id
    order by case when sv.effective_from<=p_at then 0 else 1 end,
      case when sv.effective_from<=p_at then sv.effective_from end desc,
      case when sv.effective_from>p_at then sv.effective_from end asc,
      sv.created_at desc,sv.id desc limit 1
   ) v
  where exists(select 1 from public.ledgers l where l.id=s.ledger_id and l.owner_id=(select auth.uid()))
 ),
 ranked as (
  select c.*,
  case when t.needle='' then 0
   when c.full_name=t.needle or c.short_name=t.needle or exists (
    select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w where w=t.needle) then 0
   when c.full_name like t.needle||'%' or c.short_name like t.needle||'%' or exists (
    select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w where w like t.needle||'%') then 1
   when c.full_name like '%'||t.needle||'%' or c.short_name like '%'||t.needle||'%' then 2
   when length(t.needle)>=3 and (
    extensions.similarity(c.full_name,t.needle)>=0.25
    or extensions.similarity(c.short_name,t.needle)>=0.25
    or exists(select 1 from regexp_split_to_table(c.full_name,'[[:space:]]+') w
      where (extensions.similarity(w,t.needle)>=0.25 or
        (length(w)<=255 and length(t.needle)<=255 and
         abs(length(w)-length(t.needle))<=2 and
         extensions.levenshtein_less_equal(w,t.needle,2)<=case when length(t.needle)>=4 then 2 else 1 end)))
   ) then 3 else 99 end as match_rank
  from candidates c cross join terms t
 )
 select r.student_id,r.student_name,r.nickname,r.subject,r.payer_name,r.billing_mode,r.rate,r.monthly_fee,r.status,r.match_rank
 from ranked r
 where r.match_rank<99 and r.status<>'removed' and (p_status is null or r.status=p_status)
 order by r.match_rank,r.student_name,r.student_id limit 100
$$;


-- 20261129173240 e2_reject_blank_student_changes
create or replace function public.change_student(p_student_id uuid,p_effective_from date,p_changes jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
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
 where s.id=p_student_id and l.owner_id=(select auth.uid());
 if v_ledger is null then raise exception 'Student not found'; end if;
 if p_effective_from is null then raise exception 'Effective date required'; end if;
 select * into old from public.student_details_at(p_student_id,p_effective_from);
 if old.id is null then raise exception 'Date precedes student start'; end if;
 if p_changes ? 'student_name' then raise exception 'Student name changes are not supported'; end if;
 if (p_changes ? 'subject' and nullif(btrim(p_changes->>'subject'),'') is null)
 or (p_changes ? 'payer_name' and nullif(btrim(p_changes->>'payer_name'),'') is null)
 then raise exception 'Subject and payer name cannot be blank'; end if;
 v_mode:=coalesce(p_changes->>'billing_mode',old.billing_mode);
 v_price:=case when p_changes ? 'price' then (p_changes->>'price')::numeric
               when v_mode=old.billing_mode then coalesce(old.rate,old.monthly_fee)
               else null end;
 v_name:=old.student_name;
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
 if (old.billing_mode='monthly_flat' or v_mode='monthly_flat')
 and extract(day from p_effective_from)<>1
 and (v_mode<>old.billing_mode or v_price is distinct from coalesce(old.rate,old.monthly_fee))
 then raise exception 'Monthly billing changes must start on the first day of a month'; end if;
 insert into public.student_versions(student_id,ledger_id,effective_from,student_name,nickname,subject,
 minutes,lessons_per_week,billing_mode,rate,monthly_fee,payer_name,payer_address,payer_email,location)
 values(p_student_id,v_ledger,p_effective_from,v_name,
 case when p_changes ? 'nickname' then nullif(btrim(p_changes->>'nickname'),'') else old.nickname end,
 v_subject,v_minutes,v_frequency,v_mode,
 case when v_mode='per_lesson' then v_price end,
 case when v_mode='monthly_flat' then v_price end,
 v_payer,v_address,v_email,v_location) returning id into v_id;
 return v_id;
end $$;


-- 20261129173241 e2_monthly_pause_end_guard
create or replace function public.set_student_status(p_student_id uuid,p_event text,p_effective_from date,p_pause_until date default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare
 v_ledger uuid;
 v_current text;
 v_billing text;
 v_id uuid;
 v_start date;
 v_has_lessons boolean;
begin
 select s.ledger_id into v_ledger from public.students s join public.ledgers l on l.id=s.ledger_id
 where s.id=p_student_id and l.owner_id=(select auth.uid());
 if v_ledger is null then raise exception 'Student not found'; end if;
 if p_effective_from is null then raise exception 'Effective date required'; end if;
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
 if p_event='pause' and v_billing='monthly_flat' and p_pause_until is not null
 and extract(day from p_pause_until)<>1 then raise exception 'Monthly flat-fee auto restart must be the first of a month'; end if;
 if p_event='pause' and p_pause_until is not null and p_pause_until<=p_effective_from
 then raise exception 'Pause end must be after start'; end if;
 if p_event<>'pause' and p_pause_until is not null then raise exception 'Pause end only allowed for pause'; end if;
 if v_billing='monthly_flat' and p_event in ('pause','restart','end')
 and extract(day from p_effective_from)<>1
 then raise exception 'Monthly flat-fee status changes must start on the first of a month'; end if;
 insert into public.student_status_events(student_id,ledger_id,effective_from,event_type,pause_until)
 values(p_student_id,v_ledger,p_effective_from,p_event,p_pause_until) returning id into v_id;
 return v_id;
end $$;


-- 20261129175054 dev_reconstructed_lesson_foundation
create table public.lessons (
id uuid primary key default gen_random_uuid(), ledger_id uuid not null references public.ledgers(id), student_id uuid not null, lesson_date date not null, minutes integer not null check(minutes between 5 and 240), rate numeric(12,2) not null check(rate>=0), billing_mode text not null check(billing_mode in ('per_lesson','monthly_flat')), status text not null check(status in ('held','cancelled_billable','cancelled_free')), no_show boolean not null default false, charge_override text check(charge_override in ('charged','not_charged')), cancelled_by text check(cancelled_by in ('student','teacher')), cancelled_in_time boolean, channel text not null default 'web' check(channel in ('web','mcp')), idempotency_key uuid not null, replaces_lesson_id uuid references public.lessons(id), invoice_id uuid, created_at timestamptz not null default clock_timestamp(), unique(ledger_id,idempotency_key), constraint lesson_student_owner foreign key(student_id,ledger_id) references public.students(id,ledger_id), constraint lesson_flat_charge check(billing_mode<>'monthly_flat' or charge_override is null), constraint lesson_held_cancel check(status<>'held' or (not no_show and cancelled_by is null and cancelled_in_time is null)), constraint lesson_no_show_status check(not no_show or status<>'held'), constraint lesson_paid_rate check(billing_mode<>'per_lesson' or rate>=0));
create table public.lesson_voids(id uuid primary key default gen_random_uuid(), ledger_id uuid not null references public.ledgers(id), lesson_id uuid not null unique references public.lessons(id), reason text not null check(reason in ('undo','remove','edit','reprice')), replacement_id uuid references public.lessons(id), channel text not null default 'web' check(channel in ('web','mcp')), idempotency_key uuid not null, created_at timestamptz not null default clock_timestamp(), unique(ledger_id,idempotency_key));
create index lessons_student_date_idx on public.lessons(student_id,lesson_date desc);
create index lessons_unbilled_idx on public.lessons(ledger_id,lesson_date) where invoice_id is null;
create index lesson_voids_ledger_idx on public.lesson_voids(ledger_id);
alter table public.lessons enable row level security;
alter table public.lesson_voids enable row level security;
create policy lessons_read on public.lessons for select to authenticated using(exists(select 1 from public.ledgers l where l.id=lessons.ledger_id and l.owner_id=(select auth.uid())));
create policy lessons_insert on public.lessons for insert to authenticated with check(exists(select 1 from public.ledgers l where l.id=lessons.ledger_id and l.owner_id=(select auth.uid())));
create policy voids_read on public.lesson_voids for select to authenticated using(exists(select 1 from public.ledgers l where l.id=lesson_voids.ledger_id and l.owner_id=(select auth.uid())));
create policy voids_insert on public.lesson_voids for insert to authenticated with check(exists(select 1 from public.ledgers l where l.id=lesson_voids.ledger_id and l.owner_id=(select auth.uid())) and exists(select 1 from public.lessons x where x.id=lesson_voids.lesson_id and x.ledger_id=lesson_voids.ledger_id and x.invoice_id is null));
revoke all on public.lessons,public.lesson_voids from anon,authenticated;
grant select on public.lessons,public.lesson_voids to authenticated;

-- 20261129175101 e3_compatible_lesson_rpcs_v2_verified
-- E3 additive RPCs. Review and apply on a disposable development database only.
-- Legacy log_lesson/replace_lesson are deliberately unchanged.
-- Existing lesson_paid_rate CHECK forbids zero-priced per-lesson records.
-- E3 permits goodwill (0 EUR) while retaining the nonnegative lessons_rate_check.
alter table public.lessons drop constraint if exists lesson_paid_rate;
alter table public.lessons add constraint lesson_paid_rate
 check (billing_mode <> 'per_lesson' or rate >= 0);
-- All records are append-only except the existing replacement-link metadata.
create or replace function public.log_lesson_v2(
 p_student_id uuid, p_lesson_date date, p_status text default 'held',
 p_minutes integer default null, p_rate numeric default null,
 p_confirm_duplicate boolean default false, p_idempotency_key uuid default null,
 p_confirm_inactive boolean default false, p_channel text default 'web'
) returns jsonb language plpgsql security definer set search_path = ''
as $$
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
  if p_rate is not null and p_rate<>0 then raise exception 'Monthly flat has no per-lesson charge'; end if;
  v_rate:=0;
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
end $$;

create or replace function public.replace_lesson_v2(
 p_old_lesson_id uuid, p_lesson_date date, p_status text,
 p_minutes integer, p_rate numeric, p_confirm_duplicate boolean,
 p_idempotency_key uuid, p_confirm_inactive boolean default false
) returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
 v_old public.lessons%rowtype; v_result jsonb;
 v_void_id uuid; v_new_id uuid;
begin
 if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
 if p_idempotency_key is null then raise exception 'Idempotency key required'; end if;
 select x.* into v_old from public.lessons x
 join public.ledgers l on l.id=x.ledger_id and l.owner_id=(select auth.uid())
 where x.id=p_old_lesson_id for update of x;
 if v_old.id is null then raise exception 'Lesson not found'; end if;
 select x.id into v_new_id from public.lessons x
 where x.ledger_id=v_old.ledger_id and x.idempotency_key=p_idempotency_key;
 if v_new_id is not null then
  if exists(select 1 from public.lesson_voids z
   where z.lesson_id=p_old_lesson_id and z.replacement_id=v_new_id)
  then
   -- Replaying a replacement must match the persisted replacement payload.
   if not exists(select 1 from public.lessons x where x.id=v_new_id
      and x.lesson_date=p_lesson_date and x.status=p_status
      and x.minutes=p_minutes and x.rate=p_rate) then
    raise exception 'Idempotency key reused with different lesson';
   end if;
   return jsonb_build_object('state','saved','id',v_new_id,'replayed',true);
  end if;
  raise exception 'Idempotency key reused';
 end if;
 if v_old.invoice_id is not null then raise exception 'Invoiced lesson is locked'; end if;
 if exists(select 1 from public.lesson_voids where lesson_id=v_old.id)
 then raise exception 'Lesson already voided'; end if;
 if p_lesson_date is null then raise exception 'Invalid lesson date'; end if;
 if not coalesce(p_confirm_inactive,false) and
    (not exists(select 1 from public.student_versions v where v.student_id=v_old.student_id and v.effective_from<=p_lesson_date)
    or public.student_status_at(v_old.student_id,p_lesson_date) is distinct from 'active')
 then return jsonb_build_object('state','inactive','student_status',
   coalesce(public.student_status_at(v_old.student_id,p_lesson_date),'not_started')); end if;
 if not coalesce(p_confirm_duplicate,false) then
  select x.id into v_new_id from public.lessons x
  where x.student_id=v_old.student_id and x.lesson_date=p_lesson_date
   and x.id<>v_old.id
   and not exists(select 1 from public.lesson_voids z where z.lesson_id=x.id)
  order by x.created_at desc,x.id desc limit 1;
  if v_new_id is not null then
   return jsonb_build_object('state','duplicate','existing_id',v_new_id);
  end if;
 end if;
 -- The transaction rolls back the void if logging fails.
 insert into public.lesson_voids(ledger_id,lesson_id,reason,idempotency_key,channel)
 values(v_old.ledger_id,v_old.id,'edit',gen_random_uuid(),'web')
 returning id into v_void_id;
 v_result:=public.log_lesson_v2(v_old.student_id,p_lesson_date,p_status,p_minutes,p_rate,
   p_confirm_duplicate,p_idempotency_key,p_confirm_inactive,'web');
 if v_result->>'state'<>'saved' then raise exception 'Lesson cannot be replaced: %',v_result; end if;
 v_new_id:=(v_result->>'id')::uuid;
 update public.lesson_voids set replacement_id=v_new_id where id=v_void_id;
 update public.lessons set replaces_lesson_id=v_old.id where id=v_new_id;
 return v_result;
end $$;

revoke all on function public.log_lesson_v2(uuid,date,text,integer,numeric,boolean,uuid,boolean,text) from public,anon;
revoke all on function public.replace_lesson_v2(uuid,date,text,integer,numeric,boolean,uuid,boolean) from public,anon;
grant execute on function public.log_lesson_v2(uuid,date,text,integer,numeric,boolean,uuid,boolean,text) to authenticated;
grant execute on function public.replace_lesson_v2(uuid,date,text,integer,numeric,boolean,uuid,boolean) to authenticated;


-- 20261129175103 e4_invoice_foundation

create table public.invoice_counters (
 ledger_id uuid not null references public.ledgers(id),
 invoice_year integer not null check(invoice_year between 2000 and 9999),
 last_number integer not null default 0 check(last_number between 0 and 9999),
 primary key(ledger_id,invoice_year)
);
create table public.invoices (
 id uuid primary key default gen_random_uuid(),
 ledger_id uuid not null references public.ledgers(id),
 student_id uuid not null,
 invoice_year integer not null check(invoice_year between 2000 and 9999),
 invoice_sequence integer not null check(invoice_sequence between 1 and 9999),
 invoice_number text not null,
 kind text not null check(kind in ('standard','cancellation')),
 original_invoice_id uuid references public.invoices(id),
 billing_month date not null check(extract(day from billing_month)=1),
 issued_on date not null,
 due_on date not null,
 currency text not null default 'EUR' check(currency='EUR'),
 vat_mode text not null check(vat_mode in ('small_business','exempt_teaching','regular_19')),
 net_amount numeric(14,2) not null,
 vat_amount numeric(14,2) not null,
 gross_amount numeric(14,2) not null,
 snapshot jsonb not null check(jsonb_typeof(snapshot)='object'),
 idempotency_key uuid not null,
 created_at timestamptz not null default now(),
 constraint invoice_student_ledger_fk foreign key(student_id,ledger_id) references public.students(id,ledger_id),
 constraint invoice_kind_original check ((kind='standard' and original_invoice_id is null) or (kind='cancellation' and original_invoice_id is not null)),
 constraint invoice_amount_sum check(net_amount+vat_amount=gross_amount),
 unique(ledger_id,invoice_year,invoice_sequence),
 unique(ledger_id,invoice_number),
 unique(ledger_id,idempotency_key),
 unique(original_invoice_id),
 unique(id,ledger_id)
);
create table public.invoice_lines (
 id uuid primary key default gen_random_uuid(),
 invoice_id uuid not null,
 ledger_id uuid not null,
 line_number integer not null check(line_number>0),
 description text not null,
 lesson_date date,
 billing_month date,
 quantity numeric(12,2) not null default 1,
 unit_gross numeric(14,2) not null,
 gross_amount numeric(14,2) not null,
 net_amount numeric(14,2) not null,
 vat_amount numeric(14,2) not null,
 lesson_id uuid references public.lessons(id),
 foreign key(invoice_id,ledger_id) references public.invoices(id,ledger_id),
 unique(invoice_id,line_number)
);
create table public.invoice_lessons (
 invoice_id uuid not null,
 ledger_id uuid not null,
 lesson_id uuid not null references public.lessons(id),
 primary key(invoice_id,lesson_id),
 foreign key(invoice_id,ledger_id) references public.invoices(id,ledger_id)
);
create index invoices_by_student_month on public.invoices(ledger_id,student_id,billing_month);
create index invoice_lessons_by_lesson on public.invoice_lessons(lesson_id);
create unique index invoice_flat_month_unique on public.invoice_lines(invoice_id,billing_month) where billing_month is not null and lesson_id is null;
alter table public.invoice_counters enable row level security;
alter table public.invoices enable row level security;
alter table public.invoice_lines enable row level security;
alter table public.invoice_lessons enable row level security;
create policy invoice_read on public.invoices for select to authenticated using (exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
create policy invoice_line_read on public.invoice_lines for select to authenticated using (exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
create policy invoice_lesson_read on public.invoice_lessons for select to authenticated using (exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=(select auth.uid())));
revoke all on public.invoice_counters from anon,authenticated;
revoke all on public.invoices,public.invoice_lines,public.invoice_lessons from anon;
grant select on public.invoices,public.invoice_lines,public.invoice_lessons to authenticated;


-- 20261129175105 e4_invoice_preview
-- E4 preview: read-only, computed from existing E1-E3 data.
-- No issued invoice is created or mutated by this function.
create or replace function public.get_invoice_preview(
  p_student_id uuid,
  p_billing_month date
) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_ledger uuid;
  v_student public.student_versions%rowtype;
  v_settings public.billing_settings_versions%rowtype;
  v_lines jsonb := '[]'::jsonb;
  v_excluded jsonb := '[]'::jsonb;
  v_errors jsonb := '[]'::jsonb;
  v_gross numeric(14,2) := 0;
  v_net numeric(14,2);
  v_vat numeric(14,2);
  v_month_end date;
  v_issued_on date := current_date;
  v_lesson record;
  v_billable boolean;
  v_has_flat boolean := false;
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
    if nullif(btrim(v_student.payer_name),'') is null then
      v_errors := v_errors || '["payer_name_missing"]'::jsonb;
    end if;
    if v_student.payer_address is null
       or nullif(btrim(v_student.payer_address->>'street'),'') is null
       or nullif(btrim(v_student.payer_address->>'postcode'),'') is null
       or nullif(btrim(v_student.payer_address->>'city'),'') is null then
      v_errors := v_errors || '["payer_address_missing"]'::jsonb;
    end if;
  end if;

  if v_student.id is not null and v_student.billing_mode='monthly_flat' then
    -- The monthly fee is billed for the whole month; a fully paused month is excluded.
    -- A cancelled original does not prevent ordinary re-invoicing.
    v_has_flat := not exists (
      select 1 from public.invoice_lines il
      join public.invoices i on i.id=il.invoice_id
      where i.ledger_id=v_ledger and i.student_id=p_student_id
        and i.kind='standard'
        and il.billing_month=p_billing_month
        and not exists (select 1 from public.invoices c
                        where c.original_invoice_id=i.id and c.kind='cancellation')
    ) and public.student_status_at(p_student_id,p_billing_month)='active';
    if v_has_flat and coalesce(v_student.monthly_fee,0)>0 then
      v_gross := round(v_student.monthly_fee,2);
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
        and x.lesson_date>=p_billing_month and x.lesson_date<v_month_end
        and not exists(select 1 from public.lesson_voids z where z.lesson_id=x.id)
        and (x.invoice_id is null or exists(
          select 1 from public.invoices c
          where c.kind='cancellation' and c.original_invoice_id=x.invoice_id))
      order by x.lesson_date,x.created_at,x.id
  loop
    v_billable := v_lesson.billing_mode='per_lesson'
      and v_lesson.status in ('held','cancelled_billable')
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
  if p_billing_month>=date_trunc('month',v_issued_on)::date then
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
      'name',v_student.payer_name,'address',v_student.payer_address,
      'email',v_student.payer_email) end,
    'vat_mode',v_settings.vat_mode,'lines',v_lines,
    'excluded_lessons',v_excluded,
    'net_amount',to_char(v_net,'FM999999999990.00'),
    'vat_amount',to_char(v_vat,'FM999999999990.00'),
    'gross_amount',to_char(v_gross,'FM999999999990.00'),
    'validation_errors',v_errors,'warnings','[]'::jsonb);
end;
$$;
revoke all on function public.get_invoice_preview(uuid,date) from public,anon;
grant execute on function public.get_invoice_preview(uuid,date) to authenticated;


-- 20261129175107 allow_non_billing_student_version_changes_midmonth
create or replace function public.enforce_monthly_student_version_date()
returns trigger
language plpgsql
set search_path to ''
as $function$
declare
 v_previous public.student_versions%rowtype;
 v_old_amount numeric;
 v_new_amount numeric;
begin
 select * into v_previous from public.student_versions v
 where v.student_id=new.student_id and v.effective_from<=new.effective_from
 order by v.effective_from desc,v.created_at desc,v.id desc limit 1;
 if v_previous.id is not null
    and (new.billing_mode='monthly_flat' or v_previous.billing_mode='monthly_flat')
    and extract(day from new.effective_from)<>1 then
   v_old_amount:=case when v_previous.billing_mode='monthly_flat' then v_previous.monthly_fee else v_previous.rate end;
   v_new_amount:=case when new.billing_mode='monthly_flat' then new.monthly_fee else new.rate end;
   if new.billing_mode is distinct from v_previous.billing_mode
      or v_new_amount is distinct from v_old_amount then
     raise exception 'Monthly billing changes must start on the first day of a month';
   end if;
 end if;
 return new;
end $function$;

-- 20261129175109 e13_invoice_numbering
create or replace function public.get_invoice_numbering()
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 l uuid; d date := (now() at time zone 'Europe/Berlin')::date;
 y integer := extract(year from d)::integer; n integer; prefix text; locked boolean;
begin
 if auth.uid() is null then raise exception 'unauthenticated'; end if;
 select id into l from public.ledgers where owner_id=auth.uid();
 if l is null then raise exception 'not_found'; end if;
 select coalesce((select last_number from public.invoice_counters where ledger_id=l and invoice_year=y),0)+1,
 exists(select 1 from public.invoices where ledger_id=l)
 into n,locked;
 select coalesce(nullif(btrim(s.invoice_prefix),''),'') into prefix
 from public.billing_settings_versions s where s.ledger_id=l and s.effective_from<=d
 order by s.effective_from desc,s.created_at desc limit 1;
 prefix:=coalesce(prefix,'');
 return jsonb_build_object('year',y,'next_number',case when n<=9999 then n end,
 'next_invoice_number',case when n<=9999 then
 (case when position('YYYY' in prefix)>0 then replace(prefix,'YYYY',y::text) else prefix||y::text end)||'-'||lpad(n::text,4,'0') end,
 'editable',not locked,'exhausted',n>9999);
end $$;
create or replace function public.set_invoice_numbering(p_next_number integer,p_expected_year integer default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare l uuid; y integer:=extract(year from (now() at time zone 'Europe/Berlin')::date)::integer;
begin
 if auth.uid() is null then raise exception 'unauthenticated'; end if;
 if p_next_number is null or p_next_number not between 1 and 9999 then raise exception 'invalid_next_number'; end if;
 select id into l from public.ledgers where owner_id=auth.uid() for update;
 if l is null then raise exception 'not_found'; end if;
 if p_expected_year is not null and p_expected_year<>y then raise exception 'invoice_year_changed'; end if;
 if exists(select 1 from public.invoices where ledger_id=l) then raise exception 'invoice_numbering_locked'; end if;
 insert into public.invoice_counters(ledger_id,invoice_year,last_number) values(l,y,p_next_number-1)
 on conflict(ledger_id,invoice_year) do update set last_number=excluded.last_number;
 return public.get_invoice_numbering();
end $$;
revoke all on function public.get_invoice_numbering() from public,anon,authenticated;
revoke all on function public.set_invoice_numbering(integer,integer) from public,anon,authenticated;
grant execute on function public.get_invoice_numbering() to authenticated;
grant execute on function public.set_invoice_numbering(integer,integer) to authenticated;

-- 20261129175110 e4_dynamic_invoice_allocation
create or replace function public.invoice_allocation_month(p_service_month date,p_current_month date,p_has_valid_invoice boolean) returns date language sql immutable strict set search_path='' as $$ select case when p_has_valid_invoice then p_current_month else p_service_month end $$;
revoke all on function public.invoice_allocation_month(date,date,boolean) from public,anon,authenticated;
grant execute on function public.invoice_allocation_month(date,date,boolean) to authenticated;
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
  if v_student.id is null and exists (select 1 from public.lessons x where x.student_id=p_student_id and x.lesson_date>=p_billing_month and x.lesson_date<v_month_end and x.billing_mode='per_lesson') then
    select * into v_student from public.student_details_at(p_student_id,v_issued_on);
    if v_student.billing_mode='monthly_flat' then v_student.billing_mode:='per_lesson'; end if;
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

  if v_student.id is not null and v_student.billing_mode='monthly_flat' then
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
    ) and exists (
      select 1 from generate_series(p_billing_month,v_month_end-1,'1 day'::interval) d
      where public.student_status_at(p_student_id,d::date)='active'
    );
    if v_has_flat and coalesce(v_student.monthly_fee,0)>0 then
      v_gross := round(v_student.monthly_fee,2);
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
        and public.invoice_allocation_month(date_trunc('month',x.lesson_date)::date,date_trunc('month',v_issued_on)::date, x.billing_mode='per_lesson' and exists(select 1 from public.invoices i where i.ledger_id=v_ledger and i.student_id=p_student_id and i.billing_month=date_trunc('month',x.lesson_date)::date and i.kind='standard' and not exists(select 1 from public.invoices c where c.original_invoice_id=i.id and c.kind='cancellation')))=p_billing_month
        and not exists(select 1 from public.lesson_voids z where z.lesson_id=x.id)
        and (x.invoice_id is null or exists(
          select 1 from public.invoices c
          where c.kind='cancellation' and c.original_invoice_id=x.invoice_id))
      order by x.lesson_date,x.created_at,x.id
  loop
    v_billable := v_lesson.billing_mode='per_lesson'
      and v_lesson.status in ('held','cancelled_billable')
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
     'status',case when exists(select 1 from public.invoices c
        where c.original_invoice_id=i.id) then 'cancelled' else 'issued' end)
      order by i.issued_on,i.invoice_sequence),'[]'::jsonb)
   into v_issued from public.invoices i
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
CREATE OR REPLACE FUNCTION public.issue_invoice(p_student_id uuid, p_billing_month date, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ledger uuid;
  v_preview jsonb;
  v_existing public.invoices%rowtype;
  v_invoice uuid;
  v_seq integer;
  v_year integer := extract(year from (now() at time zone 'Europe/Berlin')::date)::integer;
  v_prefix text;
  v_number text;
  v_line jsonb;
  v_line_no integer := 0;
  v_line_gross numeric(14,2);
  v_line_net numeric(14,2);
  v_line_vat numeric(14,2);
  v_net_remaining numeric(14,2);
  v_gross numeric(14,2);
  v_vat numeric(14,2);
  v_lesson uuid;
begin
  if (select auth.uid()) is null then raise exception 'unauthenticated'; end if;
  if p_student_id is null or p_billing_month is null
    or extract(day from p_billing_month)<>1
    or p_idempotency_key is null then raise exception 'invalid_arguments'; end if;
  select s.ledger_id into v_ledger
    from public.students s join public.ledgers l on l.id=s.ledger_id
    where s.id=p_student_id and l.owner_id=(select auth.uid());
  if v_ledger is null then raise exception 'not_found'; end if;

  -- Serialize issuance and cancellation for the same ledger, and make replay
  -- checks deterministic under concurrent calls.
  perform 1 from public.ledgers where id=v_ledger for update;
  select * into v_existing from public.invoices
    where ledger_id=v_ledger and idempotency_key=p_idempotency_key;
  if found then
    if v_existing.kind='standard' and v_existing.student_id=p_student_id
       and v_existing.billing_month=p_billing_month then
      return jsonb_build_object('status','issued','invoice_id',v_existing.id,
        'invoice_number',v_existing.invoice_number,'replayed',true);
    end if;
    raise exception 'idempotency_conflict';
  end if;

  -- Lock the candidate lessons before generating the final preview.
  perform 1 from public.lessons x
    where x.ledger_id=v_ledger and x.student_id=p_student_id
      and x.lesson_date<=(now() at time zone 'Europe/Berlin')::date
    order by x.id for update;

  v_preview:=public.get_invoice_preview(p_student_id,p_billing_month);
  if jsonb_array_length(v_preview->'validation_errors')>0 then
    raise exception 'invoice_not_ready: %',v_preview->'validation_errors';
  end if;
  v_gross:=(v_preview->>'gross_amount')::numeric(14,2);
  v_net_remaining:=(v_preview->>'net_amount')::numeric(14,2);
  v_vat:=(v_preview->>'vat_amount')::numeric(14,2);

  select coalesce(nullif(btrim(s.invoice_prefix),''),'')
    into v_prefix
    from public.billing_settings_versions s
    where s.ledger_id=v_ledger and s.effective_from<=(now() at time zone 'Europe/Berlin')::date
    order by s.effective_from desc,s.created_at desc limit 1;

  insert into public.invoice_counters(ledger_id,invoice_year,last_number)
    values(v_ledger,v_year,1)
    on conflict(ledger_id,invoice_year)
    do update set last_number=public.invoice_counters.last_number+1
    returning last_number into v_seq;
  v_number:=(case when position('YYYY' in v_prefix)>0
    then replace(v_prefix,'YYYY',v_year::text)
    else v_prefix||v_year::text end)||'-'||lpad(v_seq::text,4,'0');
  insert into public.invoices(
    ledger_id,student_id,invoice_year,invoice_sequence,invoice_number,
    kind,billing_month,issued_on,due_on,vat_mode,
    net_amount,vat_amount,gross_amount,snapshot,idempotency_key
  ) values(
    v_ledger,p_student_id,v_year,v_seq,v_number,'standard',p_billing_month,
    (now() at time zone 'Europe/Berlin')::date,(v_preview->>'due_date')::date,v_preview->>'vat_mode',
    v_net_remaining,v_vat,v_gross,
    v_preview||jsonb_build_object('invoice_number',v_number,'kind','standard'),
    p_idempotency_key
  ) returning id into v_invoice;

  for v_line in select value from jsonb_array_elements(v_preview->'lines')
  loop
    v_line_no:=v_line_no+1;
    v_line_gross:=(v_line->>'gross_amount')::numeric(14,2);
    if v_line_no=jsonb_array_length(v_preview->'lines') then
      v_line_net:=v_net_remaining;
    elsif v_preview->>'vat_mode'='regular_19' then
      v_line_net:=round(v_line_gross/1.19,2);
    else
      v_line_net:=v_line_gross;
    end if;
    v_line_vat:=v_line_gross-v_line_net;
    v_net_remaining:=v_net_remaining-v_line_net;
    v_lesson:=nullif(v_line->>'lesson_id','')::uuid;
    insert into public.invoice_lines(
      invoice_id,ledger_id,line_number,description,lesson_date,billing_month,
      quantity,unit_gross,gross_amount,net_amount,vat_amount,lesson_id
    ) values(
      v_invoice,v_ledger,v_line_no,v_line->>'description',
      nullif(v_line->>'lesson_date','')::date,
      nullif(v_line->>'billing_month','')::date,
      1,v_line_gross,v_line_gross,v_line_net,v_line_vat,v_lesson
    );
    if v_lesson is not null then
      update public.lessons set invoice_id=v_invoice
        where id=v_lesson and ledger_id=v_ledger and
          (invoice_id is null or exists(select 1 from public.invoices c
            where c.kind='cancellation' and c.original_invoice_id=public.lessons.invoice_id));
      if not found then raise exception 'lesson_already_billed'; end if;
      insert into public.invoice_lessons(invoice_id,ledger_id,lesson_id)
        values(v_invoice,v_ledger,v_lesson);
    end if;
  end loop;
  return jsonb_build_object('status','issued','invoice_id',v_invoice,
    'invoice_number',v_number,'replayed',false);
end;
$function$
;
do $$ begin
if public.invoice_allocation_month(date '2026-10-01',date '2026-12-01',false) <> date '2026-10-01' then raise exception 'original month'; end if;
if public.invoice_allocation_month(date '2026-10-01',date '2026-12-01',true) <> date '2026-12-01' then raise exception 'supplement'; end if;
if public.invoice_allocation_month(date '2026-10-01',date '2027-01-01',true) <> date '2027-01-01' then raise exception 'rollover'; end if;
end $$;

-- 20261129175116 issue_163_proration_and_lesson_prices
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

-- 20261129175132 dev_reconstructed_reprice_batches
create table public.lesson_reprice_batches(id uuid primary key default gen_random_uuid(),ledger_id uuid not null references public.ledgers(id),student_id uuid not null,idempotency_key uuid not null,version_id uuid not null,replaced_count integer not null,created_at timestamptz not null default clock_timestamp(),unique(ledger_id,idempotency_key),foreign key(student_id,ledger_id) references public.students(id,ledger_id)); alter table public.lesson_reprice_batches enable row level security; create policy lesson_reprice_batches_read on public.lesson_reprice_batches for select to authenticated using(exists(select 1 from public.ledgers l where l.id=lesson_reprice_batches.ledger_id and l.owner_id=(select auth.uid()))); revoke all on public.lesson_reprice_batches from anon,authenticated; grant select on public.lesson_reprice_batches to authenticated;

-- 20261129175139 issue_163_effective_dates_and_immutable_prices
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

-- 20261129175142 issue_163_legacy_lesson_prices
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


-- 20261129175144 issue_163_preserve_future_billing_mode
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
billing_mode=case when p_changes ? 'billing_mode' then v_mode else billing_mode end,
rate=case when p_changes ? 'billing_mode' then case when v_mode='per_lesson' then v_price end when p_changes ? 'price' and billing_mode=v_mode and v_mode='per_lesson' then v_price else rate end,
monthly_fee=case when p_changes ? 'billing_mode' then case when v_mode='monthly_flat' then v_price end when p_changes ? 'price' and billing_mode=v_mode and v_mode='monthly_flat' then v_price else monthly_fee end where student_id=p_student_id and effective_from>p_effective_from;
 return v_id;
end $function$


-- 20261129175145 issue_163_invoice_period_description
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
  v_flat_description text;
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
      with daily as (
        select p_billing_month+d as day, v.monthly_fee,
          case when v.id is null then 'Vor Vertragsbeginn'
               when public.student_status_at(p_student_id,p_billing_month+d)<>'active' then 'Inaktiv'
               when v.billing_mode='monthly_flat' then 'Monatspauschale'
               else 'Einzelabrechnung' end as kind
        from generate_series(0,v_month_end-p_billing_month-1) d
        left join lateral public.student_details_at(p_student_id,p_billing_month+d) v on true
      ), normalized as (
        select day,kind,case when kind='Monatspauschale' then monthly_fee end as fee from daily
      ), grouped as (
        select *, day-(row_number() over(partition by kind,fee order by day))::integer as grp from normalized
      ), periods as (
        select min(day) as first_day,max(day) as last_day,count(*) as days,kind,fee from grouped group by kind,fee,grp
      )
      select 'Monatspauschale ' || to_char(p_billing_month,'MM.YYYY') || ': ' ||
        string_agg(to_char(first_day,'DD.MM.') || ' bis ' || to_char(last_day,'DD.MM.') || ' (' || days || ' von ' || (v_month_end-p_billing_month) || ' Tagen, ' ||
        case when kind='Monatspauschale' then to_char(fee,'FM999999990.00') || ' EUR/Monat' else kind end || ')','; ' order by first_day)
      into v_flat_description from periods;
      v_gross := v_flat_amount;
      v_lines := jsonb_build_array(jsonb_build_object(
        'lesson_id',null,'billing_month',p_billing_month,
        'description',v_flat_description,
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


-- 20261129175147 issue_163_separate_invoice_period_lines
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
      with daily as (
        select p_billing_month+d as day,v.monthly_fee as fee
        from generate_series(0,v_month_end-p_billing_month-1) d
        cross join lateral public.student_details_at(p_student_id,p_billing_month+d) v
        where v.billing_mode='monthly_flat' and public.student_status_at(p_student_id,p_billing_month+d)='active'
      ), grouped as (
        select *,day-(row_number() over(partition by fee order by day))::integer as grp from daily
      ), periods as (
        select min(day) first_day,max(day) last_day,count(*) days,fee,
          count(*)*fee/(v_month_end-p_billing_month) as amount
        from grouped group by fee,grp
      ), cumulative as (
        select *,sum(amount) over(order by first_day) as running from periods
      )
      select jsonb_agg(jsonb_build_object('lesson_id',null,'billing_month',p_billing_month,
        'description','Monatspauschale '||to_char(first_day,'DD.MM.YYYY')||' bis '||to_char(last_day,'DD.MM.YYYY')||
          ' ('||days||' von '||(v_month_end-p_billing_month)||' Tagen, '||to_char(fee,'FM999999990.00')||' EUR/Monat)',
        'gross_amount',to_char(round(running,2)-round(running-amount,2),'FM999999999990.00'))
        order by first_day) into v_lines from cumulative;
      v_gross := v_flat_amount;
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


-- 20261129175149 issue_163_allow_multiple_flat_periods
drop index public.invoice_flat_month_unique; create index invoice_flat_month_lookup on public.invoice_lines(invoice_id,billing_month) where billing_month is not null and lesson_id is null;

-- 20261129175151 issue_163_compact_full_month_description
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
      with daily as (
        select p_billing_month+d as day,v.monthly_fee as fee
        from generate_series(0,v_month_end-p_billing_month-1) d
        cross join lateral public.student_details_at(p_student_id,p_billing_month+d) v
        where v.billing_mode='monthly_flat' and public.student_status_at(p_student_id,p_billing_month+d)='active'
      ), grouped as (
        select *,day-(row_number() over(partition by fee order by day))::integer as grp from daily
      ), periods as (
        select min(day) first_day,max(day) last_day,count(*) days,fee,
          count(*)*fee/(v_month_end-p_billing_month) as amount
        from grouped group by fee,grp
      ), cumulative as (
        select *,sum(amount) over(order by first_day) as running from periods
      )
      select jsonb_agg(jsonb_build_object('lesson_id',null,'billing_month',p_billing_month,
        'description',case when days=v_month_end-p_billing_month then 'Monatspauschale '||to_char(p_billing_month,'MM.YYYY') else 'Monatspauschale '||to_char(first_day,'DD.MM.YYYY')||' bis '||to_char(last_day,'DD.MM.YYYY')||
          ' ('||days||' von '||(v_month_end-p_billing_month)||' Tagen, '||to_char(fee,'FM999999990.00')||' EUR/Monat)' end,
        'gross_amount',to_char(round(running,2)-round(running-amount,2),'FM999999999990.00'))
        order by first_day) into v_lines from cumulative;
      v_gross := v_flat_amount;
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


-- 20261129175152 issue_164_historical_invoice_storage
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values ('historical-invoices','historical-invoices',false,10485760,array['application/pdf']);
create policy historical_invoice_read on storage.objects for select to authenticated using(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text);
create policy historical_invoice_insert on storage.objects for insert to authenticated with check(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text and name ~ '^[^/]+/[0-9]{4}-[0-9]{4}\.pdf$');
create policy historical_invoice_update on storage.objects for update to authenticated using(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text) with check(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text and name ~ '^[^/]+/[0-9]{4}-[0-9]{4}\.pdf$');
create policy historical_invoice_delete on storage.objects for delete to authenticated using(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text);
create policy invoice_counter_owner_read on public.invoice_counters for select to authenticated using(exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=auth.uid()));
alter table public.invoice_counters enable row level security;
grant select on public.invoice_counters to authenticated;

-- 20261129175154 issue_164_historical_invoice_details
create table public.historical_invoice_details (
 owner_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
 number text not null check(number ~ '^[0-9]{4}-[0-9]{4}$'),
 recipient text, student text, invoice_date date, service_period text, amount numeric(12,2), due_date date,
 primary key(owner_id,number)
);
alter table public.historical_invoice_details enable row level security;
create policy historical_details_owner on public.historical_invoice_details for all to authenticated using(owner_id=auth.uid()) with check(owner_id=auth.uid());
grant select,insert,update,delete on public.historical_invoice_details to authenticated;

-- 20261129175156 optional_onboarding_address
alter table public.billing_settings_versions alter column teacher_address set default '{}'::jsonb;
CREATE OR REPLACE FUNCTION public.validate_new_billing_settings()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare prior_vat text;
begin
 if new.effective_from < current_date then
  raise exception 'Billing settings cannot be backdated';
 end if;
 new.teacher_address := coalesce(new.teacher_address, '{}'::jsonb);
 if new.vat_mode = 'regular_19' and new.payment_days < 1 then
  raise exception 'Invalid payment terms';
 end if;
 select s.vat_mode into prior_vat from public.billing_settings_versions s
 where s.ledger_id = new.ledger_id and s.effective_from <= new.effective_from
 order by s.effective_from desc,s.created_at desc limit 1;
 return new;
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
    if exists (select 1 from unnest(array['street','postcode','city','country']) as k where nullif(btrim(v_settings.teacher_address->>k),'') is null) then
      v_errors := v_errors || '["teacher_address_missing"]'::jsonb;
    end if;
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
      with daily as (
        select p_billing_month+d as day,v.monthly_fee as fee
        from generate_series(0,v_month_end-p_billing_month-1) d
        cross join lateral public.student_details_at(p_student_id,p_billing_month+d) v
        where v.billing_mode='monthly_flat' and public.student_status_at(p_student_id,p_billing_month+d)='active'
      ), grouped as (
        select *,day-(row_number() over(partition by fee order by day))::integer as grp from daily
      ), periods as (
        select min(day) first_day,max(day) last_day,count(*) days,fee,
          count(*)*fee/(v_month_end-p_billing_month) as amount
        from grouped group by fee,grp
      ), cumulative as (
        select *,sum(amount) over(order by first_day) as running from periods
      )
      select jsonb_agg(jsonb_build_object('lesson_id',null,'billing_month',p_billing_month,
        'description',case when days=v_month_end-p_billing_month then 'Monatspauschale '||to_char(p_billing_month,'MM.YYYY') else 'Monatspauschale '||to_char(first_day,'DD.MM.YYYY')||' bis '||to_char(last_day,'DD.MM.YYYY')||
          ' ('||days||' von '||(v_month_end-p_billing_month)||' Tagen, '||to_char(fee,'FM999999990.00')||' EUR/Monat)' end,
        'gross_amount',to_char(round(running,2)-round(running-amount,2),'FM999999999990.00'))
        order by first_day) into v_lines from cumulative;
      v_gross := v_flat_amount;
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

-- 20261129175158 allow_blank_onboarding_address_constraint
alter table public.billing_settings_versions drop constraint german_address_complete;
alter table public.billing_settings_versions add constraint german_address_complete check (
 (nullif(btrim(coalesce(teacher_address->>'street','')),'') is null
 and nullif(btrim(coalesce(teacher_address->>'postcode','')),'') is null
 and nullif(btrim(coalesce(teacher_address->>'city','')),'') is null)
 or
 (length(btrim(coalesce(teacher_address->>'street',''))) > 0
 and coalesce(teacher_address->>'postcode','') ~ '^[0-9]{5}$'
 and length(btrim(coalesce(teacher_address->>'city',''))) > 0)
);

-- 20261129175200 issue_165_unique_student_names
create or replace function public.normalized_student_name(p_name text) returns text language sql immutable strict set search_path='' as $$ select lower(btrim(regexp_replace(normalize(p_name,NFC),'[[:space:]   -   　﻿]+',' ','g'))) $$;
create or replace function public.guard_student_name() returns trigger language plpgsql security definer set search_path='' as $$
declare k text; prior text; until_date date; owner uuid;
begin
 select owner_id into owner from public.ledgers where id=new.ledger_id;
 perform pg_advisory_xact_lock(hashtextextended(owner::text,165));
 k:=public.normalized_student_name(new.student_name);
 if tg_op='UPDATE' and new.student_id=old.student_id and new.ledger_id=old.ledger_id and new.effective_from=old.effective_from and k=public.normalized_student_name(old.student_name) then return new; end if;
 select public.normalized_student_name(v.student_name) into prior from public.student_versions v where v.student_id=new.student_id and v.effective_from<=new.effective_from order by v.effective_from desc,v.created_at desc,v.id desc limit 1;
 if tg_op='INSERT' and prior=k then return new; end if;
 select min(v.effective_from) into until_date from public.student_versions v where v.student_id=new.student_id and v.effective_from>new.effective_from;
 if exists (
 with versions as (select distinct on (v.student_id,v.effective_from) v.student_id,v.effective_from,v.student_name from public.student_versions v join public.ledgers l on l.id=v.ledger_id where l.owner_id=owner and v.student_id<>new.student_id order by v.student_id,v.effective_from,v.created_at desc,v.id desc),
 periods as (select *,lead(effective_from) over(partition by student_id order by effective_from) as ends from versions)
 select 1 from periods where public.normalized_student_name(student_name)=k and daterange(effective_from,ends,'[)') && daterange(new.effective_from,until_date,'[)')
 ) then raise exception using errcode='23505',message='student_name_duplicate'; end if;
 return new;
end $$;
revoke all on function public.guard_student_name() from public,anon,authenticated;
create trigger guard_student_name before insert or update of student_name,effective_from,student_id,ledger_id on public.student_versions for each row execute function public.guard_student_name();

-- 20261129175201 e5_invoice_payments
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

-- 20261129175249 dev_restore_cancel_invoice
CREATE OR REPLACE FUNCTION public.cancel_invoice(p_invoice_id uuid, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.invoices%rowtype; v_replay public.invoices%rowtype;
 v_id uuid; v_seq integer; v_number text; v_prefix text; v_year integer:=extract(year from (now() at time zone 'Europe/Berlin')::date)::integer;
begin
 if (select auth.uid()) is null then raise exception 'unauthenticated'; end if;
 if p_invoice_id is null or p_idempotency_key is null then raise exception 'invalid_arguments'; end if;
 select i.* into v from public.invoices i join public.ledgers l on l.id=i.ledger_id
 where i.id=p_invoice_id and l.owner_id=(select auth.uid());
 if not found then raise exception 'not_found'; end if;
 if v.kind<>'standard' then raise exception 'not_cancellable'; end if;
 perform 1 from public.ledgers where id=v.ledger_id for update;
 select * into v_replay from public.invoices
 where ledger_id=v.ledger_id and idempotency_key=p_idempotency_key;
 if found then
   if v_replay.kind='cancellation' and v_replay.original_invoice_id=v.id then
     return jsonb_build_object('status','cancelled','invoice_id',v_replay.id,
       'invoice_number',v_replay.invoice_number,'replayed',true);
   end if;
   raise exception 'idempotency_conflict';
 end if;
 if exists(select 1 from public.invoices where original_invoice_id=v.id) then
   raise exception 'already_cancelled';
 end if;
 select coalesce(nullif(btrim(s.invoice_prefix),''),'') into v_prefix
 from public.billing_settings_versions s
 where s.ledger_id=v.ledger_id and s.effective_from<=(now() at time zone 'Europe/Berlin')::date
 order by s.effective_from desc,s.created_at desc limit 1;
 insert into public.invoice_counters(ledger_id,invoice_year,last_number)
 values(v.ledger_id,v_year,1)
 on conflict(ledger_id,invoice_year)
 do update set last_number=public.invoice_counters.last_number+1
 returning last_number into v_seq;
 v_number:=(case when position('YYYY' in v_prefix)>0
    then replace(v_prefix,'YYYY',v_year::text)
    else v_prefix||v_year::text end)||'-'||lpad(v_seq::text,4,'0');
 insert into public.invoices(
 ledger_id,student_id,invoice_year,invoice_sequence,invoice_number,kind,
 original_invoice_id,billing_month,issued_on,due_on,vat_mode,
 net_amount,vat_amount,gross_amount,snapshot,idempotency_key)
 values(v.ledger_id,v.student_id,v_year,v_seq,v_number,'cancellation',
 v.id,v.billing_month,(now() at time zone 'Europe/Berlin')::date,(now() at time zone 'Europe/Berlin')::date,v.vat_mode,
 -v.net_amount,-v.vat_amount,-v.gross_amount,
 v.snapshot||jsonb_build_object('kind','cancellation','invoice_number',v_number,
   'original_invoice_id',v.id,'original_invoice_number',v.invoice_number,
   'invoice_date',(now() at time zone 'Europe/Berlin')::date,'due_date',(now() at time zone 'Europe/Berlin')::date,
   'net_amount',to_char(-v.net_amount,'FM999999999990.00'),
   'vat_amount',to_char(-v.vat_amount,'FM999999999990.00'),
   'gross_amount',to_char(-v.gross_amount,'FM999999999990.00'),
   'lines',(select coalesce(jsonb_agg(
     x.value||jsonb_build_object(
       'description','Storno: '||(x.value->>'description'),
       'gross_amount',to_char(-(x.value->>'gross_amount')::numeric,'FM999999999990.00'))
     order by x.ordinality),'[]'::jsonb)
     from jsonb_array_elements(v.snapshot->'lines') with ordinality as x(value,ordinality))),
 p_idempotency_key) returning id into v_id;
 insert into public.invoice_lines(
 invoice_id,ledger_id,line_number,description,lesson_date,billing_month,
 quantity,unit_gross,gross_amount,net_amount,vat_amount,lesson_id)
 select v_id,ledger_id,line_number,'Storno: '||description,lesson_date,billing_month,
 -quantity,unit_gross,-gross_amount,-net_amount,-vat_amount,lesson_id
 from public.invoice_lines where invoice_id=v.id;
 update public.lessons set invoice_id=null where invoice_id=v.id and ledger_id=v.ledger_id;
 return jsonb_build_object('status','cancelled','invoice_id',v_id,
 'invoice_number',v_number,'replayed',false);
end;
$function$
;
revoke all on function public.cancel_invoice(p_invoice_id uuid, p_idempotency_key uuid) from public,anon,authenticated;
grant execute on function public.cancel_invoice(p_invoice_id uuid, p_idempotency_key uuid) to authenticated;

-- 20261129175251 dev_restore_issue_invoices
CREATE OR REPLACE FUNCTION public.issue_invoices(p_selections jsonb, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_item jsonb;
  v_results jsonb:='[]'::jsonb;
  v_student uuid;
  v_month date;
  v_key uuid;
  v_result jsonb;
  v_count integer;
begin
  if (select auth.uid()) is null then raise exception 'unauthenticated'; end if;
  if p_idempotency_key is null or jsonb_typeof(p_selections)<>'array'
    then raise exception 'invalid_arguments'; end if;
  v_count:=jsonb_array_length(p_selections);
  if v_count<1 or v_count>30 then raise exception 'invalid_batch_size'; end if;
  for v_item in select value from jsonb_array_elements(p_selections)
  loop
    begin
      v_student:=(v_item->>'student_id')::uuid;
      v_month:=(v_item->>'billing_month')::date;
      -- Convert deterministic MD5 hex into UUID syntax; keys are scoped to a
      -- batch and student/month. This is an idempotency identifier, not a secret.
      v_key:=md5(p_idempotency_key::text||':'||v_student::text||':'||v_month::text)::uuid;
      v_result:=public.issue_invoice(v_student,v_month,v_key);
      v_results:=v_results||jsonb_build_array(
        v_result||jsonb_build_object('student_id',v_student,'billing_month',v_month));
    exception when others then
      v_results:=v_results||jsonb_build_array(jsonb_build_object(
        'student_id',v_item->>'student_id',
        'billing_month',v_item->>'billing_month',
        'status','failed','error_code',left(sqlerrm,300)));
    end;
  end loop;
  return jsonb_build_object('results',v_results);
end;
$function$
;
revoke all on function public.issue_invoices(p_selections jsonb, p_idempotency_key uuid) from public,anon,authenticated;
grant execute on function public.issue_invoices(p_selections jsonb, p_idempotency_key uuid) to authenticated;

-- 20261129175253 dev_restore_replace_lesson
CREATE OR REPLACE FUNCTION public.replace_lesson(p_old_lesson_id uuid, p_lesson_date date, p_status text, p_minutes integer, p_rate numeric, p_cancelled_by text, p_cancelled_in_time boolean, p_charge_override text, p_confirm_duplicate boolean, p_idempotency_key uuid, p_confirm_inactive boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_old public.lessons%rowtype; v_result jsonb; v_void_id uuid; v_new_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if p_idempotency_key is null then raise exception 'Idempotency key required'; end if;
 select x.* into v_old from public.lessons x
 join public.ledgers l on l.id=x.ledger_id and l.owner_id=auth.uid()
 where x.id=p_old_lesson_id for update of x;
 if v_old.id is null then raise exception 'Lesson not found'; end if;
 select x.id into v_new_id from public.lessons x
 where x.ledger_id=v_old.ledger_id and x.idempotency_key=p_idempotency_key;
 if v_new_id is not null then
  if exists(select 1 from public.lesson_voids z where z.lesson_id=p_old_lesson_id and z.replacement_id=v_new_id)
  then return jsonb_build_object('state','saved','id',v_new_id,'replayed',true); end if;
  raise exception 'Idempotency key reused';
 end if;
 if v_old.invoice_id is not null then raise exception 'Lesson was invoiced in the meantime'; end if;
 if exists(select 1 from public.lesson_voids where lesson_id=v_old.id) then raise exception 'Lesson already voided'; end if;
 if not p_confirm_inactive then
  if not exists(select 1 from public.student_versions v where v.student_id=v_old.student_id and v.effective_from<=p_lesson_date) then
   return jsonb_build_object('state','inactive','student_status','not_started');
  end if;
  if public.student_status_at(v_old.student_id,p_lesson_date) is distinct from 'active' then
   return jsonb_build_object('state','inactive','student_status',coalesce(public.student_status_at(v_old.student_id,p_lesson_date),'unknown'));
  end if;
 end if;
 if not p_confirm_duplicate then
  select x.id into v_new_id from public.lessons x
  where x.student_id=v_old.student_id and x.lesson_date=p_lesson_date
  and x.id<>v_old.id
  and not exists(select 1 from public.lesson_voids z where z.lesson_id=x.id)
  order by x.created_at desc limit 1;
  if v_new_id is not null then return jsonb_build_object('state','duplicate','existing_id',v_new_id); end if;
 end if;
 -- Void before logging so the old record is excluded from duplicate checks.
 insert into public.lesson_voids(ledger_id,lesson_id,reason,idempotency_key,channel)
 values(v_old.ledger_id,v_old.id,'edit',gen_random_uuid(),'web') returning id into v_void_id;
 v_result:=public.log_lesson(v_old.student_id,p_lesson_date,p_status,p_minutes,p_rate,
 p_cancelled_by,p_cancelled_in_time,p_charge_override,p_confirm_duplicate,p_idempotency_key,'web',p_confirm_inactive);
 if v_result->>'state'<>'saved' then raise exception 'Lesson cannot be replaced: %',v_result; end if;
 v_new_id:=(v_result->>'id')::uuid;
 update public.lesson_voids set replacement_id=v_new_id where id=v_void_id;
 update public.lessons set replaces_lesson_id=v_old.id where id=v_new_id;
 return v_result;
end $function$
;
revoke all on function public.replace_lesson(p_old_lesson_id uuid, p_lesson_date date, p_status text, p_minutes integer, p_rate numeric, p_cancelled_by text, p_cancelled_in_time boolean, p_charge_override text, p_confirm_duplicate boolean, p_idempotency_key uuid, p_confirm_inactive boolean) from public,anon,authenticated;
grant execute on function public.replace_lesson(p_old_lesson_id uuid, p_lesson_date date, p_status text, p_minutes integer, p_rate numeric, p_cancelled_by text, p_cancelled_in_time boolean, p_charge_override text, p_confirm_duplicate boolean, p_idempotency_key uuid, p_confirm_inactive boolean) to authenticated;

-- 20261129175255 dev_restore_void_lesson
CREATE OR REPLACE FUNCTION public.void_lesson(p_lesson_id uuid, p_reason text, p_idempotency_key uuid, p_channel text DEFAULT 'web'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_lesson public.lessons%rowtype; v_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if p_idempotency_key is null then raise exception 'Idempotency key required'; end if;
 if p_reason is null or p_reason not in ('undo','remove','edit','reprice') then raise exception 'Invalid reason'; end if;
 if p_channel is null or p_channel not in ('web','mcp') then raise exception 'Invalid channel'; end if;
 select x.* into v_lesson from public.lessons x join public.ledgers l on l.id=x.ledger_id and l.owner_id=auth.uid()
 where x.id=p_lesson_id for update of x;
 if v_lesson.id is null then raise exception 'Lesson not found'; end if;
 select id into v_id from public.lesson_voids where ledger_id=v_lesson.ledger_id and idempotency_key=p_idempotency_key;
 if v_id is not null then return v_id; end if;
 if v_lesson.invoice_id is not null then raise exception 'Invoiced lesson is locked'; end if;
 if exists (select 1 from public.lesson_voids where lesson_id=p_lesson_id) then raise exception 'Already voided'; end if;
 insert into public.lesson_voids(ledger_id,lesson_id,reason,idempotency_key,channel)
 values(v_lesson.ledger_id,p_lesson_id,p_reason,p_idempotency_key,p_channel) returning id into v_id;
 return v_id;
end $function$
;
revoke all on function public.void_lesson(p_lesson_id uuid, p_reason text, p_idempotency_key uuid, p_channel text) from public,anon,authenticated;
grant execute on function public.void_lesson(p_lesson_id uuid, p_reason text, p_idempotency_key uuid, p_channel text) to authenticated;

-- 20261129175313 dev_restore_invoice_pdf_bucket
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values ('invoice-pdfs','invoice-pdfs',false,10485760,array['application/pdf']) on conflict(id) do nothing;

-- 20261129175326 dev_restrict_anonymous_rpc
revoke execute on function public.change_student_with_repricing(uuid,date,jsonb,boolean,uuid),public.issue_invoice(uuid,date,uuid),public.log_lesson(uuid,date,text,integer,numeric,text,boolean,text,boolean,uuid,text,boolean) from public,anon; grant execute on function public.change_student_with_repricing(uuid,date,jsonb,boolean,uuid),public.issue_invoice(uuid,date,uuid),public.log_lesson(uuid,date,text,integer,numeric,text,boolean,text,boolean,uuid,text,boolean) to authenticated,service_role;
