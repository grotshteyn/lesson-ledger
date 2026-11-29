# Production data protection — mandatory

Effective 29 November 2026, Lesson Ledger contains real user data.

- Production is not a development or test environment.
- Never wipe, reset, truncate, reseed or bulk-delete production data, including database records, authentication accounts and stored PDFs. Never run destructive cleanup scripts or reset migrations against production.
- Use a separate non-production Supabase project/database and synthetic data for development, regression tests and destructive testing. If no isolated environment exists, stop rather than use production.
- Production changes require explicit approval, reviewed non-destructive migrations where applicable, verified backups and a recovery plan. No experimental writes or test transactions against production, even if intended to be rolled back.
- Verify the target environment before database, storage, authentication or deployment operations. Never copy real user data into development.
- These rules supersede older development/testing instructions in this repository and previous conversations.

Production Supabase project: `zcszskoegwgcjgqsfmfx`.
Production application: https://grotshteyn.github.io/lesson-ledger/.
