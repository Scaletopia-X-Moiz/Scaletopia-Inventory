"use client";

import { useEffect, useState, useTransition } from "react";
import { useRouter, usePathname, useSearchParams } from "next/navigation";
import { FilterChipGroup, type ChipOption } from "@/components/companies/filter-chip-group";
import { FilterPopover } from "@/components/shared/filter-popover";
import { CLS_CONF_PARAM, CLS_PARAM_PREFIX, type ClassificationField } from "@/lib/data/classification-shared";
import { SingleSelectGroup } from "@/components/people/single-select-group";
import { US_STATES } from "@/lib/data/state";
import type { ClientOption } from "@/lib/data/clients";

type Facets = Record<string, { id: string; count: number }[]>;

let registryCache: ClassificationField[] | null = null;

/** Filters on the classification store (industry, qualification, e-commerce axes, multi-tag niches),
 * the US State filter, the Enriched filters and "hide blocklisted for client". All state lives in the
 * URL (`cls.<field>`, `cls.<field>_exclude`, `clsconf`, `state`, `state_exclude`, `blockClient`,
 * `enriched`, `enrichedFrom`, `enrichedTo`, `pipelineVersion`), the same on the Companies and People
 * pages. Facet counts come from /api/<entity>/classification-facets and narrow by every other
 * active filter; on the People page they count people and every filter reads the person's company. */
export function ClassificationFilters({
  clientOptions,
  entity = "companies",
}: {
  clientOptions: ClientOption[];
  entity?: "companies" | "people";
}) {
  const router = useRouter();
  const pathname = usePathname();
  const searchParams = useSearchParams();
  const [, startTransition] = useTransition();
  const [registry, setRegistry] = useState<ClassificationField[]>(registryCache ?? []);
  const [facets, setFacets] = useState<Facets>({});
  const [loading, setLoading] = useState(true);
  const [versions, setVersions] = useState<{ id: string; count: number }[]>([]);

  useEffect(() => {
    if (registryCache) return;
    fetch("/api/classification-fields")
      .then((r) => r.json())
      .then((r: ClassificationField[]) => {
        registryCache = r;
        setRegistry(r);
      })
      .catch(() => {});
  }, []);

  useEffect(() => {
    fetch("/api/companies/pipeline-versions")
      .then((r) => r.json())
      .then(setVersions)
      .catch(() => {});
  }, []);

  const qs = searchParams.toString();
  useEffect(() => {
    let cancelled = false;
    fetch(`/api/${entity}/classification-facets?${qs}`)
      .then((r) => r.json())
      .then((f: Facets) => !cancelled && setFacets(f))
      .catch(() => {})
      .finally(() => !cancelled && setLoading(false));
    return () => {
      cancelled = true;
    };
  }, [qs, entity]);

  function navigate(mutate: (p: URLSearchParams) => void) {
    const params = new URLSearchParams(searchParams.toString());
    mutate(params);
    params.delete("page");
    startTransition(() => router.replace(`${pathname}?${params.toString()}`, { scroll: false }));
  }

  function toggle(param: string, other: string, id: string) {
    navigate((p) => {
      p.delete(other, id);
      const cur = p.getAll(param);
      p.delete(param);
      for (const v of cur.includes(id) ? cur.filter((x) => x !== id) : [...cur, id]) p.append(param, v);
    });
  }

  const count = (param: string) => searchParams.getAll(param).length + searchParams.getAll(`${param}_exclude`).length;
  const classificationCount = registry.reduce((n, f) => n + count(CLS_PARAM_PREFIX + f.key), 0);

  const optionsFor = (f: ClassificationField): ChipOption[] =>
    f.values.map((v) => ({
      id: v.value,
      label: v.parentValue ? `${v.label}` : v.label,
      count: facets[f.key]?.find((x) => x.id === v.value)?.count ?? 0,
    }));

  const stateOptions: ChipOption[] = US_STATES.map((s) => ({ id: s.code, label: s.name }));
  const blockClient = searchParams.get("blockClient") ?? "";

  return (
    <>
      <FilterPopover
        label="Classification"
        count={classificationCount + (searchParams.get(CLS_CONF_PARAM) ? 1 : 0)}
        contentClassName="w-[min(400px,calc(100vw-24px))] max-h-[min(36rem,var(--radix-popover-content-available-height))]"
      >
        <div className="flex w-full flex-col gap-4 overflow-y-auto pr-1">
          {registry.map((f) => {
            const param = CLS_PARAM_PREFIX + f.key;
            return (
              <FilterChipGroup
                key={f.key}
                loading={loading}
                title={f.industry ? `${f.label} (${f.industry})` : f.label}
                searchable={f.values.length > 12}
                options={optionsFor(f)}
                selected={searchParams.getAll(param)}
                excluded={searchParams.getAll(`${param}_exclude`)}
                onToggle={(id) => toggle(param, `${param}_exclude`, id)}
                onToggleExclude={(id) => toggle(`${param}_exclude`, param, id)}
              />
            );
          })}
          <label className="flex items-center gap-2 border-t border-rule pt-3 text-xs text-ink-mute">
            Min confidence
            <input
              type="number"
              min={0}
              max={1}
              step={0.05}
              defaultValue={searchParams.get(CLS_CONF_PARAM) ?? ""}
              placeholder="0 to 1"
              onBlur={(e) =>
                navigate((p) => (e.target.value ? p.set(CLS_CONF_PARAM, e.target.value) : p.delete(CLS_CONF_PARAM)))
              }
              className="w-20 rounded border border-rule bg-card px-2 py-1 text-xs text-ink outline-none"
            />
          </label>
        </div>
      </FilterPopover>

      <FilterPopover
        label="Enriched"
        count={(searchParams.get("enriched") ? 1 : 0) + (searchParams.get("enrichedFrom") || searchParams.get("enrichedTo") ? 1 : 0) + count("pipelineVersion")}
      >
        <div className="flex w-72 flex-col gap-4 text-xs text-ink-mute">
          <SingleSelectGroup
            title="Enriched"
            value={searchParams.get("enriched") ?? "any"}
            onChange={(id) => navigate((p) => (id === "any" ? p.delete("enriched") : p.set("enriched", id)))}
            options={[
              { id: "any", label: "Any" },
              { id: "yes", label: "Yes" },
              { id: "no", label: "No" },
            ]}
          />
          <div>
            <p className="mb-2 font-medium">Enriched at</p>
            <div className="flex items-center gap-2">
              {(["enrichedFrom", "enrichedTo"] as const).map((param, i) => (
                <label key={param} className="flex items-center gap-1">
                  {i === 0 ? "From" : "To"}
                  <input
                    type="date"
                    value={searchParams.get(param) ?? ""}
                    onChange={(e) => navigate((p) => (e.target.value ? p.set(param, e.target.value) : p.delete(param)))}
                    className="rounded border border-rule bg-card px-1.5 py-1 text-xs text-ink outline-none"
                  />
                </label>
              ))}
            </div>
          </div>
          <FilterChipGroup
            title="Pipeline version"
            options={versions.map((v) => ({ id: v.id, label: v.id, count: v.count }))}
            selected={searchParams.getAll("pipelineVersion")}
            onToggle={(id) => toggle("pipelineVersion", "pipelineVersion_exclude", id)}
          />
        </div>
      </FilterPopover>

      <FilterPopover label="State" count={count("state")}>
        <FilterChipGroup
          title="State (US)"
          searchable
          options={stateOptions}
          selected={searchParams.getAll("state")}
          excluded={searchParams.getAll("state_exclude")}
          onToggle={(id) => toggle("state", "state_exclude", id)}
          onToggleExclude={(id) => toggle("state_exclude", "state", id)}
        />
      </FilterPopover>

      <FilterPopover label="Blocklist" count={blockClient ? 1 : 0}>
        <div className="flex w-64 flex-col gap-2 text-xs text-ink-mute">
          <p className="font-medium">Hide blocklisted for client</p>
          <select
            value={blockClient}
            onChange={(e) => navigate((p) => (e.target.value ? p.set("blockClient", e.target.value) : p.delete("blockClient")))}
            className="rounded border border-rule bg-card px-2 py-1.5 text-sm text-ink"
          >
            <option value="">Off</option>
            {clientOptions.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
        </div>
      </FilterPopover>
    </>
  );
}
