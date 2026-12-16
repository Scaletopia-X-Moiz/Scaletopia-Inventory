import { supabaseAdmin } from "@/lib/supabase/admin";

export interface ClassificationValue {
  value: string;
  label: string;
  parentValue: string | null;
  industry: string | null;
  tag: string | null;
  definition: string | null;
}

export interface ClassificationField {
  key: string;
  label: string;
  industry: string | null;
  multi: boolean;
  requiredForDone: boolean;
  values: ClassificationValue[];
}

/** One field's selection in a filter: values to include / exclude. */
export interface ClassificationFieldFilter {
  include: string[];
  exclude: string[];
}

/** Classification filter: field key -> selection, plus an optional minimum confidence applied to
 * includes. */
export interface ClassificationFilter {
  fields: Record<string, ClassificationFieldFilter>;
  minConfidence?: number;
}

export const CLS_PARAM_PREFIX = "cls.";
export const CLS_CONF_PARAM = "clsconf";

/** URL: `cls.<field>=value` (include), `cls.<field>_exclude=value`, `clsconf=0.7`. */
export function parseClassificationParams(sp: URLSearchParams): ClassificationFilter | undefined {
  const fields: Record<string, ClassificationFieldFilter> = {};
  for (const name of new Set(sp.keys())) {
    if (!name.startsWith(CLS_PARAM_PREFIX)) continue;
    const rest = name.slice(CLS_PARAM_PREFIX.length);
    const exclude = rest.endsWith("_exclude");
    const key = exclude ? rest.slice(0, -"_exclude".length) : rest;
    if (!/^[a-z_]+$/.test(key)) continue;
    const entry = (fields[key] ??= { include: [], exclude: [] });
    const list = exclude ? entry.exclude : entry.include;
    for (const v of sp.getAll(name)) if (!list.includes(v)) list.push(v);
  }
  const active = Object.fromEntries(
    Object.entries(fields).filter(([, f]) => f.include.length || f.exclude.length)
  );
  if (Object.keys(active).length === 0) return undefined;
  const conf = Number(sp.get(CLS_CONF_PARAM));
  return {
    fields: active,
    minConfidence: sp.get(CLS_CONF_PARAM) && Number.isFinite(conf) && conf > 0 && conf <= 1 ? conf : undefined,
  };
}

/** The RPC payload value for `classification` (see lib/data/classification-filters.sql). */
export function classificationRpcPayload(f: ClassificationFilter | undefined): unknown[] | undefined {
  if (!f) return undefined;
  return Object.entries(f.fields).map(([field, sel]) => ({
    field,
    include: sel.include,
    exclude: sel.exclude,
    minConfidence: f.minConfidence ?? null,
  }));
}

export async function getClassificationRegistry(): Promise<ClassificationField[]> {
  const [fields, values] = await Promise.all([
    supabaseAdmin.from("classification_fields").select("*").eq("active", true).order("sort"),
    supabaseAdmin.from("classification_values").select("*").order("sort"),
  ]);
  if (fields.error) throw fields.error;
  if (values.error) throw values.error;
  return (fields.data ?? []).map((f) => ({
    key: f.key,
    label: f.label,
    industry: f.industry,
    multi: f.multi,
    requiredForDone: f.required_for_done,
    values: (values.data ?? [])
      .filter((v) => v.field_key === f.key)
      .map((v) => ({
        value: v.value,
        label: v.label,
        parentValue: v.parent_value,
        industry: v.industry,
        tag: v.tag,
        definition: v.definition,
      })),
  }));
}
