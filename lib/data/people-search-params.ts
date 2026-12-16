import type { PersonListFilters, SingleSelectFilter } from "@/lib/data/people";
import { parseIncludeExcludeParam } from "@/lib/data/include-exclude";
import { MX_PROVIDER_PARAM, sanitizeMxProviderFilter } from "@/lib/data/mx-provider";
import { OPEN_TAGS_PARAM } from "@/lib/data/open-tags";
import { parseVirtualFiltersParam, parseVirtualColumnsParam } from "@/lib/data/virtual-columns";
import { parsePushStatusFilter } from "@/lib/data/push-status-filter";
import { parseLastActivityFilter } from "@/lib/data/last-activity-filter";
import { parseClassificationParams } from "@/lib/data/classification-shared";
import { asIsoDate, parseStateFilter, BLOCK_CLIENT_PARAM } from "@/lib/data/companies-search-params";

function asSingleSelect(value: string | null): SingleSelectFilter | undefined {
  return value === "any" || value === "not_empty" || value === "empty" ? value : undefined;
}

function asPushJobOutcome(value: string | null): "succeeded" | "failed" | undefined {
  return value === "succeeded" || value === "failed" ? value : undefined;
}

/** Shared between the People page (server-rendered searchParams) and the
 * CSV export route (URL query string) so both read filters identically. */
export function parsePersonFilters(searchParams: URLSearchParams): PersonListFilters {
  const empMin = searchParams.get("empmin");
  const empMax = searchParams.get("empmax");
  return {
    search: searchParams.get("q") ?? undefined,
    niche: parseIncludeExcludeParam(searchParams, "niche"),
    source: parseIncludeExcludeParam(searchParams, "source"),
    country: parseIncludeExcludeParam(searchParams, "country"),
    employeeBucket: searchParams.getAll("employee"),
    industry: parseIncludeExcludeParam(searchParams, "industry"),
    email: asSingleSelect(searchParams.get("email")),
    phone: asSingleSelect(searchParams.get("phone")),
    emailStatus: parseIncludeExcludeParam(searchParams, "emailStatus"),
    phoneType: parseIncludeExcludeParam(searchParams, "phoneType"),
    mxProvider: sanitizeMxProviderFilter(parseIncludeExcludeParam(searchParams, MX_PROVIDER_PARAM)),
    openTags: parseIncludeExcludeParam(searchParams, OPEN_TAGS_PARAM),
    jobTitle: searchParams.get("title") ?? undefined,
    jobTitleOp: searchParams.get("titleOp") === "equals" ? "equals" : undefined,
    jobTitleExclude: searchParams.get("title_exclude") ?? undefined,
    employeeMin: Number.isFinite(Number(empMin)) && empMin ? Number(empMin) : undefined,
    employeeMax: Number.isFinite(Number(empMax)) && empMax ? Number(empMax) : undefined,
    pushJobId: searchParams.get("pushJobId") ?? undefined,
    pushJobOutcome: asPushJobOutcome(searchParams.get("pushJobOutcome")),
    pushStatus: parsePushStatusFilter(searchParams),
    lastActivity: parseLastActivityFilter(searchParams),
    // Q9: the same URL params as the Companies page; each reads the person's linked company.
    classification: parseClassificationParams(searchParams),
    blockClient: searchParams.get(BLOCK_CLIENT_PARAM) ?? undefined,
    state: parseStateFilter(searchParams),
    enriched:
      searchParams.get("enriched") === "yes" || searchParams.get("enriched") === "no"
        ? (searchParams.get("enriched") as "yes" | "no")
        : undefined,
    enrichedFrom: asIsoDate(searchParams.get("enrichedFrom")),
    enrichedTo: asIsoDate(searchParams.get("enrichedTo")),
    pipelineVersion: searchParams.getAll("pipelineVersion").length ? searchParams.getAll("pipelineVersion") : undefined,
    virtualFilters: parseVirtualFiltersParam(searchParams),
    virtualColumns: parseVirtualColumnsParam(searchParams),
  };
}
