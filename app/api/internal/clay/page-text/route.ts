import { requireClayKey } from "@/lib/clay/auth";
import { supabaseAdmin } from "@/lib/supabase/admin";

export const dynamic = "force-dynamic";

/** Stores the scraped page text for a company. Header `x-clay-key`. Body {domain, text, urls?,
 * scraper?}. One combined text per company (rule PAGE_TEXT_ONE_PER_COMPANY, lib/clay/rules.ts). */
export async function POST(request: Request): Promise<Response> {
  const denied = requireClayKey(request);
  if (denied) return denied;
  let body: { domain?: string; text?: string; urls?: string[]; scraper?: string };
  try {
    body = await request.json();
  } catch {
    return Response.json({ error: "Invalid JSON body" }, { status: 400 });
  }
  if (!body.domain || typeof body.text !== "string") {
    return Response.json({ error: "domain and text are required" }, { status: 400 });
  }
  const { data, error } = await supabaseAdmin.rpc("clay_save_page_text", {
    p_domain: body.domain,
    p_text: body.text,
    p_urls: Array.isArray(body.urls) ? body.urls : null,
    p_scraper: body.scraper ?? null,
  });
  if (error) return Response.json({ error: error.message }, { status: 400 });
  return Response.json(data);
}
