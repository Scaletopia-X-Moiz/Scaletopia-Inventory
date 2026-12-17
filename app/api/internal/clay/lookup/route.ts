import { requireClayKey } from "@/lib/clay/auth";
import { supabaseAdmin } from "@/lib/supabase/admin";

export const dynamic = "force-dynamic";

/** The Clay data bank check (replaces the direct select of domain, custom_data). Header `x-clay-key`. Body {domain, include_page_text?}. Returns
 * {found, id, domain, custom_data, enriched, classifications: {field: [{value, confidence, classified_at}]},
 * page_text_present, scraped_at, page_text?}. */
export async function POST(request: Request): Promise<Response> {
  const denied = requireClayKey(request);
  if (denied) return denied;
  let body: { domain?: string; include_page_text?: boolean };
  try {
    body = await request.json();
  } catch {
    return Response.json({ error: "Invalid JSON body" }, { status: 400 });
  }
  if (!body.domain) return Response.json({ error: "domain is required" }, { status: 400 });
  const { data, error } = await supabaseAdmin.rpc("clay_lookup_company", {
    p_domain: body.domain,
    p_include_page_text: body.include_page_text === true,
  });
  if (error) return Response.json({ error: error.message }, { status: 400 });
  return Response.json(data);
}
