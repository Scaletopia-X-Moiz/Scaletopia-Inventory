import { getClassificationRegistry } from "@/lib/data/classification";

export const dynamic = "force-dynamic";

/** Registry for the filter UI (session-gated by proxy.ts). */
export async function GET(): Promise<Response> {
  return Response.json(await getClassificationRegistry());
}
