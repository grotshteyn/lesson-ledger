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