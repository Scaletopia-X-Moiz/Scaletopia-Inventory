import { supabaseAdmin } from "@/lib/supabase/admin";

export interface BlocklistRowInput {
  domain?: string;
  website?: string;
  email?: string;
  phone?: string;
  reason?: string;
  source?: string;
  external_ref?: string;
}

export interface BlocklistUpsertResult {
  added: number;
  existing: number;
  skipped_freemail: number;
  invalid: number;
  /** Of `added`: rows keyed by a free-mail email address / by a phone number (no domain). */
  added_email?: number;
  added_phone?: number;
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
  const total: BlocklistUpsertResult = { added: 0, existing: 0, skipped_freemail: 0, invalid: 0, added_email: 0, added_phone: 0 };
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
    total.added_email = (total.added_email ?? 0) + (r.added_email ?? 0);
    total.added_phone = (total.added_phone ?? 0) + (r.added_phone ?? 0);
  }
  return total;
}

export interface BlocklistRow {
  id: string;
  /** Null for a row keyed by an email address or a phone number (lib/data/blocklist-reasons.sql). */
  domain: string | null;
  email: string | null;
  phone: string | null;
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
    .select("id,domain,email,phone,reason,source,added_at")
    .eq("client_id", clientId)
    .order("added_at", { ascending: false })
    .limit(limit);
  const term = search.trim().replace(/[%,]/g, "");
  if (term) q = q.or(`domain.ilike.%${term}%,email.ilike.%${term}%,phone.ilike.%${term}%`);
  const { data, error } = await q;
  if (error) throw error;
  return (data ?? []).map((r) => ({
    id: r.id,
    domain: r.domain,
    email: r.email,
    phone: r.phone,
    reason: r.reason,
    source: r.source,
    addedAt: r.added_at,
  }));
}

export async function removeBlocklistRow(clientId: string, id: string): Promise<void> {
  const { error } = await supabaseAdmin.from("client_blocklist").delete().eq("client_id", clientId).eq("id", id);
  if (error) throw error;
}

export interface BlockedKeys {
  domains: Set<string>;
  emails: Set<string>;
  phones: Set<string>;
}

/** Every blocked domain, email address and phone for a client, paged past PostgREST's 1000-row cap.
 * Used by the push guard, which filters candidates in memory. Phones are stored normalized
 * (normalizePhone mirrors the SQL normalize_phone). */
export async function getBlockedKeys(clientId: string): Promise<BlockedKeys> {
  const out: BlockedKeys = { domains: new Set(), emails: new Set(), phones: new Set() };
  for (let from = 0; ; from += 1000) {
    const { data, error } = await supabaseAdmin
      .from("client_blocklist")
      .select("domain,email,phone")
      .eq("client_id", clientId)
      .order("id")
      .range(from, from + 999);
    if (error) throw error;
    for (const r of data ?? []) {
      if (r.domain) out.domains.add(r.domain);
      if (r.email) out.emails.add(r.email.toLowerCase());
      if (r.phone) out.phones.add(r.phone);
    }
    if ((data?.length ?? 0) < 1000) break;
  }
  return out;
}

/** Same rule as the SQL function normalize_phone: digits only, a leading US 1 dropped, null when
 * shorter than 7 digits. */
export function normalizePhone(raw: string | null | undefined): string | null {
  const d = (raw ?? "").replace(/\D/g, "");
  if (d.length === 11 && d.startsWith("1")) return d.slice(1);
  return d.length >= 7 ? d : null;
}

/** Push guard: drops candidates whose own or linked-company domain is on the client's blocklist, or
 * (people) whose email address or phone is. Returns the kept candidates and how many were skipped.
 * `domainsOf` lists every domain a candidate could be blocked by; `contactOf` (optional) gives the
 * candidate's own email and phone. */
export async function dropBlocked<T>(
  clientId: string | undefined,
  candidates: T[],
  domainsOf: (c: T) => (string | null | undefined)[],
  contactOf?: (c: T) => { email?: string | null; phone?: string | null }
): Promise<{ kept: T[]; skipped: number }> {
  if (!clientId) return { kept: candidates, skipped: 0 };
  const blocked = await getBlockedKeys(clientId);
  if (blocked.domains.size === 0 && blocked.emails.size === 0 && blocked.phones.size === 0) {
    return { kept: candidates, skipped: 0 };
  }
  const isBlocked = (c: T): boolean => {
    if (domainsOf(c).some((d) => d && blocked.domains.has(d.toLowerCase().replace(/^www\./, "")))) return true;
    if (!contactOf) return false;
    const { email, phone } = contactOf(c);
    if (email && blocked.emails.has(email.toLowerCase())) return true;
    const p = normalizePhone(phone);
    return p != null && blocked.phones.has(p);
  };
  const kept = candidates.filter((c) => !isBlocked(c));
  const skipped = candidates.length - kept.length;
  if (skipped > 0) console.info(`[blocklist] skipped ${skipped} blocklisted record(s) for client ${clientId}`);
  return { kept, skipped };
}
