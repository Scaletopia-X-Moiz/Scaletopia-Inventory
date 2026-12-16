# Data bank: classification fields, page text and blocklist (plan, 16 Dec 2026)

Sources: ClickUp task z94amcw9vf (Saqlain, updated 16 Dec), the brief MD attached to doc page "Feedback 3 Dec 2026" (re-downloaded today, it was updated 16 Dec), the Data Bank Playbook pages, "Next Steps with Data Bank", Himanshi's Clay handoff and niche maps (task z94amcw9ve), and Himanshi's data bank plan artifact. Live database and repo checked read-only on 16 Dec.

## 1. Summary

- Saqlain asks for first-class, filterable classification fields (industry, offering model, buyer model, sub-business model with 3 parts, multi-tag niches, each with confidence and classified_at), built so other industries can add their own fields. Plus a domain-keyed write path for Clay, a "classified" flag, stored scraped page text, a blocklist store for every client, and a decision on the write key and RLS.
- **Scope change on 16 Dec: the client tiering engine (client_tier_rules, T1/T2/T3) is dropped.** Khizar does tiering per campaign. So there is no Phase 2 tiering. It is one focused build.
- Himanshi asks for the same classification home, plus page_text, niche and sub-niche reference lists, profile/social/store columns, field naming, and RLS once the write function exists.
- Done today: `companies.enriched`, `enriched_at`, `pipeline_version`, `about_us_url` removed from custom_data, and `clay_save_company()` (commit 7e7f3d8).
- Next: classification store and filters, page text, blocklist store with webhook and exclusion, a safe Clay endpoint, then RLS.

## 2. Combined requirement list

| # | Change | From | Status | Notes |
|---|---|---|---|---|
| 1 | Unique key on `domain` | Both | Done (already existed) | `idx_companies_domain_unique` is a partial unique index (domain not null). 4,532 rows have no domain; only 6 domains are not clean. |
| 2 | `enriched` flag + `enriched_at` + pipeline version | Both | Done | 0 rows enriched so far. Meaning of "done" still needs a rule (Q1). |
| 3 | Stop using `about_us_url` as the done signal | Both | Done | Removed from 39,519 rows, backup table kept. |
| 4 | Update-or-create write path matched on domain | Both | Done (first version) | `clay_save_company()`. Needs a classification write and a safe caller (step 1.3, 1.4). |
| 5 | Industry (one value: ecommerce, services, saas) | Saqlain | To build | Must not reuse the existing `industry` column, which holds the provider's LinkedIn-style industry (278,850 rows). |
| 6 | General qualification (Qualified / Borderline / Not a Fit) | Both | To build | Saqlain's task text says "qualification"; Himanshi lists it as a classification column. |
| 7 | Offering model, buyer model | Both | To build | |
| 8 | Sub-business model: ownership, sales channel, revenue model | Saqlain | To build | Not in Himanshi's list. Her list has "product category" instead (Saqlain's brief does not). |
| 9 | Confidence + classified_at per field | Both | To build | Himanshi wants confidence per niche tag too. |
| 10 | Multi-tag niches | Both | To build | The existing `niche` column is one value, 100% filled, 33 old names. Keep it as "List niche". |
| 11 | Sub-niche tags (several + one free text) | Himanshi | To build | Saqlain: sub-niches come later. Store supports it now, list comes from Himanshi. |
| 12 | Industry-extensible design | Saqlain | To build | Drives the storage choice (step 1.1). |
| 13 | Niche and sub-niche reference lists | Himanshi | To build | Cannot be called `niches`: that table exists and belongs to the other system. Decided 16 Dec: seed Himanshi's 21 niches. |
| 14 | Store scraped page text + scraped_at | Both | To build | Saqlain approved 10 Dec. Pages up to about 16,000 characters. |
| 15 | Blocklist store, all clients, keyed by client + domain | Saqlain | To build | Nothing like it exists today. |
| 16 | Import existing blocklists | Saqlain | Blocked on Q4 | Need to know where they live. |
| 17 | Webhook: meeting booked adds the lead to that client's blocklist | Saqlain | To build, caller blocked on Q4 | |
| 18 | Auto-exclude blocklisted companies when a client is selected | Saqlain | To build | Also asked by Himanshi (Q8 in her plan) and in "Next Steps": "Add Blocklist of the clients". |
| 19 | Standard per-client filters (state, size band) | Saqlain | Partly to build | No State filter exists today; state values are messy (267 distinct for US). Q5. |
| 20 | Category exclusions per client (DTCo, Acceler8 block CBD) | Himanshi | Blocked on Q5 | Domain blocklist cannot express a category. |
| 21 | Write key decision + RLS | Both | To build | RLS is off on 44 tables. The anon key is used today to read companies (see section 3). Q6. |
| 22 | Profile, social, store, extra email columns | Himanshi | To build (small) | Not in Saqlain's brief, but low risk. |
| 23 | Rename columns to Himanshi's standard names | Himanshi | Not doing | Renaming breaks the app, import mappings and push mappings. The Clay endpoint maps her names instead. |
| 24 | Tidy tags / source / client | Himanshi | Later | Separate clean-up, not needed for the pipeline. |
| 25 | Client tiering engine | Saqlain (old brief) | Dropped 16 Dec | Do not build. |

Where they agree, differ, or one has something the other lacks:
- Agree: domain is the key, a real done flag, classifications as real fields, multi-tag niches with confidence, page text, RLS needs a design.
- Differ, overwrite rule: Himanshi wants "never overwrite an enriched company". Saqlain wants each workflow to set "just the one classification field", and offering/buyer/sub-business runs on demand later. With today's `clay_save_company`, a company marked enriched would block those later writes. Fix in step 1.3 and Q2.
- Differ, RLS timing: Himanshi wants RLS soon after the write function exists. Saqlain wants a design, not a toggle. Plan: move every external caller first, then switch RLS on (phase 3).
- Niche list: Himanshi's artifact has Khizar's original 21 names; Saqlain locked a 20-niche list on 4 Dec. Decided by Moiz 16 Dec: use Himanshi's 21.
- Only Saqlain: sub-business model, blocklist store, industry-extensible design, per-client standard filters.
- Only Himanshi: page_text (Saqlain later agreed), reference tables, sub-niches, profile/social/store columns, product category, field renames.

## 3. What the live system looks like today (verified 16 Dec)

Database (`swfykpknnfunpapzoudn`):
- `companies`: 398,455 rows, 697 MB, 46 columns. RLS off. `people`: 179,289 rows, has `company_id`.
- Columns relevant here: `industry` (raw provider text, 278,850 filled), `industry_id` (canonical cache, only 65,943 filled), `niche` (single text, every row filled, 33 distinct old names like "Food & Drinks", "Personal Injury", "SaaS"), `tags` (mixed client, niche, date), `open_tags`, `client` (mostly "All clients"; also REDO, Scaletopia, test_data, Growth Labs), `source`, `quality_tier` (tier_1/2/3 on every row; this is the existing quality badge, not client tiering), `custom_data`, `state` (free text), and the new `enriched`, `enriched_at`, `pipeline_version`.
- custom_data already holds older qualification keys: `qual_status` on 338,258 rows (qualified 211k, not qualified 110k, unclear 17k), `qual_source`, `qual_score`, about 20 per-niche keys (`qual_status_cpa`, `qual_status_family_law`...), `subniche` (96,777), `estimated_monthly_sales` (96,473), `platform`, `product_category`. These stay as enrichment fields. The new classification fields do not reuse them.
- Indexes: `idx_companies_domain_unique` (partial unique), btree on `client`, `industry_id`, `country_id`, `quality_tier`, GIN on `tags`, `source_tokens`, `open_tags`.
- `clients`: 44 rows (about 27 real, active; the rest test rows, inactive). Columns: id, slug, name, GHL and EmailBison keys, is_active. Synced from Airtable. Real slugs include `dtco`, `acceler8`, `growth_lab`, `kynship`, `redo`. This table is shared with the other system.
- `niches` (25 rows, with embeddings, parent_id) and `client_aliases` belong to the other system. No blocklist, exclusion, classification or tier table exists.
- No table in the public schema named like block/suppress/classif/tier.
- `pg_stat_statements`: the **anon key** has run `select domain, custom_data from companies where domain = $1` 49 times. That matches the Clay "already done" check reading `about_us_url`. It now finds nothing (as intended), but it means an external tool uses the public key today, and switching RLS on would break it. The anon key has also run 2 full-table selects.
- Leftover unused functions: `companies_matching_virtual_filters_esp`, `company_filter_options_esp`, `company_push_status_counts_esp` (no code calls them).

Repo (`D:\Scaletopia\Scaletopia-Inventory`):
- The app reads and writes all inventory tables with the service-role client (`lib/supabase/admin.ts`). The anon/session clients are used only for login. So RLS with no policies on the inventory tables would not break the app itself.
- Companies list has two paths: a PostgREST fast path (`lib/data/companies.ts` around line 250, `applyScalarIncludeExclude`) and the RPC `companies_matching_virtual_filters` when virtual filters are active. Facets come from `company_filter_options`. Counts for the push-status popover from `company_push_status_counts`. People mirror all three (`people_matching_virtual_filters`, `person_filter_options`, `person_push_status_counts`) and LEFT JOIN `companies co` on `company_id`, so people filters can read company columns directly. Any new filter touches these six RPCs, the fast path, `lib/data/companies-search-params.ts`, `lib/data/people-search-params.ts`, and `components/companies/filter-slip.tsx` / `components/people/filter-slip.tsx`. Latest live bodies are in `lib/data/open-tags.sql`.
- ADR 0001: `country_id`, `industry_id`, `source_tokens` are a cache of TypeScript `normalize*()` output, and "any future non-import writer of country/source/industry must also populate the canonical columns". **`clay_save_company` breaks this today**: if Clay passes `industry`, `country` or `source`, the filter columns go stale.
- `proxy.ts` lets `/api/internal/*` through without a session; those routes check their own secret (pattern: `app/api/internal/icypeas-webhook/route.ts`).
- The per-client push-status filter (`lib/data/push-status-filter.ts`, URL params `pushClient`, `pushPlatform`, `pushStatus`) is the existing model for a client-scoped filter.
- SQL is applied by hand (files in `lib/data/*.sql`), vitest hits the live database.

Live site: https://databank.scaletopia.io returns 307 to `/login`, and `/login` returns 200. Up.

## 4. Implementation plan

Order: Phase 1 is all one build (Saqlain's 16 Dec scope). Steps 1.1 to 1.4 unblock Himanshi and go first. Steps 1.5 to 1.8 can run in parallel after that. Phase 2 (tiering) is dropped. Phase 3 is clean-up.

Rules for the builder: new SQL goes in new files under `lib/data/`, each with a rollback block, applied by hand. Never edit the six filter RPCs from an old file; start from the live definition (`select pg_get_functiondef('public.<fn>'::regproc)`). No em dashes in UI copy or docs.

### Phase 1

**1.1 Classification store (DB). Effort M. Risk low.**
File: `lib/data/classifications.sql`.

Storage choice: one long table plus a small registry, not one column per field. Why: Saqlain wants services and SaaS to add their own axes "without re-architecting", every field needs its own confidence and classified_at, and niches need several values each with a confidence. A long table does all three with no schema change per new field. Filtering stays index-backed (unlike custom_data).

- `classification_fields`: `key text pk` (e.g. `industry`, `niche`, `sub_niche`, `ecommerce_qualification`, `offering_model`, `buyer_model`, `ownership`, `sales_channel`, `revenue_model`), `label`, `industry text null` (null = all industries; `ecommerce` for the e-commerce axes), `multi boolean` (true for niche, sub_niche), `required_for_done boolean`, `sort int`, `active boolean`.
- `classification_values`: `field_key fk`, `value text` (stored slug, e.g. `d2c`), `label` (shown, e.g. "D2C"), `parent_value text null` (sub-niche to niche; services niche to category), `definition text`, `sort`, pk `(field_key, value)`. Seed: industry (ecommerce, services, saas), qualification (qualified, needs_review, not_qualified), the e-commerce axes with the exact choices from the brief, Himanshi's 21 e-commerce niches (decided 16 Dec) and the locked services categories and niches.
- `company_classifications`: `company_id uuid fk companies on delete cascade`, `field_key fk`, `value text`, `confidence numeric(4,3) null`, `classified_at timestamptz default now()`, `source text` (e.g. Clay workflow id), `pipeline_version text`, pk `(company_id, field_key, value)`. Index `(field_key, value, company_id)`. Composite fk `(field_key, value)` to `classification_values` so names cannot drift (except a `sub_niche_free` field with no fk, for Himanshi's one free-text sub-niche).
- RLS on for the three new tables, no policies (service role only).
- Naming: the field key `industry` lives in this table, so it does not clash with `companies.industry`. In the UI the old filter becomes "Source industry" and the new one "Industry".
- Verify: seed counts match the lists; insert and delete a test row for a known company.

**1.2 Page text store (DB). Effort S. Risk low.**
Same file or `lib/data/company-page-text.sql`.
- `company_page_text`: `company_id uuid pk fk companies on delete cascade`, `page_text text`, `scraped_at timestamptz`, `scraped_urls text[]`, `scraper text` (jina, spider), `chars int`.
- A separate 1:1 table, not a column on companies, so the 700 MB hot table and its list queries, exports and push field pickers never carry 16 KB blobs. It is still tied to the company by id.
- Verify: write and read one row through the endpoint in 1.4.

**1.3 Write and lookup functions (DB). Effort M. Risk medium (this is the contract with Clay).**
File: `lib/data/clay-classifications.sql`.
- `normalize_domain(text)`: pull the cleaning out of `clay_save_company` into one immutable function, reuse it in every function below and in the blocklist.
- `clay_save_classification(p_domain, p_field, p_values jsonb, p_source, p_pipeline_version, p_force)`:
  - `p_values` is a list of `{value, confidence}` (one item for single fields, several for niche).
  - Matches the company on domain; creates a minimal company (name = domain) if new, same as `clay_save_company`.
  - Checks the field and each value against the registry and maps labels to slugs (accepts "D2C" or `d2c`), so Clay can send TypeSafe's choice text as is. Unknown field or value raises an error.
  - Single field: replaces the old value. Multi field: replaces that field's set. Other fields untouched.
  - Not blocked by `enriched` (default for Q2). `p_force` is kept for symmetry only.
  - After writing, sets `enriched = true, enriched_at = now(), pipeline_version` when every `required_for_done` field for that company's industry is present (default for Q1: only qualification is required). This replaces passing `p_mark_enriched` by hand for classification runs.
  - Returns `{status, id, domain, field, values}`.
- `clay_save_page_text(p_domain, p_text, p_urls, p_scraper)`: upserts `company_page_text`, sets `scraped_at = now()`.
- `clay_lookup_company(p_domain)`: returns `{found, id, enriched, enriched_at, classifications: {field: [values]}, page_text_present, scraped_at, page_text (optional flag)}`. This is the "data bank check" step: skip a workflow if its own field is present, reuse page text if fresh.
- `clay_save_company`: keep, but add Himanshi's new profile fields to what it accepts (step 1.7), and block `industry_id`, `country_id`, `source_tokens` from `p_fields` (they are computed, see 1.4).
- All `service_role` only, as today.
- Verify: run each function inside a `begin; ... rollback;` on 3 real domains (one existing, one new, one enriched) and check the returned JSON and rows.

**1.4 Clay endpoint and key (app). Effort M. Risk medium.**
Files: `app/api/internal/clay/save/route.ts`, `app/api/internal/clay/lookup/route.ts`, `app/api/internal/clay/page-text/route.ts`, shared `lib/clay/auth.ts`.
- Clay calls the data bank app, not Supabase. Header `x-clay-key: <CLAY_WRITE_SECRET>` (new env var in Vercel and the vault, compared in constant time). Clay never holds the service-role key or the anon key.
- `save` body: `{domain, classification?: {field, values}, fields?: {...}, mark_enriched?, pipeline_version?, force?}`. The route maps Himanshi's standard names to our columns (`website` to `website_url`, `company_linkedin_url` to `linkedin_url`, `company_country` to `country`), runs `normalizeCountry`, `normalizeIndustry`, `normalizeSourceTokens` and adds `country_id`, `industry_id`, `source_tokens` when those raw fields are present (keeps ADR 0001 true), then calls the RPCs with `supabaseAdmin`. Calls `invalidateCompaniesListCache` and `invalidatePeopleListCache`.
- Batch form: accept an array of up to 100 items so a Clay table can post in chunks.
- Log each call (count, statuses) to `activity_log` with actor "clay".
- Hand Himanshi: endpoint URLs, header, the field keys and allowed values (generated from the registry, `GET /api/internal/clay/schema` with the same key), and 3 sample bodies.
- Verify: vitest for the route (auth reject, name mapping, canonical columns set), then one live call per route on a test domain, then delete the test rows.

**1.5 Classification filters, facets and columns (app + RPCs). Effort L. Risk medium (six RPCs, performance).**
- Filter payload: `classification: {<field_key>: {include: [...], exclude: [...]}}` plus `classificationMinConfidence` (one number, default none). URL params `cls.<field>=value` and `cls.<field>=-value`, `clsconf=0.7`. Parse in `companies-search-params.ts` and `people-search-params.ts`.
- SQL predicate per active field (companies): `c.id IN (SELECT company_id FROM company_classifications WHERE field_key = f AND value = ANY(inc) AND (minconf IS NULL OR confidence >= minconf))`, and `NOT EXISTS` for exclude. People: same on `p.company_id`.
- Add it to all six RPCs (`companies_matching_virtual_filters`, `people_matching_virtual_filters`, `company_filter_options`, `person_filter_options`, `company_push_status_counts`, `person_push_status_counts`). When any classification filter is active, route the list to the RPC path (same rule virtual filters already use), so the PostgREST fast path needs no change.
- Facets: `company_filter_options` returns `classifications: {field: [{id, count}]}` by joining the materialized `base` ids to `company_classifications`, each field excluding its own filter (same facet rule as today). Add `c.id` to `base`.
- UI: one generic "Classification" group in the filter slip, built from `GET /api/classification-fields` (registry). Show Industry first; show the e-commerce axes when Industry = ecommerce is picked (or always, greyed). Labels from the registry. A "Min confidence" control. Rename the old Industry filter label to "Source industry" and the old Niche filter to "List niche".
- Table: optional columns "Industry", "Qualification", "Niches", "Buyer model" etc., filled per page with one query for the 50 visible ids. Include them in CSV export (`lib/data/companies-csv.ts`, `people-csv.ts`) and in the push field pickers as read-only sources.
- Performance target: list + facets under 2 s with two classification filters on the full table. Check with `EXPLAIN ANALYZE` after seeding about 50k test classification rows inside a transaction that is rolled back, or after Himanshi's first real batch.
- Verify: unit tests for param parsing; live tests: a filter for `buyer_model = d2c` returns only companies with that row; facet counts add up; people page filters by company classification.

**1.6 Blocklist store, import, webhook and exclusion. Effort L. Risk medium.**
File: `lib/data/client-blocklist.sql`.
- `client_blocklist`: `id`, `client_id uuid fk clients`, `domain text not null` (via `normalize_domain`), `company_id uuid null fk companies on delete set null` (filled when the domain exists), `email text null` (the lead, when known), `reason text` (`meeting_booked`, `imported`, `manual`, `contacted`), `source text` (`clay`, `csv`, `webhook:<caller>`), `external_ref text null`, `added_at`, `added_by`. Unique `(client_id, domain)`. Index `(domain)`. RLS on, no policies.
- Free-mail guard: when the domain comes from an email, reject gmail.com, yahoo.com, outlook.com, hotmail.com, icloud.com, aol.com and similar (list in TS and SQL). Skip that row and report it, so we never block "gmail.com" for a client. Count skips in the response.
- Import: Clients page, per client "Blocklist" drawer: count, last added, search, CSV upload (column picker: domain, website or email), add one, remove one. Server action uses `supabaseAdmin`, batched upsert of 1,000 rows.
- Webhook: `app/api/internal/blocklist/route.ts`, header `x-blocklist-key: <BLOCKLIST_WEBHOOK_SECRET>`. Body `{client: slug | id | name, domain? | website? | email?, reason?, source?, external_ref?}` or an array. Client resolved via `clients.slug`, then id, then case-insensitive name; unknown client = 400 with the list of valid slugs. Idempotent.
- Exclusion: new client-scoped filter "Hide blocklisted for client" (URL `blockClient=<clientId>`), shaped like the push-status filter. Predicate: `NOT EXISTS (SELECT 1 FROM client_blocklist b WHERE b.client_id = X AND b.domain = c.domain)`; people: on `co.domain`, falling back to `p.domain`. In all six RPCs and the fast path (a simple anti-join; can also go through the RPC path).
- "When a client is selected": (a) when the user picks a client in the push-status filter, the blocklist filter for the same client turns on by default (can be switched off); (b) push guard: GHL and EmailBison pushes for client X skip blocklisted companies and their people, and the push job shows "skipped: blocklisted N". (b) is the safety net.
- Verify: import a 5-row CSV for the `testing` client, check counts; webhook with a valid and an invalid key; filter hides those domains; a push job for that client skips them; free-mail email is rejected.

**1.7 Profile, social and store columns (DB + endpoint). Effort S. Risk low.**
File: `lib/data/company-profile-columns.sql`.
- Add to `companies`: `facebook_url`, `instagram_url`, `twitter_url` (text), `extra_emails text[]`, `categories text[]`, `products_services text`, `estimated_monthly_sales numeric`, `estimated_yearly_sales numeric`, `monthly_visits integer`, `installed_apps jsonb` (list of `{name, url}`), `installed_apps_count integer`. Instant (no defaults that rewrite).
- Accept them in `clay_save_company` (it already accepts any real column, so this is automatic) and in the endpoint name mapping.
- Optional one-off backfill of `estimated_monthly_sales` from `custom_data` (96,473 rows) in batches of 5,000, off-hours. Skip if Saqlain does not want it.
- Not doing: renaming `website_url`, `linkedin_url`, `country`. The endpoint maps names.
- Verify: one save with each new field.

**1.8 State filter (app + DB). Effort M. Risk low.**
Needed for Saqlain's "standard per-client filters" (Growth Lab never Texas). There is no State filter today and `state` is free text.
- Add `state_id text` canonical column (US two-letter code from full names and codes; null when unknown), `normalizeState()` in TS, written by import, the Clay endpoint and a one-time TS backfill (same pattern as `lib/import/backfill-canonical-columns.ts`). Btree index.
- Add include/exclude State filter and facet to the six RPCs, fast path and filter slips.
- Verify: Texas exclude removes all `TX` rows; facet counts match a direct count.

**1.9 Docs. Effort S.**
- ADR `docs/adr/0007-classification-store.md` (long table + registry, why not columns, why not custom_data).
- `CONTEXT.md`: add Classification, Classification field, Blocklist, Page text; note "Source industry" vs "Industry".
- `docs/database-tables.md`: add the five new tables.
- A one-page handoff for Himanshi: endpoint, key, fields and values, sample bodies, the lookup step.

### Phase 2: tiering engine

Dropped by Saqlain on 16 Dec. Nothing to build. The classification filters plus the blocklist give strategists what they need to tier by hand.

### Phase 3: clean-up

**3.1 RLS and keys. Effort M. Risk high if done early.**
- First: Himanshi switches her "data bank check" (the anon-key read seen in `pg_stat_statements`) to `/api/internal/clay/lookup`, and any Clay "Post to Supabase" PATCH nodes to `/api/internal/clay/save`.
- Then: enable RLS, no policies, on the 14 inventory tables listed in `docs/database-tables.md` except `clients` (shared; ask the other system's owner first). The app uses the service role, so it is not affected.
- Then watch `pg_stat_statements` for anon calls for a few days; rotate the anon key only if needed.
- The 30 tables of the other system are not ours to change; flag them to their owner.
- Verify: anon `select` on companies returns 0 rows; the app's list, filters, import and push still work.

**3.2 Other tidy-ups. Effort S.**
- Drop unused `*_esp` functions.
- Drop `backup_about_us_url_20261216` after a month.
- Tags / source / client tidy-up (Himanshi P3) as its own ticket.

### Suggested build order and size

1.1, 1.2, 1.3, 1.4 first (about 2 days): unblocks Himanshi's write step. Then 1.6 blocklist (2 to 3 days), 1.5 filters (3 days), 1.7 (half a day), 1.8 (1 day), 1.9 alongside. Then 3.1 once Clay is moved.

## 5. Still open (the only things left to resolve)

Everything else in section 7 is built (sections 8 and 9). Each item has a default already built in, so an answer changes one rule. Rules live in the `clay_rules` table and `classification_fields.required_for_done`.

For Saqlain:

1. When a workflow runs again on a company that already has that classification, should the new answer replace the old one?
   - Why: Himanshi's rule "never overwrite an enriched company" would block on-demand runs and prompt fixes.
   - Default: the latest run wins for classification fields; profile fields (name, phone, description) are not overwritten once a company is done. Change: `update clay_rules set value='false' where key='replace_on_rerun'`.

2. Does the e-commerce qualification set Industry, and is a "Not a Fit" company "done"?
   - Why: Industry is the first filter strategists pick, and a Not a Fit company can never get the other four classifications.
   - Default: Qualified or Borderline sets Industry = e-commerce. Not a Fit leaves Industry empty and counts as done (so it is not re-run). Change: `clay_rules` keys `qualification_industry` and `not_qualified_counts_as_done`.

3. Where do the current client blocklists live, and which system knows when a meeting is booked?
   - Why: I need the Clay tables or CSVs to import, and the system that should call the booked-meeting webhook. Nothing is imported and nothing points at it.
   - Default: you share Clay table links or CSVs per client (Clients page, Blocklist button); the step that adds booked leads today is pointed at `POST /api/internal/blocklist`. Production env var to set then: `BLOCKLIST_WEBHOOK_SECRET`.

4. Saved per-client rules (Growth Lab never Texas, DTCo and Acceler8 never CBD), or just the filters?
   - Why: saved rules are a new feature (a few more days).
   - Default: filters only (State, Niche include/exclude, Hide blocklisted for client).

5. Copy the 33 old `niche` names ("Food & Drinks", "Personal Injury") into the new niche tags?
   - Why: without it the new Niche filter is empty until Clay has classified a list; with it each old name needs a mapping.
   - Default: no copy. The old field is labelled "List niche".

6. Is the sports niche "Sports, Fitness, Outdoors & Recreation" or narrowed to "Sports Equipment" (Khizar's ask)?
   - Why: Clay sends the name, and the registry stores it.
   - Default: Himanshi's wording as listed.

7. Does a services or SaaS qualification exist, and does it set Industry the same way?
   - Why: the Industry rule is only defined for e-commerce.
   - Default: e-commerce only; other industries write Industry from their own workflow.

8. Should "needs review" be a stored sales-channel value (the spec says do not guess "own-site only")?
   - Why: the listed choices have four channels and no review state.
   - Default: no value; Clay leaves the field empty when unconfirmed.

9. Should the people list, people filters and people exports get the classification, State, blocklist and enriched filters too?
   - Why: only the companies list is done (three more filter RPCs on the people side). Pushes for a client already skip blocklisted people.
   - Default: companies only for now; people is about 2 days.

10. Page text retention: keep every page text forever?
    - Why: up to 16,000 characters per company is about 6 GB at 400k companies, and we had a disk problem on 15 Oct.
    - Default: keep, no purge; add a retention job only if disk grows.

For Himanshi:

11. Is the field-name mapping in section 9 OK (existing columns keep their names; the Clay endpoint accepts her standard names as aliases)?
    - Why: renaming `website_url`, `linkedin_url`, `country` would break the app, imports and pushes.
    - Default: mapped, not renamed.

12. Do you want people columns in the standard set too?
    - Why: her section 4 lists company fields only, so no people columns were added.
    - Default: none until she sends a list.

13. Which route will Clay use: the app endpoints `/api/internal/clay/*`, or the direct Supabase `rpc/clay_save_company`?
    - Why: both run the same rules and classifications. Only the endpoint keeps the filter columns `industry_id`, `country_id`, `source_tokens` in sync (the direct call does not), and RLS cannot go on while Clay holds a Supabase key.
    - Default: endpoints; the direct call keeps working meanwhile.

14. Is the public-key lookup `select domain, custom_data from companies where domain = ...` the "data bank check", and does any other Clay step read or write Supabase directly?
    - Why: those calls stop working when RLS goes on, so they must move first.
    - Default: yes; Clay switches to `/api/internal/clay/lookup`.

15. One combined page text per company, or one per URL?
    - Why: one row per company or per page.
    - Default: one combined text per company with the scraped URLs (`page_text`, `scraped_urls`).

For Moiz (rollout):

16. Who points Clay at the endpoints, and when?
    - Why: nothing calls them yet.
    - Default: Himanshi, once Moiz gives her `CLAY_WRITE_SECRET` (vault; set in Vercel Production) and the setup note. RLS goes on afterwards (step 3.1).

17. Merge the PR when reviewed.
    - Why: all SQL is already applied to production; the routes and screens go live on merge.
    - Default: Moiz merges after review.

## 6. Decided already

- "Done" = all five classifications present: qualification, offering model, buyer model, niche tags (at least one), sub-business model (ownership, sales channel, revenue model). Himanshi's plan, 16 Dec; answers old Q1.
- Sub-niches are parked: no sub-niche field in the data bank for now (answers old Q15). Strategists narrow by a client-specific workflow on companies already tagged with the parent niche.
- Standard profile columns for companies are real columns (answers old Q12). People columns: none requested.
- Write key (was Q6): Clay calls the data bank endpoints with its own secret (`CLAY_WRITE_SECRET`, header `x-clay-key`); it never holds a Supabase key. RLS goes on after Clay has moved to the endpoints (Moiz, 16 Dec).
- Niche list: we seed Himanshi's 21 niches (Moiz, 16 Dec). Saqlain's 4 Dec list of 20 is close but not identical (it renames some, drops Collectibles and Religious, splits Print on demand and Digital products), so shout if the 20 should win instead.

## 7. What we can build before any answers

Most of Phase 1 does not depend on the questions. The answers only change a few rules, not the structure.

- Can build now: the classification store and the list of allowed fields and values, the 21-niche reference list, multi-tag niches with confidence and date, page text + scraped_at storage, the blocklist table + CSV import + "hide blocklisted for client" filter + push check, the Clay lookup/save endpoint with its own secret, the State filter, and the fix so Clay writes keep industry_id, country_id and source_tokens in sync.
- Waits on an answer: which classifications mean "done" (Q1), replace-vs-keep on re-runs (Q2), what qualification writes for Not a Fit (Q3), importing the real blocklists and pointing the booked-meeting webhook (Q4), saved per-client rules (Q5), switching RLS on (Q6, Q8), back-filling old niche values (Q7), page text shape (Q9). Each has a default, so the build can go ahead on the defaults and change one rule later if the answer differs.

## 8. Built on 16 Dec

Branch `feat/classification-blocklist` (PR to main, not merged). All SQL is additive and already applied to production `swfykpknnfunpapzoudn`.

- Classification store: `classification_fields`, `classification_values`, `company_classifications` (confidence, classified_at, source, pipeline_version) and `company_page_text`, seeded with industry, qualification, the e-commerce axes (exact choices), Himanshi's 21 niches, services categories, niches and legal sub-niches. RLS on, no policies. (`lib/data/classifications.sql`)
- Functions: `normalize_domain`, `clay_save_classification` (labels, slugs or aliases accepted; "done" rule read from the registry), `clay_save_page_text`, `clay_lookup_company`. (`lib/data/clay-classifications.sql`)
- Clay endpoints under `/api/internal/clay/`: `lookup`, `save` (one item or up to 100), `page-text`, `schema`, header `x-clay-key`, reachable without a session through the existing `/api/internal` rule in `proxy.ts`. `save` maps Himanshi's names and computes `industry_id`, `country_id`, `source_tokens` (ADR 0001). Rules that wait on open questions are in the `clay_rules` table.
- Blocklist: `client_blocklist` + `blocklist_upsert` (free-mail refused, idempotent), a CSV import / add / remove / search drawer on the Clients page, the booked-meeting webhook `POST /api/internal/blocklist` (own secret `BLOCKLIST_WEBHOOK_SECRET`), a "Blocklist" filter (hide for client; also turns on when a client is picked in the push-status filter), and a push guard in the push worker (GHL and EmailBison, people and companies). Skips are logged to the server log, not shown on the job.
- Filters on the companies list: Classification (all registry fields, include/exclude, minimum confidence, facet counts), State (US codes via `normalize_state`, expression index), "List niche" and "Source industry" relabels. Two existing RPCs (`companies_matching_virtual_filters`, `company_push_status_counts`) got one predicate block each; facet counts come from `company_classification_facets`.
- Verified: typecheck, lint on touched files, 6 unit tests, live checks on test domains (auth refused, lookup, save, batch, bad value, page text, Not a Fit, webhook, free-mail skip, include/exclude/AND/min-confidence, State, blocklist hide, push guard). All test rows deleted (0 left).
- Performance finding: the existing RPC path takes about 6.6 s on the full table for any filter (a country filter alone measured 6.6 s). Two classification includes took about 4 s with 12% and 8% coverage (seeded in a rolled-back transaction), so they are no slower than today, but the 2 s target is not met by this path. Classification facet counts take about 7 s per scan and load after the list. A faster list needs the DB-side pagination work already on record.
- Not built: people-side filters and exports, RLS, real blocklist imports, back-fill of old niches, saved per-client rules, tiering.

### Round 2 (17 Dec, from Himanshi's updated plan)

- Enriched filters and columns (urgent: she could not find her 10 test companies): the companies list has Enriched (yes / no / any), Enriched at (from / to) and Pipeline version filters (filter bar, "Enriched" button), and Enriched, Enriched at and Pipeline version columns in the table. The company record has an Enrichment card (enriched, date, version, page text, every classification with confidence) and a Profile extras card. Checked read-only against her 10 rows: Enriched = yes returns exactly those 10 (mejuri, article, graza, skiphop, roguefitness, allbirds, anker, glossier, ritual, barkbox), the 16 Dec date range returns 10, 17 Dec onward returns 0. (`lib/data/enriched-filters.sql`)
- "Done" = all five: `required_for_done` is true for qualification, offering model, buyer model, niche tags (at least one) and ownership + sales channel + revenue model. A Not a Fit company counts as done. `enriched` is set the moment a company is done. `clay_lookup_company` now returns `missing` (what is still needed).
- Sub-niches parked: the `sub_niche` field is inactive (seed rows kept), so it is hidden from the filters, `/schema` and writes.
- Profile columns added as real columns on `companies` (the others already existed): `categories`, `products_services`, `extra_emails`, `facebook_url`, `instagram_url`, `twitter_url`, `estimated_monthly_sales`, `estimated_yearly_sales`, `monthly_visits`, `installed_apps`, `installed_apps_count`. No backfill. No filters.
- One code path (option a): `clay_save_company` (the direct Supabase route) now accepts the classification keys inside `p_fields` and runs them through the same function as the app endpoint, which now just calls `clay_save_company`. Pipeline names accepted: `qualification_status` / `qualification`, `offering_model`, `buyer_model`, `ownership`, `sales_channel`, `revenue_model`, `niche_tags`, `page_text`; `niche_status`, `niche_low_conf`, `needs_review`, `row_cost_usd` go to `custom_data`. A bad classification value is reported under `classification.errors` and the rest of the save still happens (a wrong niche name drops all niche tags of that call). The old text column `niche` stays writable under its own name. The direct route does not compute `industry_id`, `country_id`, `source_tokens` (question 13).
- Rules moved into the `clay_rules` table (replace on re-run, qualification to Industry, default industry, Not a Fit counts as done), so the endpoint and the direct route cannot disagree. `lib/clay/rules.ts` now only holds the batch size.
- Field-name mapping (existing columns are not renamed): section 9.
- Verified: classification save through the direct function inside a rolled-back transaction (all five, Not a Fit, bad niche, page text, extras), then live through `/save` and `/lookup` on a test domain (all five written, `enriched` true, canonical columns set, sub_niche refused), then deleted (0 test rows left, her 10 untouched).

### Round 3 (17 Dec, Saqlain's answers)

Branch `feat/saqlain-answers`. SQL applied to production: `legacy-niche-backfill.sql`, `answers-clay-functions.sql`,
`blocklist-reasons.sql`, `people-filters.sql`.

- Q1 (latest run wins): already true for classification keys on an enriched company; the response now says which part was
  skipped (`skipped: ["profile"]`). Checked in a rolled-back test.
- Q2, Q4, Q6, Q8, Q10: no change (defaults confirmed). Q11 to Q15 are Himanshi's.
- Q3: blocklist webhook reasons meeting_booked, threat, wrong_number; blocklist rows can be keyed by free-mail email or phone;
  reason shown in the drawer; push guard honours email and phone rows. Payload doc: `docs/features/blocklist-webhook.md`.
- Q5: 393,918 companies got a niche tag copied from the old "List niche" (source `legacy_niche`, confidence 0.5); four niche
  values added to the registry; the tagger overrides them and they never count toward "done".
- Q7: the qualification to Industry rule works for any industry (`workflow_industry` in the save payload).
- Q9: the People list, filters, exports and push selection have the Classification, State, Blocklist, Enriched, Enriched at and
  Pipeline version filters, read from the person's company.

## 9. Field-name mapping (Clay standard name to data bank column)

The endpoint `/api/internal/clay/save` accepts the left name and writes the right column. The direct function `rpc/clay_save_company` takes the right-hand column names only (plus the classification keys above).

| Clay name | Data bank column |
|---|---|
| company_name | company_name |
| website, company_website | website_url |
| company_linkedin_url | linkedin_url |
| company_country | country (also sets country_id) |
| company_city, company_state | city, state |
| company_phone, company_description | phone, description |
| industry, company_industry | industry (also sets industry_id) |
| employees, company_employees | employee_count |
| emails | extra_emails |
| facebook, instagram, twitter | facebook_url, instagram_url, twitter_url |
| est_monthly_sales, est_yearly_sales | estimated_monthly_sales, estimated_yearly_sales |
| visits | monthly_visits |
| categories, products_services, technologies | same name |
| installed_apps, installed_apps_count | same name (apps as a list of {name, url}) |
| source | source (also sets source_tokens) |
| qualification_status, qualification | classification: qualification (label, confidence) |
| offering_model, buyer_model, ownership, sales_channel, revenue_model | classification, same name (+ `<name>_confidence`) |
| niche_tags | classification: niche (several, each with confidence) |
| page_text, scraped_urls, scraper | page text store |
| niche_status, niche_low_conf, needs_review, row_cost_usd | custom_data |
| enriched, enriched_at, pipeline_version | set by the system when a company is done; `pipeline_version` is the value sent with the save |
