insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values ('historical-invoices','historical-invoices',false,10485760,array['application/pdf']);
create policy historical_invoice_read on storage.objects for select to authenticated using(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text);
create policy historical_invoice_insert on storage.objects for insert to authenticated with check(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text and name ~ '^[^/]+/[0-9]{4}-[0-9]{4}\.pdf$');
create policy historical_invoice_update on storage.objects for update to authenticated using(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text) with check(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text and name ~ '^[^/]+/[0-9]{4}-[0-9]{4}\.pdf$');
create policy historical_invoice_delete on storage.objects for delete to authenticated using(bucket_id='historical-invoices' and (storage.foldername(name))[1]=auth.uid()::text);
create policy invoice_counter_owner_read on public.invoice_counters for select to authenticated using(exists(select 1 from public.ledgers l where l.id=ledger_id and l.owner_id=auth.uid()));
alter table public.invoice_counters enable row level security;
grant select on public.invoice_counters to authenticated;