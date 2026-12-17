import "server-only";
import { supabaseAdmin } from "@/lib/supabase/admin";
import { getUser, type SessionUser } from "@/lib/auth/dal";
import { logActivity } from "@/lib/activity/log";
import { parseDeleteBody } from "@/lib/data/delete-body";

export { MAX_DELETE_IDS, parseDeleteBody } from "@/lib/data/delete-body";
export type DeleteKind = "companies" | "people";

export interface DeleteCounts {
  dry_run: boolean;
  batch_id?: string;
  companies: number;
  people: number;
  push_records: number;
  push_job_records: number;
  ghl_messages: number;
}

/** Route handler body shared by /api/companies/delete and /api/people/delete.
 * Admin or dev only (same roles as requireAdminOrDev, but answers JSON instead of redirecting). */
export async function handleDelete(request: Request, kind: DeleteKind): Promise<Response> {
  const user: SessionUser | null = await getUser();
  if (!user) return Response.json({ error: "Unauthorized" }, { status: 401 });
  if (user.role !== "admin" && user.role !== "dev") {
    return Response.json({ error: "Only admins and devs can delete records." }, { status: 403 });
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return Response.json({ error: "Invalid JSON body" }, { status: 400 });
  }
  const parsed = parseDeleteBody(body);
  if ("error" in parsed) return Response.json({ error: parsed.error }, { status: 400 });

  const fn = kind === "companies" ? "delete_companies" : "delete_people";
  const { data, error } = await supabaseAdmin.rpc(fn, {
    p_ids: parsed.ids,
    p_user: user.id,
    p_email: user.email,
    p_dry_run: parsed.dryRun,
  });
  if (error) {
    await logActivity(`${kind}.delete`, { requested: parsed.ids.length, failed: true, error: error.message }, user);
    return Response.json({ error: error.message }, { status: 500 });
  }
  const counts = data as DeleteCounts;
  if (!parsed.dryRun) {
    await logActivity(
      `${kind}.delete`,
      {
        requested: parsed.ids.length,
        companies: counts.companies,
        people: counts.people,
        pushRecords: counts.push_records,
        batchId: counts.batch_id,
        ids: parsed.ids.slice(0, 50),
      },
      user
    );
  }
  return Response.json(counts);
}
