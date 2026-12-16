import type { NextRequest } from "next/server";
import { getCompanyClassificationFacets } from "@/lib/data/companies";
import { parseCompanyFilters } from "@/lib/data/companies-search-params";

export const dynamic = "force-dynamic";

export async function GET(request: NextRequest) {
  const filters = parseCompanyFilters(request.nextUrl.searchParams);
  return Response.json(await getCompanyClassificationFacets(filters));
}
