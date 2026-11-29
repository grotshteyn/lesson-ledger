# DEV / PROD release process

Production data protection in AGENTS.md is mandatory.

- Develop on dev/frontend. The checked-in environment defaults to DEV; never serve raw source as PROD.
- Deploy DEV builds on pushes to dev/frontend. Deploy PROD rehearses a build on that branch, but publishes only on a manual main run with the exact approved SHA and PAGES_DEPLOY_ENABLED=true.
- Both builds use scripts/configure-build.py to generate frontend/environment.js, build information and the DEV-only footer. The public browser keys are not privileged secrets.
- Review DEV in the browser, then merge dev/frontend into main via an approved PR (preserve branch history; do not delete dev/frontend). Merging alone does not publish PROD. A separate explicit release is required.
- Both deployments share the Pages site and pages-deploy snapshot. Verify the other environment remains unchanged. If a deployment fails after updating the snapshot, stop further deployments and reconcile the snapshot with the last successful live release before retrying.
- DEV URL: https://grotshteyn.github.io/lesson-ledger/dev/
- PROD URL: https://grotshteyn.github.io/lesson-ledger/

## Backend regression

Keep the legacy workflows disabled until the new definitions are merged and configured. Both replacement workflows are manual and restricted to dev/frontend. Never rerun an old production test run.

Use a dedicated synthetic regression account/ledger, not the manual acceptance accounts. Configure repository secrets DEV_SUPABASE_PUBLISHABLE_KEY, DEV_TEST_USER_EMAIL, DEV_TEST_USER_PASSWORD, DEV_TEST_DATABASE_URL and variables DEV_TEST_OWNER_ID, DEV_TEST_LEDGER_ID. The SQL runner accepts only the direct DEV database hostname and sslmode=verify-full; direct IPv6 connectivity and trusted CA configuration must be verified before running. Do not weaken the target check to accommodate a pooler. API tests retain synthetic historical records and use unique names. Both suites serialize via a shared concurrency group; no production credentials are needed.

Acceptance: successful DEV deployment and PROD build rehearsal, mock browser tests, manual DEV browser regression, dedicated backend test runs, then explicit approval. No PROD test writes.
