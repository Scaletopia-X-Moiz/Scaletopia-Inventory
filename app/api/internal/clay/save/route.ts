import { requireClayKey } from "@/lib/clay/auth";
import { MAX_BATCH } from "@/lib/clay/rules";
import { saveOne, type ClaySaveItem } from "@/lib/clay/save";
import { logActivity } from "@/lib/activity/log";
import { invalidateCompaniesListCache } from "@/lib/data/companies";
import { invalidatePeopleListCache } from "@/lib/data/people";

export const dynamic = "force-dynamic";

/** Clay write path. Header `x-clay-key: <CLAY_WRITE_SECRET>`. Body is one item or an array of up
 * to MAX_BATCH items: {domain, classification?: {field, values}, fields?, mark_enriched?,
 * pipeline_version?, source?, force?}. Whitelisted in proxy.ts (/api/internal). */
export async function POST(request: Request): Promise<Response> {
  const denied = requireClayKey(request);
  if (denied) return denied;

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return Response.json({ error: "Invalid JSON body" }, { status: 400 });
  }
  const items = (Array.isArray(body) ? body : [body]) as ClaySaveItem[];
  if (items.length === 0 || items.length > MAX_BATCH || items.some((i) => typeof i !== "object" || i === null)) {
    return Response.json({ error: `Send one item or an array of 1 to ${MAX_BATCH} items` }, { status: 400 });
  }

  const results = [];
  for (const item of items) results.push(await saveOne(item));
  invalidateCompaniesListCache();
  invalidatePeopleListCache();

  const failed = results.filter((r) => !r.ok).length;
  await logActivity("clay.save", { count: results.length, failed }, { id: null as unknown as string, email: "clay" });
  return Response.json(Array.isArray(body) ? { results } : results[0], {
    status: failed === results.length ? 422 : 200,
  });
}
