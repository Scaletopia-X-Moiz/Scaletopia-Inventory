import { handleDelete } from "@/lib/data/delete-records";

export const dynamic = "force-dynamic";

/** Deletes the posted ids (admin or dev only). Body {ids: string[], dryRun?: boolean}.
 * dryRun returns the counts without deleting. See docs/features/delete-records.md. */
export async function POST(request: Request): Promise<Response> {
  return handleDelete(request, "companies");
}
