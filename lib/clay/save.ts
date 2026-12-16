import { supabaseAdmin } from "@/lib/supabase/admin";
import { normalizeCountry } from "@/lib/data/country";
import { normalizeIndustry } from "@/lib/data/industry";
import { normalizeSourceTokens } from "@/lib/data/source";

/** Himanshi's standard names -> companies columns. The mapping table is documented in the plan
 * (docs/plans/2026-12-16-saqlain-phase1-plan.md) and in the Clay setup note. Anything not listed
 * here must already be a real companies column; the SQL function rejects unknown names. */
export const FIELD_ALIASES: Record<string, string> = {
  website: "website_url",
  company_website: "website_url",
  company_linkedin_url: "linkedin_url",
  company_country: "country",
  company_city: "city",
  company_state: "state",
  company_phone: "phone",
  company_description: "description",
  company_industry: "industry",
  employees: "employee_count",
  company_employees: "employee_count",
  emails: "extra_emails",
  facebook: "facebook_url",
  instagram: "instagram_url",
  twitter: "twitter_url",
  est_monthly_sales: "estimated_monthly_sales",
  est_yearly_sales: "estimated_yearly_sales",
  visits: "monthly_visits",
  installed_apps_urls: "installed_apps",
};

/** Computed columns (ADR 0001): never accepted from the caller, always derived here. */
const COMPUTED = new Set(["industry_id", "country_id", "source_tokens"]);

export interface ClaySaveItem {
  domain?: string;
  classification?: { field?: string; values?: unknown; industry?: string };
  classifications?: { field?: string; values?: unknown }[];
  /** Industry the calling qualification workflow belongs to (ecommerce, services, saas). A Qualified
   * or Borderline verdict sets Industry to it; default is clay_rules.default_industry. */
  workflow_industry?: string;
  qualification_industry?: string;
  fields?: Record<string, unknown>;
  mark_enriched?: boolean;
  pipeline_version?: string;
  force?: boolean;
}

export interface ClaySaveResult {
  domain: string | null;
  ok: boolean;
  error?: string;
  result?: unknown;
}

/** Maps aliases and adds the canonical filter columns (country_id, industry_id, source_tokens)
 * whenever their raw fields are present, so ADR 0001 stays true for Clay writes. Classification
 * keys (qualification_status, niche_tags, page_text, ...) pass through untouched: the SQL function
 * clay_save_company routes them. */
export function buildCompanyFields(input: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(input)) {
    if (COMPUTED.has(k)) continue;
    out[FIELD_ALIASES[k] ?? k] = v;
  }
  if (typeof out.country === "string") out.country_id = normalizeCountry(out.country)?.id ?? null;
  if (typeof out.industry === "string") out.industry_id = normalizeIndustry(out.industry)?.id ?? null;
  if (typeof out.source === "string") out.source_tokens = normalizeSourceTokens(out.source);
  return out;
}

/** The one write path: everything goes through the SQL function clay_save_company, so this
 * endpoint and a direct rpc/clay_save_company call apply the same rules (lib/data/clay-pipeline-v2.sql,
 * rules in the clay_rules table). */
export async function saveOne(item: ClaySaveItem): Promise<ClaySaveResult> {
  const domain = typeof item.domain === "string" ? item.domain : null;
  if (!domain) return { domain: null, ok: false, error: "domain is required" };
  try {
    const fields = buildCompanyFields(item.fields ?? {});
    const list: unknown[] = [...(item.classifications ?? [])];
    if (item.classification) list.push({ field: item.classification.field, values: item.classification.values });
    if (list.length) fields.classifications = list;
    const wf = item.workflow_industry ?? item.qualification_industry ?? item.classification?.industry;
    if (wf) fields.workflow_industry = wf;
    const { data, error } = await supabaseAdmin.rpc("clay_save_company", {
      p_domain: domain,
      p_fields: fields,
      p_mark_enriched: item.mark_enriched === true,
      p_pipeline_version: item.pipeline_version ?? null,
      p_force: item.force === true,
    });
    if (error) return { domain, ok: false, error: error.message };
    return { domain, ok: true, result: data };
  } catch (e) {
    return { domain, ok: false, error: e instanceof Error ? e.message : String(e) };
  }
}
