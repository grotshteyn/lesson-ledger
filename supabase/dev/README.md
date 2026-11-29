# Lesson Ledger DEV

DEV project: `spfhhvkizyeyfjeulqsc`, Frankfurt, Free plan.
API URL: https://spfhhvkizyeyfjeulqsc.supabase.co

Never use production credentials or real customer data. Verify the target project before every write. Main and production remain untouched.

## Deployment
- `bootstrap.sql`: 43 applied migrations in chronological order, including 8 reconstruction/security migrations. For a fresh DEV project only; not a production migration or a tested replay.
- `functions/invoice-pdf/index.ts`: DEV PDF implementation, with a project-bound diagonal TEST watermark on every generated page and a separate cache suffix. Historical uploaded PDFs are not modified.
- Edge functions deployed: invoice-pdf (JWT required), lesson-ledger-mcp (synthetic connectivity only).
- Private buckets: invoice-pdfs, historical-invoices.

## Frontend handoff
Use the DEV API URL and the DEV publishable key from the Supabase dashboard. Never embed service-role credentials. Use a separate frontend branch and test URL, with orange DEV footer and build/version indicator. Keep main pointed at production. Use synthetic accounts only.

## Acceptance status
Passed: database object name inventory (67/67), transactional ledger/student/lesson isolation, lesson creation, invoice preview and creation, required billing-field validation.
Pending: complete schema-definition comparison, payment and cancellation regression, actual OTP login, persistent synthetic accounts, PDF rendering and watermark inspection, historical PDF handling, full cross-tenant RPC and storage tests. Payment test execution was blocked by the tool interface; no pass claimed.

Security: anonymous execution of three privileged RPCs was revoked in DEV. Fifteen authenticated SECURITY DEFINER advisories remain and require authorization tests. Reconstructed table grants are intentionally restrictive. No production data or secrets copied.

Issue #175 remains open until acceptance is complete.
