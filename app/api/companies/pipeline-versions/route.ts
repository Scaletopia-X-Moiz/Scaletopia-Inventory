import { getPipelineVersions } from "@/lib/data/companies";

export const dynamic = "force-dynamic";

export async function GET() {
  return Response.json(await getPipelineVersions());
}
