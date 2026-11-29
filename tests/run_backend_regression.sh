#!/usr/bin/env bash
set -euo pipefail
: "${DEV_TEST_DATABASE_URL:?Missing DEV database URL}"
: "${DEV_TEST_OWNER_ID:?Missing DEV owner}"
: "${DEV_TEST_LEDGER_ID:?Missing DEV ledger}"
# Accept only the direct DEV endpoint, not arbitrary hosts or poolers.
python3 - <<'PY'
import os, urllib.parse, uuid
u=urllib.parse.urlsplit(os.environ['DEV_TEST_DATABASE_URL'])
assert u.scheme in ('postgres','postgresql') and u.hostname=='db.spfhhvkizyeyfjeulqsc.supabase.co' and u.port in (None,5432) and u.path=='/postgres' and not u.fragment
assert u.query=='sslmode=verify-full', 'Require verified TLS and no connection overrides'
for k, forbidden in [('DEV_TEST_OWNER_ID','feb42e04-41d2-4e71-a377-ec882c3ea99b'),('DEV_TEST_LEDGER_ID','93def825-755a-4619-879c-d776e2e8db67')]:
    v=os.environ[k]
    assert str(uuid.UUID(v))==v and v!=forbidden
PY
cd "$(dirname "$0")"
for test in invoice_allocation.sql issue_161_invoice_regression.sql; do
  psql "$DEV_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -c "SET plpgsql.check_asserts = on; SET ll.test_owner = '$DEV_TEST_OWNER_ID'; SET ll.test_ledger = '$DEV_TEST_LEDGER_ID'" -f "$test"
done
echo 'All DEV backend regression files passed'
