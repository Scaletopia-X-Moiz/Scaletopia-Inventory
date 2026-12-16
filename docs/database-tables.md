# Database Tables — Scaletopia Inventory

> Reference for the tables this application owns and uses in the shared
> **Scaletopia Data Inventory** Supabase project (`swfykpknnfunpapzoudn`).
>
> Purpose: this Supabase project is shared with at least one other system. This
> document records exactly which tables belong to the Inventory app and what each
> one is for, so that other teams working in the same database know what is in
> use here and avoid changing it unintentionally.
>
> Scope was verified by tracing every table reference (`.from("…")`, raw SQL) in
> the application source, not just guessed from names.

## Tables owned by this app

These 14 tables are read and written by the Inventory application.

### Core inventory

| Table | Used for |
|-------|----------|
| `companies` | The main list of companies — the core company inventory. One row per business, with its details and enrichment data. |
| `people` | The list of individual contacts (people at those companies), with their information. Linked to `companies`. |
| `clients` | The list of clients that leads are prepared for. Used to tag and filter records by client. |

### Import pipeline (bringing leads in)

| Table | Used for |
|-------|----------|
| `import_history` | A log of every data import: what was uploaded, how many records came in, how many were inserted vs. updated, and any that failed. |
| `import_provider_mappings` | Saved per-source settings that tell the importer how each data source's columns map into our schema, so uploads line up automatically. |

### Push pipeline (sending leads out to external platforms)

| Table | Used for |
|-------|----------|
| `platform_pushes` | The record of every contact sent out to an external tool (EmailBison, GoHighLevel, Clay) — who was pushed, to which platform, and when. Also drives dedup on re-push. |
| `push_jobs` | One row per batch send. Tracks the overall progress and result of a push (queued / running / succeeded / failed / partial). |
| `push_job_records` | The per-contact detail inside a push job — whether each individual record succeeded or failed. |
| `push_field_mappings` | Configuration for which fields get sent to each external platform during a push. |
| `clay_push_runs` | A log of pushes sent to Clay specifically (for enrichment). |

### Application (tickets, audit, auth)

| Table | Used for |
|-------|----------|
| `tickets` | The in-app tickets feature for raising requests and reporting problems. |
| `ticket_attachments` | Images and voice notes attached to tickets. |
| `activity_log` | A running history of actions taken in the app (audit trail). |
| `profiles` | The app's user accounts and login access. |

## Tables NOT owned by this app

Every other table and view in this Supabase project belongs to a **separate
system** (an AI copywriting / sales-intelligence pipeline) that shares the same
database. The Inventory application does not read or write any of them.

Known examples (non-exhaustive): `copies`, `copy_components`, `copy_metrics`,
`campaigns`, `deals`, `case_studies`, `master_sheet_pains`, `niche_knowledge`,
`niches`, `client_calls`, `call_chunks`, `client_roster`, `client_aliases`,
`client_drafts`, `contacts`, `slack_messages`, `daily_stats`, `direction_sheets`,
`offers`, `guidelines`, `materials`, `material_chunks`, `bug_tickets`,
`bug_ticket_assignees`, `bug_ticket_state`, and the views `winners`, `losers`,
`copy_performance`, `campaign_rollup`.

**Note:** `clients` is the one table both systems touch. Coordinate before
changing its shape.

### Classification, page text and blocklist (added 16 Dec 2026)

Additive tables for Saqlain's Phase 1 (see `docs/plans/2026-12-16-saqlain-phase1-plan.md` and
`docs/adr/0007-classification-store.md`). All have RLS on with no policies: only the service role
(this app) can read or write them. SQL lives in `lib/data/classifications.sql` and
`lib/data/client-blocklist.sql`.

| Table | Used for |
|-------|----------|
| `classification_fields` | Registry of classification fields (industry, qualification, the e-commerce axes, category, niche, sub-niche): label, which industry it belongs to, multi-value or not, whether it counts toward "done". A new industry adds rows here, not columns. |
| `classification_values` | The allowed values for each field (slug, label, parent for sub-niche and services niche, local / non-local tag, aliases Clay may send). Seeded: Himanshi's 21 e-commerce niches, Saqlain's services map. Never called `niches` (that table belongs to the other system). |
| `company_classifications` | One row per company, field and value, with `confidence`, `classified_at`, `source`, `pipeline_version`. Multi fields (niche) hold several rows. Filterable through an index on `(field_key, value, company_id)`. |
| `company_page_text` | The scraped website text for a company (one row, up to about 16,000 characters) with `scraped_at`, scraped URLs and scraper. Kept out of `companies` so the hot table stays small. |
| `client_blocklist` | What a client must never be prospected on: a domain, or (since 17 Dec) a free-mail email address or a phone number, each with a `reason` (meeting_booked, threat, wrong_number, imported, manual). Unique per client and domain, per client and email (domain-less rows), per client and phone (domain- and email-less rows). Filled by the Clients page CSV import, manual adds and the blocklist webhook (`docs/features/blocklist-webhook.md`). |

New functions: `normalize_domain`, `normalize_state`, `is_free_mail_domain`, `clay_save_classification`,
`clay_save_page_text`, `clay_lookup_company`, `blocklist_upsert`, `classification_include_ids`,
`classification_exclude_ids`, `company_classification_facets`. Patched in place (one block inserted
after the open-tags predicate): `companies_matching_virtual_filters`, `company_push_status_counts`.

Round 2 (17 Dec 2026, `lib/data/clay-pipeline-v2.sql`, `lib/data/enriched-filters.sql`): new table `clay_rules`
(the rules that wait on open questions, one row each; RLS on, service role only); new columns on `companies`
(`categories`, `products_services`, `extra_emails`, `facebook_url`, `instagram_url`, `twitter_url`,
`estimated_monthly_sales`, `estimated_yearly_sales`, `monthly_visits`, `installed_apps`, `installed_apps_count`);
new functions `clay_save_company_profile` (the old `clay_save_company` body), `clay_missing_fields`, `clay_rule`,
`company_pipeline_versions`; `clay_save_company` now also routes classification keys. `classification_fields`:
"done" requires qualification, offering, buyer, niche, ownership, sales channel, revenue model; `sub_niche` is inactive.

Round 3 (17 Dec 2026, Saqlain's answers):
- `lib/data/legacy-niche-backfill.sql`: the old text column `companies.niche` ("List niche", left untouched) was copied into
  `company_classifications` as niche tags with `source = 'legacy_niche'`, confidence 0.5. Four niche values were added to
  `classification_values` (home_services, manufacturing, saas, pain_management_clinics). Legacy tags never count toward
  "done" and the tagger replaces them.
- `lib/data/answers-clay-functions.sql`: `clay_missing_fields`, `clay_save_classification`, `clay_save_company`,
  `clay_lookup_company` replaced in place. `clay_rules.qualification_industry` is replaced by
  `qualification_sets_industry` (which verdicts set Industry to the calling workflow's industry).
- `lib/data/people-filters.sql`: new `person_classification_facets`; `people_matching_virtual_filters` and
  `person_push_status_counts` patched with the classification, state, blocklist and enriched predicates, all read from the
  person's linked company.
- `lib/data/blocklist-reasons.sql`: `client_blocklist.phone`, `domain` nullable (check: at least one of domain, email,
  phone), partial unique indexes for email and phone rows, `normalize_phone`, `blocklist_upsert` rewritten (same signature).
