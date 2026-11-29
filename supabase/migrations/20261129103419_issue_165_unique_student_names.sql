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