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
