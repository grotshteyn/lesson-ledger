alter table public.student_versions add column no_show_billable boolean not null default true;
alter table public.student_versions alter column payer_name drop not null;
create view public.active_lessons with (security_invoker=true) as select x.*, case when billing_mode='monthly_flat' then 0::numeric(12,2) when charge_override='not_charged' then 0::numeric(12,2) when charge_override='charged' then rate when status in ('held','cancelled_billable') then rate else 0::numeric(12,2) end as billable_amount from public.lessons x where not exists(select 1 from public.lesson_voids z where z.lesson_id=x.id);
revoke all on public.active_lessons from public,anon,authenticated;
grant select on public.active_lessons to authenticated,service_role;