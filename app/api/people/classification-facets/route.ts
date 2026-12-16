import type { NextRequest } from "next/server";
import { getPersonClassificationFacets } from "@/lib/data/people";
import { parsePersonFilters } from "@/lib/data/people-search-params";

export const dynamic = "force-dynamic";

/** Per-field classification facet counts for the People filters (people per value, via each person's
 * company), narrowed by every other active filter. */
export async function GET(request: NextRequest) {
  const filters = parsePersonFilters(request.nextUrl.searchParams);
  return Response.json(await getPersonClassificationFacets(filters));
}
