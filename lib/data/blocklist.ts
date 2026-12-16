import { supabaseAdmin } from "@/lib/supabase/admin";

export interface BlocklistRowInput {
  domain?: string;
  website?: string;
  email?: string;
  reason?: string;
  source?: string;
  external_ref?: string;
}

export interface BlocklistUpsertResult {
  added: number;
  existing: number;
  skipped_freemail: number;
  invalid: number;
}

/** Rows per RPC call when importing a large CSV. */
const UPSERT_CHUNK = 1000;

/** The one write path for the blocklist (CSV import, manual add, booked-meeting webhook). All
 * cleaning, free-mail refusal and dedupe happens in the SQL function blocklist_upsert. */
export async function upsertBlocklist(
  clientId: string,
  rows: BlocklistRowInput[],
  opts: { reason: string; source: string; addedBy?: string }
): Promise<BlocklistUpsertResult> {
  const total: BlocklistUpsertResult = { added: 0, existing: 0, skipped_freemail: 0, invalid: 0 };
  for (let i = 0; i < rows.length; i += UPSERT_CHUNK) {
    const { data, error } = await supabaseAdmin.rpc("blocklist_upsert", {
      p_client_id: clientId,
      p_rows: rows.slice(i, i + UPSERT_CHUNK),
      p_default_reason: opts.reason,
      p_default_source: opts.source,
      p_added_by: opts.addedBy ?? null,
    });
    if (error) throw new Error(error.message);
    const r = data as BlocklistUpsertResult;
    total.added += r.added;
    total.existing += r.existing;
    total.skipped_freemail += r.skipped_freemail;
    total.invalid += r.invalid;
  }
  return total;
}

export interface BlocklistRow {
  id: string;
  domain: string;
  email: string | null;
  reason: string;
  source: string | null;
  addedAt: string;
}

export async function getBlocklistSummary(clientId: string): Promise<{ count: number; lastAdded: string | null }> {
  const { count, error } = await supabaseAdmin
    .from("client_blocklist")
    .select("id", { count: "exact", head: true })
    .eq("client_id", clientId);
  if (error) throw error;
  const last = await supabaseAdmin
    .from("client_blocklist")
    .select("added_at")
    .eq("client_id", clientId)
    .order("added_at", { ascending: false })
    .limit(1);
  return { count: count ?? 0, lastAdded: last.data?.[0]?.added_at ?? null };
}

export async function listBlocklist(clientId: string, search: string, limit = 100): Promise<BlocklistRow[]> {
  let q = supabaseAdmin
    .from("client_blocklist")
    .select("id,domain,email,reason,source,added_at")
    .eq("client_id", clientId)
    .order("added_at", { ascending: false })
    .limit(limit);
  const term = search.trim().replace(/[%,]/g, "");
  if (term) q = q.ilike("domain", `%${term}%`);
  const { data, error } = await q;
  if (error) throw error;
  return (data ?? []).map((r) => ({
    id: r.id,
    domain: r.domain,
    email: r.email,
    reason: r.reason,
    source: r.source,
    addedAt: r.added_at,
  }));
}

export async function removeBlocklistRow(clientId: string, id: string): Promise<void> {
  const { error } = await supabaseAdmin.from("client_blocklist").delete().eq("client_id", clientId).eq("id", id);
  if (error) throw error;
}

/** Every blocked domain for a client, paged past PostgREST's 1000-row cap. Used by the push
 * guard, which filters candidates in memory. */
export async function getBlockedDomains(clientId: string): Promise<Set<string>> {
  const out = new Set<string>();
  for (let from = 0; ; from += 1000) {
    const { data, error } = await supabaseAdmin
      .from("client_blocklist")
      .select("domain")
      .eq("client_id", clientId)
      .order("id")
      .range(from, from + 999);
    if (error) throw error;
    for (const r of data ?? []) out.add(r.domain);
    if ((data?.length ?? 0) < 1000) break;
  }
  return out;
}

/** Push guard: drops candidates whose own or linked-company domain is on the client's blocklist.
 * Returns the kept candidates and how many were skipped. `domainsOf` lists every domain a
 * candidate could be blocked by. */
export async function dropBlocked<T>(
  clientId: string | undefined,
  candidates: T[],
  domainsOf: (c: T) => (string | null | undefined)[]
): Promise<{ kept: T[]; skipped: number }> {
  if (!clientId) return { kept: candidates, skipped: 0 };
  const blocked = await getBlockedDomains(clientId);
  if (blocked.size === 0) return { kept: candidates, skipped: 0 };
  const kept = candidates.filter(
    (c) => !domainsOf(c).some((d) => d && blocked.has(d.toLowerCase().replace(/^www\./, "")))
  );
  const skipped = candidates.length - kept.length;
  if (skipped > 0) console.info(`[blocklist] skipped ${skipped} blocklisted record(s) for client ${clientId}`);
  return { kept, skipped };
}
