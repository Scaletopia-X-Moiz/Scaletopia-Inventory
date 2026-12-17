# Clay endpoints

Clay talks to the data bank through these routes (plan questions 11 to 15, defaults taken). All are `POST` (schema is
`GET`), reachable without a session, and need the header `x-clay-key: <CLAY_WRITE_SECRET>` (401 without it).
Base URL `https://databank.scaletopia.io`.

| Route | Use |
|---|---|
| `/api/internal/clay/lookup` | The "data bank check". Body `{"domain": "acme.com", "include_page_text": false}`. Returns `found`, `id`, `custom_data`, `enriched`, `enriched_at`, `pipeline_version`, `missing`, `classifications`, `page_text_present`, `scraped_at`. Replaces the direct `select domain, custom_data from companies`. |
| `/api/internal/clay/save` | Save one company (object) or up to 100 (array). Profile columns and classifications in one call. |
| `/api/internal/clay/page-text` | Save only the page text. Body `{"domain", "text", "urls": [], "scraper"}`. One combined text per company, a new call replaces the old one. |
| `/api/internal/clay/schema` | `GET`. The allowed classification fields and values. |

`save` body:

```json
{
  "domain": "acme.com",
  "pipeline_version": "ecom-v1.2",
  "mark_enriched": true,
  "fields": {
    "company_name": "Acme",
    "website": "https://acme.com",
    "company_country": "United States",
    "est_monthly_sales": 13953999.99,
    "qualification_status": "Qualified",
    "qualification_confidence": 0.9,
    "offering_model": "Product only",
    "buyer_model": "D2C",
    "ownership": "Own-brand",
    "sales_channel": "Own-site only",
    "revenue_model": "One-time purchase",
    "niche_tags": [{"value": "Pets & Pet Supplies", "confidence": 0.8}],
    "page_text": "combined text of the scraped pages",
    "scraped_urls": ["https://acme.com/", "https://acme.com/about"]
  }
}
```

Field names: existing columns keep their names (`website_url`, `linkedin_url`, `country`); Himanshi's standard names
(`website`, `company_country`, `est_monthly_sales`, ...) are accepted as aliases (table in
`docs/plans/2026-12-16-saqlain-phase1-plan.md`, section 9). No people columns in the standard set. A company that is
already enriched keeps its profile fields unless `"force": true`; the response lists what was skipped.

Fallback only: the direct Supabase call `rpc/clay_save_company(p_domain, p_fields, p_mark_enriched, p_pipeline_version,
p_force)` runs the same rules but does not fill `industry_id`, `country_id`, `source_tokens`, and it blocks turning
RLS on, so Clay should use the routes above.
