import type { CompanyListFilters, SingleSelectFilter } from "@/lib/data/companies";
import { parseIncludeExcludeParam } from "@/lib/data/include-exclude";
import { MX_PROVIDER_PARAM, sanitizeMxProviderFilter } from "@/lib/data/mx-provider";
import { OPEN_TAGS_PARAM } from "@/lib/data/open-tags";
import { parseVirtualFiltersParam, parseVirtualColumnsParam } from "@/lib/data/virtual-columns";
import { parsePushStatusFilter } from "@/lib/data/push-status-filter";
import { parseClassificationParams } from "@/lib/data/classification-shared";

export const BLOCK_CLIENT_PARAM = "blockClient";

function asSingleSelect(value: string | null): SingleSelectFilter | undefined {
  return value === "any" || value === "not_empty" || value === "empty" ? value : undefined;
}

function asPushJobOutcome(value: string | null): "succeeded" | "failed" | undefined {
  return value === "succeeded" || value === "failed" ? value : undefined;
}

/** Shared between the Companies page (server-rendered searchParams) and the
 * CSV export route (URL query string) so both read filters identically. */
export function parseCompanyFilters(searchParams: URLSearchParams): CompanyListFilters {
  const empMin = searchParams.get("empmin");
  const empMax = searchParams.get("empmax");
  return {
    search: searchParams.get("q") ?? undefined,
    niche: parseIncludeExcludeParam(searchParams, "niche"),
    source: parseIncludeExcludeParam(searchParams, "source"),
    industry: parseIncludeExcludeParam(searchParams, "industry"),
    employeeBucket: searchParams.getAll("employee"),
    country: parseIncludeExcludeParam(searchParams, "country"),
    employeeMin: Number.isFinite(Number(empMin)) && empMin ? Number(empMin) : undefined,
    employeeMax: Number.isFinite(Number(empMax)) && empMax ? Number(empMax) : undefined,
    email: asSingleSelect(searchParams.get("email")),
    phone: asSingleSelect(searchParams.get("phone")),
    emailStatus: parseIncludeExcludeParam(searchParams, "emailStatus"),
    phoneType: parseIncludeExcludeParam(searchParams, "phoneType"),
    mxProvider: sanitizeMxProviderFilter(parseIncludeExcludeParam(searchParams, MX_PROVIDER_PARAM)),
    openTags: parseIncludeExcludeParam(searchParams, OPEN_TAGS_PARAM),
    pushJobId: searchParams.get("pushJobId") ?? undefined,
    pushJobOutcome: asPushJobOutcome(searchParams.get("pushJobOutcome")),
    pushStatus: parsePushStatusFilter(searchParams),
    classification: parseClassificationParams(searchParams),
    blockClient: searchParams.get(BLOCK_CLIENT_PARAM) ?? undefined,
    state: parseStateFilter(searchParams),
    enriched: searchParams.get("enriched") === "yes" || searchParams.get("enriched") === "no"
      ? (searchParams.get("enriched") as "yes" | "no")
      : undefined,
    enrichedFrom: asIsoDate(searchParams.get("enrichedFrom")),
    enrichedTo: asIsoDate(searchParams.get("enrichedTo")),
    pipelineVersion: searchParams.getAll("pipelineVersion").length ? searchParams.getAll("pipelineVersion") : undefined,
    virtualFilters: parseVirtualFiltersParam(searchParams),
    virtualColumns: parseVirtualColumnsParam(searchParams),
  };
}

export function parsePage(searchParams: URLSearchParams): number {
  const page = Number(searchParams.get("page") ?? "1");
  return Number.isFinite(page) && page > 0 ? Math.floor(page) : 1;
}

export function asIsoDate(value: string | null): string | undefined {
  return value && /^\d{4}-\d{2}-\d{2}$/.test(value) && !Number.isNaN(Date.parse(value)) ? value : undefined;
}

export function parseStateFilter(sp: URLSearchParams) {
  const f = parseIncludeExcludeParam(sp, "state");
  return f.include.length || f.exclude.length ? f : undefined;
}
