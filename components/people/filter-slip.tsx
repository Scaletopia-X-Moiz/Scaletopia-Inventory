"use client";

import { useRouter, useSearchParams, usePathname } from "next/navigation";
import { useEffect, useRef, useState, useTransition } from "react";
import { Search } from "lucide-react";
import { FilterChipGroup, type ChipOption } from "@/components/companies/filter-chip-group";
import { FilterPopover } from "@/components/shared/filter-popover";
import { SingleSelectGroup } from "@/components/people/single-select-group";
import { PushJobFilterChip } from "@/components/shared/push-job-filter-chip";
import { PushStatusFilterPopover } from "@/components/shared/push-status-filter-popover";
import { parsePushStatusFilter, type PushStatusFilter } from "@/lib/data/push-status-filter";
import { LastActivityFilterPopover } from "@/components/people/last-activity-filter-popover";
import { ClassificationFilters } from "@/components/companies/classification-filters";
import {
  LAST_ACTIVITY_PARAMS,
  parseLastActivityFilter,
  type LastActivityFilter,
} from "@/lib/data/last-activity-filter";
import type { ClientOption, GhlActivityClientOption } from "@/lib/data/clients";
import type { PersonFilterOptions } from "@/lib/data/people";

const MULTI_PARAMS = [
  "niche",
  "source",
  "country",
  "employee",
  "industry",
  "emailStatus",
  "phoneType",
  "esp",
  "tags",
] as const;

export function PeopleFilterSlip({
  options,
  loading = false,
  clientOptions,
  activityClientOptions,
}: {
  options: PersonFilterOptions;
  clientOptions: ClientOption[];
  /** Sub-accounts (with push counts) for the Last activity filter; falls back
   * to `clientOptions` without counts. */
  activityClientOptions?: GhlActivityClientOption[];
  /** Facet options are still being fetched. */
  loading?: boolean;
}) {
  const router = useRouter();
  const pathname = usePathname();
  const searchParams = useSearchParams();
  const [, startTransition] = useTransition();
  const [search, setSearch] = useState(searchParams.get("q") ?? "");
  const [jobTitle, setJobTitle] = useState(searchParams.get("title") ?? "");
  const [jobTitleExclude, setJobTitleExclude] = useState(searchParams.get("title_exclude") ?? "");
  const titleOp = searchParams.get("titleOp") === "equals" ? "equals" : "contains";
  const [empMin, setEmpMin] = useState(searchParams.get("empmin") ?? "");
  const [empMax, setEmpMax] = useState(searchParams.get("empmax") ?? "");

  // Free-text filters (search/job title) navigate on every keystroke, which
  // fires an RSC round-trip per character while typing (issue #91 — a third
  // of the intermediate per-keystroke requests were observed 503ing, though
  // the final settled request always succeeds). Debouncing the commit — not
  // the input's own value, which stays instant — cuts that down to one
  // request per typing pause regardless of whether those intermediate
  // requests are a real server issue or a benign cancelled-prefetch artifact.
  const debounceRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => () => {
    if (debounceRef.current) clearTimeout(debounceRef.current);
  }, []);

  function commitTextDebounced(param: string, value: string) {
    if (debounceRef.current) clearTimeout(debounceRef.current);
    debounceRef.current = setTimeout(() => {
      commitText(param, value);
    }, 300);
  }

  function getAll(param: string): string[] {
    return searchParams.getAll(param);
  }

  function getExcluded(param: string): string[] {
    return searchParams.getAll(`${param}_exclude`);
  }

  function facetCount(param: string): number {
    return getAll(param).length + getExcluded(param).length;
  }

  function navigate(mutate: (params: URLSearchParams) => void) {
    const params = new URLSearchParams(searchParams.toString());
    mutate(params);
    params.delete("page");
    startTransition(() => {
      router.replace(`${pathname}?${params.toString()}`, { scroll: false });
    });
  }

  function removeValue(params: URLSearchParams, param: string, id: string) {
    const current = params.getAll(param);
    if (!current.includes(id)) return;
    params.delete(param);
    for (const value of current) if (value !== id) params.append(param, value);
  }

  function toggleInclude(param: string, id: string) {
    navigate((params) => {
      removeValue(params, `${param}_exclude`, id);
      const current = params.getAll(param);
      params.delete(param);
      const next = current.includes(id) ? current.filter((v) => v !== id) : [...current, id];
      for (const value of next) params.append(param, value);
    });
  }

  function toggleExclude(param: string, id: string) {
    navigate((params) => {
      removeValue(params, param, id);
      const excludeParam = `${param}_exclude`;
      const current = params.getAll(excludeParam);
      params.delete(excludeParam);
      const next = current.includes(id) ? current.filter((v) => v !== id) : [...current, id];
      for (const value of next) params.append(excludeParam, value);
    });
  }

  function commitText(param: string, value: string) {
    navigate((params) => {
      if (value.trim()) params.set(param, value.trim());
      else params.delete(param);
    });
  }

  function setSingleSelect(param: string, id: string) {
    navigate((params) => {
      if (id === "any") params.delete(param);
      else params.set(param, id);
    });
  }

  function setPushStatus(next: PushStatusFilter | undefined) {
    navigate((params) => {
      if (next) {
        params.set("pushClient", next.clientId);
        params.set("pushPlatform", next.platform);
        params.set("pushStatus", next.status);
        // Picking a client also hides that client's blocklisted people, unless a client is already
        // chosen for the blocklist filter (it can be switched off in Blocklist).
        if (!params.get("blockClient")) params.set("blockClient", next.clientId);
      } else {
        params.delete("pushClient");
        params.delete("pushPlatform");
        params.delete("pushStatus");
      }
    });
  }

  /** The five activityX params move as one set: a partial filter is not a
   * filter (buildLastActivityFilter's all-or-nothing rule), so clearing writes
   * every key out rather than leaving a stale `activityDays` behind a switch
   * to "is empty". */
  function setLastActivity(next: LastActivityFilter | undefined) {
    navigate((params) => {
      for (const param of LAST_ACTIVITY_PARAMS) params.delete(param);
      if (!next) return;
      params.set("activityClient", next.clientId);
      params.set("activityOp", next.op);
      if (next.op === "between") {
        if (next.from) params.set("activityFrom", next.from.slice(0, 10));
        if (next.to) params.set("activityTo", next.to.slice(0, 10));
      } else if (next.op === "within_days") {
        params.set("activityDays", String(next.days));
      }
    });
  }

  function commitCustomRange(min: string, max: string) {
    navigate((params) => {
      if (min.trim()) params.set("empmin", min.trim());
      else params.delete("empmin");
      if (max.trim()) params.set("empmax", max.trim());
      else params.delete("empmax");
      if (min.trim() || max.trim()) params.delete("employee");
    });
  }

  function setTitleOp(op: "contains" | "equals") {
    navigate((params) => {
      if (op === "equals") params.set("titleOp", "equals");
      else params.delete("titleOp");
    });
  }

  function clearAll() {
    if (debounceRef.current) clearTimeout(debounceRef.current);
    setSearch("");
    setJobTitle("");
    setJobTitleExclude("");
    setEmpMin("");
    setEmpMax("");
    startTransition(() => {
      router.replace(pathname, { scroll: false });
    });
  }

  const hasActiveFilters =
    Boolean(searchParams.get("q")) ||
    Boolean(searchParams.get("title")) ||
    Boolean(searchParams.get("title_exclude")) ||
    Boolean(searchParams.get("email")) ||
    Boolean(searchParams.get("phone")) ||
    Boolean(searchParams.get("empmin")) ||
    Boolean(searchParams.get("empmax")) ||
    Boolean(searchParams.get("pushJobId")) ||
    Boolean(searchParams.get("pushClient")) ||
    Boolean(searchParams.get("pushPlatform")) ||
    Boolean(searchParams.get("pushStatus")) ||
    Boolean(searchParams.get("blockClient")) ||
    Boolean(searchParams.get("enriched")) ||
    Boolean(searchParams.get("enrichedFrom")) ||
    Boolean(searchParams.get("enrichedTo")) ||
    searchParams.getAll("pipelineVersion").length > 0 ||
    Array.from(searchParams.keys()).some((k) => k.startsWith("cls.") || k === "clsconf" || k === "state" || k === "state_exclude") ||
    LAST_ACTIVITY_PARAMS.some((p) => Boolean(searchParams.get(p))) ||
    MULTI_PARAMS.some((p) => searchParams.getAll(p).length > 0 || searchParams.getAll(`${p}_exclude`).length > 0);

  const pushStatusValue = parsePushStatusFilter(new URLSearchParams(searchParams.toString()));
  const lastActivityValue = parseLastActivityFilter(new URLSearchParams(searchParams.toString()));

  const toOptions = (entries: { id: string; label: string; count: number }[]): ChipOption[] =>
    entries.map((e) => ({ id: e.id, label: e.label, count: e.count }));

  const presenceCount =
    (searchParams.get("email") ? 1 : 0) + (searchParams.get("phone") ? 1 : 0);

  const countTerms = (v: string | null) =>
    (v ?? "").split(",").map((t) => t.trim()).filter(Boolean).length;
  const jobTitleCount =
    countTerms(searchParams.get("title")) + countTerms(searchParams.get("title_exclude"));

  return (
    <div className="flex flex-wrap items-center gap-2">
      <PushJobFilterChip />
      <div className="relative min-w-[220px] max-w-sm flex-1">
        <Search size={14} className="absolute left-3 top-1/2 -translate-y-1/2 text-ink-soft" />
        <input
          type="text"
          value={search}
          onChange={(e) => {
            setSearch(e.target.value);
            commitTextDebounced("q", e.target.value);
          }}
          placeholder="Search name or email"
          className="w-full rounded-md border border-rule bg-card py-1.5 pl-8 pr-3 text-sm text-ink outline-none placeholder:text-ink-soft/70 focus:border-stamp"
        />
      </div>

      <FilterPopover label="Job title" count={jobTitleCount}>
        <div className="flex flex-col gap-3">
          <div>
            <div className="mb-2 flex items-center gap-2">
              <span className="text-xs font-medium text-ink-mute">Title</span>
              <select
                value={titleOp}
                onChange={(e) => setTitleOp(e.target.value === "equals" ? "equals" : "contains")}
                aria-label="Job title match"
                className="rounded-md border border-rule bg-card py-1 pl-2 pr-1 text-xs text-ink outline-none focus:border-stamp"
              >
                <option value="contains">contains</option>
                <option value="equals">equals</option>
              </select>
            </div>
            <textarea
              rows={2}
              value={jobTitle}
              onChange={(e) => {
                setJobTitle(e.target.value);
                commitTextDebounced("title", e.target.value);
              }}
              placeholder="founder, CEO, owner"
              className="w-full resize-y rounded-md border border-rule bg-card px-3 py-1.5 text-sm text-ink outline-none placeholder:text-ink-soft/70 focus:border-stamp"
            />
            <p className="mt-1 text-[11px] text-ink-mute">Comma-separated; matches any.</p>
          </div>
          <div className="border-t border-rule pt-3">
            <p className="mb-2 text-xs font-medium text-ink-mute">Does not contain</p>
            <textarea
              rows={2}
              value={jobTitleExclude}
              onChange={(e) => {
                setJobTitleExclude(e.target.value);
                commitTextDebounced("title_exclude", e.target.value);
              }}
              placeholder="intern, assistant"
              className="w-full resize-y rounded-md border border-rule bg-card px-3 py-1.5 text-sm text-ink outline-none placeholder:text-ink-soft/70 focus:border-stamp"
            />
          </div>
        </div>
      </FilterPopover>

      <FilterPopover label="Niche" count={facetCount("niche")}>
        <FilterChipGroup
          loading={loading}
          title="Niche"
          options={toOptions(options.niches)}
          selected={getAll("niche")}
          excluded={getExcluded("niche")}
          onToggle={(id) => toggleInclude("niche", id)}
          onToggleExclude={(id) => toggleExclude("niche", id)}
        />
      </FilterPopover>
      <FilterPopover label="Source" count={facetCount("source")}>
        <FilterChipGroup
          loading={loading}
          title="Source"
          options={toOptions(options.sources)}
          selected={getAll("source")}
          excluded={getExcluded("source")}
          onToggle={(id) => toggleInclude("source", id)}
          onToggleExclude={(id) => toggleExclude("source", id)}
        />
      </FilterPopover>
      <FilterPopover label="Country" count={facetCount("country")}>
        <FilterChipGroup
          loading={loading}
          title="Country"
          options={toOptions(options.countries)}
          selected={getAll("country")}
          excluded={getExcluded("country")}
          onToggle={(id) => toggleInclude("country", id)}
          onToggleExclude={(id) => toggleExclude("country", id)}
        />
      </FilterPopover>
      <FilterPopover label="Employee size" count={getAll("employee").length + (searchParams.get("empmin") || searchParams.get("empmax") ? 1 : 0)}>
        <FilterChipGroup
          loading={loading}
          title="Employee size"
          options={options.employeeBuckets.map((b) => ({ id: b.id, label: b.label }))}
          selected={getAll("employee")}
          onToggle={(id) => {
            setEmpMin("");
            setEmpMax("");
            navigate((params) => {
              params.delete("empmin");
              params.delete("empmax");
              const current = params.getAll("employee");
              params.delete("employee");
              const next = current.includes(id) ? current.filter((v) => v !== id) : [...current, id];
              for (const value of next) params.append("employee", value);
            });
          }}
        />
        <div className="mt-3 border-t border-rule pt-3">
          <p className="mb-2 text-xs font-medium text-ink-mute">Custom range</p>
          <div className="flex items-center gap-2">
            <input
              type="number"
              min={0}
              placeholder="Min"
              value={empMin}
              onChange={(e) => {
                setEmpMin(e.target.value);
                commitCustomRange(e.target.value, empMax);
              }}
              className="w-20 rounded border border-rule bg-card px-2 py-1 text-xs text-ink outline-none placeholder:text-ink-mute focus:border-stamp"
            />
            <span className="text-xs text-ink-mute">–</span>
            <input
              type="number"
              min={0}
              placeholder="Max"
              value={empMax}
              onChange={(e) => {
                setEmpMax(e.target.value);
                commitCustomRange(empMin, e.target.value);
              }}
              className="w-20 rounded border border-rule bg-card px-2 py-1 text-xs text-ink outline-none placeholder:text-ink-mute focus:border-stamp"
            />
          </div>
        </div>
      </FilterPopover>
      <FilterPopover label="Industry" count={facetCount("industry")}>
        <FilterChipGroup
          loading={loading}
          title="Industry"
          options={toOptions(options.industries)}
          selected={getAll("industry")}
          excluded={getExcluded("industry")}
          onToggle={(id) => toggleInclude("industry", id)}
          onToggleExclude={(id) => toggleExclude("industry", id)}
        />
      </FilterPopover>
      <FilterPopover label="Email status" count={facetCount("emailStatus")}>
        <FilterChipGroup
          loading={loading}
          title="Email status"
          options={toOptions(options.emailStatuses)}
          selected={getAll("emailStatus")}
          excluded={getExcluded("emailStatus")}
          onToggle={(id) => toggleInclude("emailStatus", id)}
          onToggleExclude={(id) => toggleExclude("emailStatus", id)}
        />
      </FilterPopover>
      <FilterPopover label="Phone type" count={facetCount("phoneType")}>
        <FilterChipGroup
          loading={loading}
          title="Phone type"
          options={toOptions(options.phoneTypes)}
          selected={getAll("phoneType")}
          excluded={getExcluded("phoneType")}
          onToggle={(id) => toggleInclude("phoneType", id)}
          onToggleExclude={(id) => toggleExclude("phoneType", id)}
        />
      </FilterPopover>
      <FilterPopover label="Tags" count={facetCount("tags")}>
        <FilterChipGroup
          loading={loading}
          title="Tags"
          searchable
          options={toOptions(options.openTags)}
          selected={getAll("tags")}
          excluded={getExcluded("tags")}
          onToggle={(id) => toggleInclude("tags", id)}
          onToggleExclude={(id) => toggleExclude("tags", id)}
        />
      </FilterPopover>
      <FilterPopover label="ESP" count={facetCount("esp")}>
        <FilterChipGroup
          loading={loading}
          title="ESP (email provider)"
          options={toOptions(options.mxProviders)}
          selected={getAll("esp")}
          excluded={getExcluded("esp")}
          onToggle={(id) => toggleInclude("esp", id)}
          onToggleExclude={(id) => toggleExclude("esp", id)}
        />
      </FilterPopover>
      <ClassificationFilters clientOptions={clientOptions} entity="people" />
      <FilterPopover label="Has contact info" count={presenceCount}>
        <div className="flex flex-col gap-4">
          <SingleSelectGroup
            title="Email"
            value={searchParams.get("email") ?? "any"}
            onChange={(id) => setSingleSelect("email", id)}
          />
          <SingleSelectGroup
            title="Phone"
            value={searchParams.get("phone") ?? "any"}
            onChange={(id) => setSingleSelect("phone", id)}
          />
        </div>
      </FilterPopover>
      <PushStatusFilterPopover
        clientOptions={clientOptions}
        value={pushStatusValue}
        onChange={setPushStatus}
        countsEndpoint="/api/people/push-status-counts"
      />
      <LastActivityFilterPopover
        clientOptions={activityClientOptions ?? clientOptions}
        value={lastActivityValue}
        onChange={setLastActivity}
      />

      <button
        type="button"
        onClick={clearAll}
        disabled={!hasActiveFilters}
        className="text-xs text-stamp underline-offset-2 hover:underline disabled:opacity-30 disabled:cursor-not-allowed disabled:no-underline"
      >
        Clear all
      </button>
    </div>
  );
}
