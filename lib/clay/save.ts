import { supabaseAdmin } from "@/lib/supabase/admin";
import { normalizeCountry } from "@/lib/data/country";
import { normalizeIndustry } from "@/lib/data/industry";
import { normalizeSourceTokens } from "@/lib/data/source";
import { DEFAULT_WORKFLOW_INDUSTRY, QUALIFICATION_INDUSTRY_RULE, REPLACE_ON_RERUN } from "@/lib/clay/rules";

/** Himanshi's standard names -> companies columns (plan 1.4). Anything else must already be a
 * real companies column; the SQL function rejects unknown names. */
const FIELD_ALIASES: Record<string, string> = {
  website: "website_url",
  company_linkedin_url: "linkedin_url",
  company_country: "country",
};

/** Computed columns (ADR 0001): never accepted from the caller, always derived here. */
const COMPUTED = new Set(["industry_id", "country_id", "source_tokens"]);

export interface ClaySaveItem {
  domain?: string;
  classification?: { field?: string; values?: unknown; industry?: string };
  fields?: Record<string, unknown>;
  mark_enriched?: boolean;
  pipeline_version?: string;
  source?: string;
  force?: boolean;
}

export interface ClaySaveResult {
  domain: string | null;
  ok: boolean;
  status?: string;
  error?: string;
  steps?: unknown[];
}

/** Maps aliases and adds the canonical filter columns (country_id, industry_id, source_tokens)
 * whenever their raw fields are present, so ADR 0001 stays true for Clay writes. */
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

async function rpc(fn: string, args: Record<string, unknown>) {
  const { data, error } = await supabaseAdmin.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data;
}

export async function saveOne(item: ClaySaveItem): Promise<ClaySaveResult> {
  const domain = typeof item.domain === "string" ? item.domain : null;
  if (!domain) return { domain: null, ok: false, error: "domain is required" };
  const steps: unknown[] = [];
  try {
    const hasFields = item.fields && Object.keys(item.fields).length > 0;
    if (hasFields || item.mark_enriched) {
      steps.push(
        await rpc("clay_save_company", {
          p_domain: domain,
          p_fields: buildCompanyFields(item.fields ?? {}),
          p_mark_enriched: item.mark_enriched === true,
          p_pipeline_version: item.pipeline_version ?? null,
          p_force: item.force === true,
        })
      );
    }
    const c = item.classification;
    if (c) {
      if (!c.field || c.values == null) throw new Error("classification needs field and values");
      const values = Array.isArray(c.values) ? c.values : [c.values];
      const mode = REPLACE_ON_RERUN ? "replace" : "keep";
      const call = (field: string, vals: unknown[]) =>
        rpc("clay_save_classification", {
          p_domain: domain,
          p_field: field,
          p_values: vals,
          p_source: item.source ?? "clay",
          p_pipeline_version: item.pipeline_version ?? null,
          p_mode: mode,
        });
      const verdict = await call(c.field, values);
      steps.push(verdict);
      // Q3 rule: a general qualification verdict can set Industry (lib/clay/rules.ts).
      if (c.field === "qualification" && (c.industry ?? DEFAULT_WORKFLOW_INDUSTRY) === "ecommerce") {
        const first = values[0];
        const raw = typeof first === "object" && first !== null ? (first as { value?: string }).value : String(first);
        const slug = String(raw ?? "").toLowerCase().replace(/[^a-z]+/g, "_").replace(/^_|_$/g, "");
        const key = slug === "not_a_fit" ? "not_qualified" : slug;
        const industry = QUALIFICATION_INDUSTRY_RULE[key];
        if (industry) {
          const conf = typeof first === "object" && first !== null ? (first as { confidence?: number }).confidence : undefined;
          steps.push(await call("industry", [{ value: industry, confidence: conf ?? null }]));
        }
      }
    }
    return { domain, ok: true, status: "saved", steps };
  } catch (e) {
    return { domain, ok: false, error: e instanceof Error ? e.message : String(e), steps };
  }
}
