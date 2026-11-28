drop index public.invoice_flat_month_unique; create index invoice_flat_month_lookup on public.invoice_lines(invoice_id,billing_month) where billing_month is not null and lesson_id is null;
