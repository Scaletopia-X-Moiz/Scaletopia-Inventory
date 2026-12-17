# Delete companies and people

Admins and devs can delete records from the UI. Members never see the buttons and the API answers 403.

## Where

- Companies list and People list: tick rows (checkbox column, only shown to admin / dev), then "Delete N selected".
  The selection model is ids on screen, kept across pages and dropped when the filter changes, so there is no
  "all matching the filter" delete. Select what you want to remove, up to 1,000 per request.
- Company record page and Person record page: a "Delete" button next to the title.
- Both ask for confirmation. The dialog first runs a dry run against the API and shows the real counts (for a
  company delete: the company, its linked people, push history rows and GHL messages), and says it cannot be
  undone from the app.

## API

`POST /api/companies/delete` and `POST /api/people/delete`, body `{ "ids": ["<uuid>", ...], "dryRun": false }`.
Session required, role admin or dev (401 / 403 otherwise). 1 to 1,000 unique UUIDs. `dryRun: true` returns the
counts and changes nothing. Real deletes write an `activity_log` row (`companies.delete` / `people.delete`) with
the counts, the backup batch id and the first 50 ids; the Activity page labels it.

## What happens to linked data (lib/data/delete-records.sql)

| Data | On delete |
|---|---|
| Company's people | Deleted with the company. `people.company_id` is the only company link (a person has at most one company), and its FK already cascaded, so "only if no other company" never applies. |
| company_classifications, company_page_text | Deleted with the company (existing cascade). |
| ghl_messages of a deleted person | Deleted with the person (existing cascade). |
| platform_pushes (push ledger) | Rows for the deleted companies / people are deleted. The table requires exactly one of person_id / company_id so the reference cannot be nulled. Side effect: if the same person is imported again later, the app no longer remembers it was pushed to that client. |
| push_job_records | Row kept, person_id / company_id set to null, so job totals and outcomes stay right. |
| client_blocklist | Kept. company_id goes to null (existing FK), the domain key still blocks. |

## Backup and restore

Before anything is removed, every record is copied to `deleted_companies` / `deleted_people`: the full row as json,
`deleted_at`, `deleted_by`, `deleted_by_email`, a `batch_id` shared by one delete, and a `related` json with the
classifications, page text, ghl messages, push ledger rows and blocklist ids that went with it.

Restore one batch from the Supabase SQL editor: `select restore_deleted_batch('<batch_id>');` (the batch id is in the
Activity log row). It re-creates companies, people, classifications, page text, ghl messages, the push ledger and the
blocklist link. It does not re-link the nulled push_job_records. Restoring fails if a row with the same id or domain
was created again in the meantime.

The backup tables have RLS on and no policies, so only the service role reads them. Nothing purges them.
