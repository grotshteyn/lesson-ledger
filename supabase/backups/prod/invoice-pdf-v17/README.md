# PROD invoice-pdf v17 recovery point

Read-only capture from deployed PROD project `zcszskoegwgcjgqsfmfx`. Function invoice-pdf v17 ACTIVE, verify_jwt=true, import_map=false, entrypoint index.ts. Reported bundle SHA-256: `382533fab9c8e57ccaa8adc25069cafa67d872968189dc7697f959ba10087f2a`. Backup source read back and compared exactly. No runtime secrets copied.

DEV v5 differs only in normalized student/payer name comparison and DEV-only watermark, page factory, degrees import and DEV cache suffix. PROD cache paths unchanged. No schema or RPC changes. Recommended release: apply only name comparison to backed-up PROD source.

## Rollback (separate explicit PROD approval required)
1. Verify target project lesson-ledger, ref zcszskoegwgcjgqsfmfx and function invoice-pdf.
2. Redeploy exact backup index.ts with entrypoint index.ts, verify_jwt=true, no import map. Preserve runtime environment and secrets. A new function version is assigned.
3. Verify ACTIVE status, JWT setting and source equality. No synthetic tests or data deletion in PROD.
4. Cached PDFs remain in storage; rollback does not revert files generated during release. Any remediation requires separate review and approval.

No PROD writes or deployment performed. Rollback not executed. No database backup included for this function-only release.
