import { requireClayKey } from "@/lib/clay/auth";
import { getClassificationRegistry } from "@/lib/data/classification";

export const dynamic = "force-dynamic";

/** The allowed classification fields and values, generated from the registry, for whoever
 * builds the Clay steps. Header `x-clay-key`. */
export async function GET(request: Request): Promise<Response> {
  const denied = requireClayKey(request);
  if (denied) return denied;
  return Response.json(await getClassificationRegistry());
}
