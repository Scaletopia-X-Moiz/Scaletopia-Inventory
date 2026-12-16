# 0007: Classifications live in a long table with a registry

Date: 2026-12-16. Status: accepted.

## Context

Saqlain wants industry, qualification, offering and buyer model, ownership, sales channel, revenue
model and several niche tags per company to be real, filterable fields, each with a confidence and a
date, and wants other industries (services, SaaS) to add their own fields without re-architecting.
The existing homes do not fit: `custom_data` is JSON and slow to filter, `companies.niche` holds one
old list name, and `companies.industry` holds the provider's text.

## Decision

- One long table `company_classifications (company_id, field_key, value, confidence, classified_at,
  source, pipeline_version)`, with a registry (`classification_fields`, `classification_values`)
  that lists the allowed fields and values. A composite foreign key stops names drifting.
- A new industry adds registry rows, not columns. Multi-value fields (niche) are several rows.
- Filtering is index-backed: `idx_company_classifications_field_value`. The Companies list routes to
  the SQL path when a classification filter is active (the same rule virtual filters use).
- Page text is a separate 1:1 table so the 700 MB `companies` table never carries 16 KB blobs.
- Writes come from Clay only through the app endpoints under `/api/internal/clay/`, which hold their
  own secret and keep `industry_id`, `country_id` and `source_tokens` in sync (ADR 0001).
- No table is named `niches` (the other system owns it).

## Consequences

- A single-company read needs a join or a lookup call; list columns are filled per page.
- Rules that wait on open questions are single values: `classification_fields.required_for_done`
  ("done": all five classifications) and the `clay_rules` table (replace on re-run, Not a Fit handling).
  Both write paths (the app endpoint and the direct `clay_save_company` function) read them.
- `company_filter_options` and the people RPCs are not patched; classification facet counts come from
  `company_classification_facets`.

## 17 Dec answers (Saqlain)

- **Q1 latest run wins.** Re-running a classification replaces it, also on an enriched company. `clay_save_company`
  protects profile columns once a company is enriched (unless `p_force`) but always writes classification keys and
  page text; the response says `skipped: ["profile"]` when the profile part was skipped.
- **Q5 old niche names are copied, then overridden.** The 33 values of `companies.niche` became niche tags with
  `source = 'legacy_niche'` and confidence 0.5 (`lib/data/legacy-niche-backfill.sql`). The tagger replaces them (a niche
  write deletes every row of the field first); they do not count toward "done" (`clay_missing_fields` ignores them);
  the Niche classification filter matches them. `companies.niche` itself is untouched.
- **Q7 the industry rule is industry-extensible.** A Qualified or Borderline verdict sets Industry to the industry of
  the calling workflow (`workflow_industry` or `qualification_industry` in the save payload; default
  `clay_rules.default_industry`, e-commerce). Rule: `clay_rules.qualification_sets_industry`. Not a Fit leaves Industry empty
  and counts as done. Services and SaaS follow the same rules once their Clay workflows exist.
- **Q9 people get the same filters.** Classification, State, Blocklist, Enriched, Enriched at and Pipeline version on the
  People list, filters, exports and push selection, all read from the person's linked company
  (`lib/data/people-filters.sql`). Same URL params as Companies. Facet counts for people come from
  `person_classification_facets`; the existing people facets (`person_filter_options`) are not narrowed by the new
  filters, same as companies.
- **Q3 blocklist reasons.** The webhook takes `reason` = meeting_booked (default), threat or wrong_number
  (`lib/data/blocklist-reasons.sql`, `docs/features/blocklist-webhook.md`). A row can now be keyed by a free-mail email
  address or a phone number as well as a domain, and the push guard honours all three.
