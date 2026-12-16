import { supabaseAdmin } from "@/lib/supabase/admin";
import type { ClassificationField } from "@/lib/data/classification-shared";

export * from "@/lib/data/classification-shared";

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
