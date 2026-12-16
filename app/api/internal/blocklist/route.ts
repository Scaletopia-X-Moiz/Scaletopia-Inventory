import { secretMatches } from "@/lib/clay/auth";
import { upsertBlocklist, type BlocklistRowInput } from "@/lib/data/blocklist";
import { supabaseAdmin } from "@/lib/supabase/admin";
import { logActivity } from "@/lib/activity/log";

export const dynamic = "force-dynamic";

interface WebhookItem extends BlocklistRowInput {
  client?: string;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function resolveClient(ref: string): Promise<{ id: string } | null> {
  const clients = supabaseAdmin.from("clients");
  const bySlug = await clients.select("id").eq("slug", ref).maybeSingle();
  if (bySlug.data) return bySlug.data;
  if (UUID.test(ref)) {
    const byId = await supabaseAdmin.from("clients").select("id").eq("id", ref).maybeSingle();
    if (byId.data) return byId.data;
  }
  const byName = await supabaseAdmin.from("clients").select("id").ilike("name", ref.replace(/[%_]/g, "")).limit(1);
  return byName.data?.[0] ?? null;
}

/** Booked-meeting webhook: adds the lead's domain to that client's blocklist. Header
 * `x-blocklist-key: <BLOCKLIST_WEBHOOK_SECRET>`. Body `{client: slug | id | name, domain? |
 * website? | email?, reason?, source?, external_ref?}` or an array of those. Idempotent. Free-mail
 * domains (gmail.com etc.) are skipped and counted. Nothing calls this yet (plan question 4). */
export async function POST(request: Request): Promise<Response> {
  if (!secretMatches(request.headers.get("x-blocklist-key"), "BLOCKLIST_WEBHOOK_SECRET")) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return Response.json({ error: "Invalid JSON body" }, { status: 400 });
  }
  const items = (Array.isArray(body) ? body : [body]) as WebhookItem[];
  if (items.length === 0 || items.length > 1000 || items.some((i) => typeof i !== "object" || i === null)) {
    return Response.json({ error: "Send one item or an array of 1 to 1000 items" }, { status: 400 });
  }

  const byClient = new Map<string, WebhookItem[]>();
  for (const it of items) {
    if (!it.client) return Response.json({ error: "client is required on every item" }, { status: 400 });
    byClient.set(it.client, [...(byClient.get(it.client) ?? []), it]);
  }

  const total = { added: 0, existing: 0, skipped_freemail: 0, invalid: 0 };
  for (const [ref, rows] of byClient) {
    const client = await resolveClient(ref);
    if (!client) {
      const { data } = await supabaseAdmin.from("clients").select("slug").eq("is_active", true).order("slug");
      return Response.json(
        { error: `Unknown client "${ref}"`, valid_slugs: (data ?? []).map((c) => c.slug) },
        { status: 400 }
      );
    }
    const r = await upsertBlocklist(client.id, rows, { reason: "meeting_booked", source: "webhook" });
    total.added += r.added;
    total.existing += r.existing;
    total.skipped_freemail += r.skipped_freemail;
    total.invalid += r.invalid;
  }
  await logActivity("blocklist.webhook", total, { id: null as unknown as string, email: "blocklist-webhook" });
  return Response.json(total);
}
