# Context: Scaletopia Inventory

The ubiquitous language for the data-inventory domain. Terms here are meaningful
to domain experts, not implementation details.

## Glossary

### Canonical value
The normalized, deduplicated form of a raw enrichment field, produced by the
app's `normalize*()` functions (`normalizeCountry`, `normalizeIndustry`,
`normalizeSourceTokens`). Raw data arrives with casing variants, aliases, and
delimiter conventions (e.g. `United States` / `united states` → `US`;
`aiark-api` / `Ai Ark` → `aiark`). The canonical value is what the UI filters,
facets, and groups by. **TypeScript is the single source of truth** for how a
raw value becomes canonical.

### Canonical column
A persisted copy of a canonical value, stored on the row so Postgres can filter
and aggregate on it directly instead of the app re-normalizing every row:
- `country_id` — single canonical country (e.g. `US`)
- `industry_id` — single canonical industry key
- `source_tokens` — `text[]` of canonical source tokens (source is
  **multi-valued**: one raw string splits into several tokens, unlike country
  and industry which are single-valued)

Canonical columns are a cache of the TS `normalize*()` output, written by the
app on every write and backfilled once. They are never the source of truth —
if they disagree with what `normalize*()` would produce, the column is stale.

### Facet
A count of matching rows per canonical value within a filter dimension (niche,
source, industry, country, email status, phone type), shown in the filter UI.
Each facet's own count **excludes its own filter** but is scoped by every other
active filter, so picking one Source value doesn't zero out the other Source
options.

### Enrichment field
A key inside the `custom_data` JSONB, campaign-specific and different for every
campaign (e.g. `lead_score`, `specialties`, `qualificationStatus`). Distinct
from a **canonical column**: enrichment fields are raw, unnormalized, and never
promoted to a real database column.
_Avoid_: custom field (that means a GHL field), attribute.

### Virtual column
A view-only column over one **enrichment field**, added to the Companies or
People table on demand. It exists only in the interface state — never in the
Supabase schema, and `custom_data` is never modified. Its purpose is to let the
user **filter** the full result set on an enrichment field, then export or push
the narrowed set. Removed from view (not from data) after a push/export.
_Avoid_: computed column, derived column.

### Filterable type
The interpretation a virtual column applies to an enrichment field's values,
which selects the operator set and the SQL shape: **Text / Number / Boolean /
List / Date**. Because the same key can hold different shapes across rows, the
type is **inferred by sampling** the dominant shape and is user-overridable — it
is a property of the key *most of the time*, not a schema fact.

### Push action
A user-triggered operation that sends selected People to an external platform and
records the result in `platform_pushes`. Not all platforms have the same shape:
GHL has **one** push action ("Push to GHL", create-or-update contact + tag).
EmailBison has **two independent** push actions — "Add to EmailBison" (create-or-update
lead in the workspace) and "Add to Campaign" (attach an existing/auto-created lead to a
chosen campaign) — mirroring Clay's own two separate EmailBison enrichments rather than
being collapsed into one combined button. "Add to Campaign" silently runs "Add to
EmailBison" first for anyone missing a `platform_pushes` row, so it never requires the
other action to have been run manually first.

### Companies-table push
Triggering a **GHL** push action from the Companies table is not a distinct code
path — it resolves to running the same People-table push action against every
Person linked to the selected/filtered Company rows; there is no "company-level
GHL contact".

**EmailBison** is different since docs/adr/0005-company-native-emailbison-push.md
(superseding an earlier "resolves to linked People" decision): a Companies-table
EmailBison push (either "Add to EmailBison" or "Add to Campaign") pushes each
matched **Company** as its own EmailBison lead — `company` = the company's own
brand/company name, `email` = the company's own `companies.email` — with its own
dedup (`platform_pushes.company_id`) and `companies.pushed_to_emailbison` flag,
mirroring exactly how a Person is pushed. A Company with no email of its own is
skipped, the same way an emailless Person is skipped. This is independent of
whether the company's linked People have been pushed via the People-table
EmailBison push.

### Import job
A queued, durable, resumable import of one CSV into one or two target tables
(its **stages**: companies, then people for a company-sync import). Confirming
an import enqueues it and returns immediately; a background worker processes it
in resumable ticks and writes one `import_history` row per finished stage. At
most one Import job runs at a time (queued jobs wait their turn, FIFO). Separate
from a **Push job** (`push_jobs`), which pushes existing People/Companies to
GHL/EmailBison — the two queues never block each other. See
docs/adr/0006-import-job-queue.md.

### Empty (enrichment value)
For filtering purposes, an enrichment value counts as empty when it is `null`,
`""`, whitespace-only, an empty array, the sentinel `"-"`, or an **unrendered
Clay template** (`"{{ ... }}"`). "is empty" / "is not empty" operators and the
value picker all use this normalized definition, so placeholder junk never reads
as real data.

### Classification
A structured, filterable fact about a company, stored once and shared by every client: Industry,
Qualification, Offering Model, Buyer Model, Ownership, Sales channel, Revenue model, Category, Niche
(several allowed), Sub-niche. Each value carries a confidence and a classified date. Lives in
`company_classifications`, with the allowed fields and values in `classification_fields` and
`classification_values` (the **Classification field** registry). Not the same as the old
`companies.industry` (provider text, shown as **Source industry**) or `companies.niche` (one old
list name, shown as **List niche**). See docs/adr/0007-classification-store.md.

### Blocklist
Per client, who we must not prospect for that client: domains (existing customers, booked meetings,
imported do-not-contact lists), plus free-mail email addresses and phone numbers (wrong numbers).
Each row has a reason: meeting booked, threat, wrong number, imported or manual. Stored in
`client_blocklist`, filled from the Clients page, by CSV or by the blocklist webhook. The Companies and
People lists can hide a client's blocklisted records and every push for that client skips them.
Free-mail domains (gmail.com etc.) are never blocklisted as a domain; the address itself can be.

### Legacy niche
A niche tag copied from the old list name (`companies.niche`, **List niche**) with source
`legacy_niche` and confidence 0.5. A starting point only: the niche tagger replaces it, and it does
not count toward "done". The Niche classification filter matches it.

### Page text
The scraped website text for a company (`company_page_text`), kept so a workflow can reuse it
instead of scraping again. Stored with the date it was scraped.
