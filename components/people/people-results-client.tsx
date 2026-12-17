"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useSearchParams } from "next/navigation";
import { AlertDialog } from "radix-ui";
import { X } from "lucide-react";
import type { PersonListResult } from "@/lib/data/people";
import type { ClientOption } from "@/lib/data/clients";
import { virtualColumnIdentity } from "@/lib/data/virtual-columns";
import { PeopleTable, type PeopleTableSelection } from "@/components/people/people-table";
import { VirtualColumnsBar } from "@/components/companies/virtual-columns-bar";
import { useVirtualColumnsState } from "@/components/companies/use-virtual-columns";
import { Pagination } from "@/components/companies/pagination";
import { ExportButton } from "@/components/people/export-button";
import { DeleteRecordsButton } from "@/components/shared/delete-records-button";
import { PushToClayButton } from "@/components/people/push-to-clay-button";
import { PushToGhlButton } from "@/components/people/push-to-ghl-button";
import { RefreshGhlActivityButton } from "@/components/people/refresh-ghl-activity-button";
import { PushToEmailBisonButton } from "@/components/people/push-to-emailbison-button";
import { PushToEmailBisonCampaignButton } from "@/components/people/push-to-emailbison-campaign-button";
import { ReverifyFilteredButton } from "@/components/shared/reverify-filtered-button";
import { SkeletonTable } from "@/components/shared/skeleton-loaders";
import { isAnyDialogOpen, subscribeToDialogStack } from "@/components/shared/dialog-stack";

const cache = new Map<string, PersonListResult>();

export function PeopleResultsClient({ clientOptions }: { clientOptions: ClientOption[] }) {
  const searchParams = useSearchParams();
  const paramsStr = searchParams.toString();
  const hit = cache.get(paramsStr) ?? null;
  const [result, setResult] = useState<PersonListResult | null>(hit);
  const [loading, setLoading] = useState(hit === null);
  const [error, setError] = useState(false);
  const abortRef = useRef<AbortController | null>(null);

  const load = useCallback(() => {
    abortRef.current?.abort();
    const controller = new AbortController();
    abortRef.current = controller;

    const cached = cache.get(paramsStr);
    if (cached) {
      setResult(cached);
      setLoading(false);
    } else {
      setLoading(true);
      setError(false);
    }

    fetch(`/api/people/results?${paramsStr}`, { signal: controller.signal })
      .then((r) => {
        if (!r.ok) throw new Error(`${r.status}`);
        return r.json();
      })
      .then((data: PersonListResult) => {
        cache.set(paramsStr, data);
        setResult(data);
        setLoading(false);
      })
      .catch((err) => {
        if (err.name !== "AbortError") {
          setLoading(false);
          setError(true);
        }
      });
  }, [paramsStr]);

  useEffect(() => {
    load();
    return () => abortRef.current?.abort();
  }, [load]);

  /** Row selection for the toolbar's targeted actions (Refresh activity).
   *
   * Scoped to the *filter*, not the page: paging is just moving a window over
   * one result set, so ids picked on page 1 stay picked on page 2. Changing
   * any other param changes which people exist, and keeping ids the user can
   * no longer see would mean acting on rows they believe they dismissed — so
   * the selection is dropped whenever the filter identity changes. */
  const filterKey = useMemo(() => {
    const params = new URLSearchParams(paramsStr);
    params.delete("page");
    params.sort();
    return params.toString();
  }, [paramsStr]);
  const [selectedIds, setSelectedIds] = useState<ReadonlySet<string>>(() => new Set());
  // Reset during render rather than in an effect: React re-runs this render
  // before committing, so the table never paints one frame with stale ids
  // against the new filter (and it keeps the set-state-in-effect rule happy).
  const [selectionFilterKey, setSelectionFilterKey] = useState(filterKey);
  if (selectionFilterKey !== filterKey) {
    setSelectionFilterKey(filterKey);
    setSelectedIds(new Set());
  }

  const clearSelection = useCallback(() => setSelectedIds(new Set()), []);
  const rows = result?.rows;
  const selection = useMemo<PeopleTableSelection>(
    () => ({
      selectedIds,
      toggleRow: (id, selected) =>
        setSelectedIds((prev) => {
          const next = new Set(prev);
          if (selected) next.add(id);
          else next.delete(id);
          return next;
        }),
      togglePage: (selected) =>
        setSelectedIds((prev) => {
          const next = new Set(prev);
          for (const row of rows ?? []) {
            if (selected) next.add(row.id);
            else next.delete(row.id);
          }
          return next;
        }),
    }),
    [selectedIds, rows]
  );
  const selectedIdList = useMemo(() => [...selectedIds], [selectedIds]);

  const {
    activeColumns: virtualColumns,
    activeFilterSet: virtualFilterSet,
    addColumn: addVirtualColumn,
    removeColumn: removeVirtualColumn,
    setFilterSet: setVirtualFilterSet,
    clearAll: clearVirtualColumns,
  } = useVirtualColumnsState("people");

  // After a Clay push completes, offer to remove any active virtual columns
  // (ticket #41, mirroring ticket #40's Companies wiring) — a no-op prompt if
  // none are active.
  const [showRemoveColumnsPrompt, setShowRemoveColumnsPrompt] = useState(false);
  // A push's `onDone` can fire while that push button's own dialog is still
  // showing its "Push complete" summary (GHL/EmailBison/EmailBison
  // Campaign) — opening this prompt right away would stack it on top and
  // obscure the summary (issue #89). If something else is open when onDone
  // fires, defer via pendingRemovePromptRef and open once the dialog stack
  // notifies us it has drained, rather than opening unconditionally.
  const pendingRemovePromptRef = useRef(false);
  const handlePushDone = useCallback(() => {
    if (virtualColumns.length === 0) return;
    if (isAnyDialogOpen()) {
      pendingRemovePromptRef.current = true;
    } else {
      setShowRemoveColumnsPrompt(true);
    }
  }, [virtualColumns.length]);
  useEffect(() => {
    return subscribeToDialogStack(() => {
      if (pendingRemovePromptRef.current && !isAnyDialogOpen()) {
        pendingRemovePromptRef.current = false;
        setShowRemoveColumnsPrompt(true);
      }
    });
  }, []);

  /** Distinct values already on screen per virtual column — the instant seed
   * the Text `is` value picker shows before the discovery RPC resolves the
   * fuller, authoritative set (ticket #38, mirrored for People). */
  const onScreenValues = useMemo(() => {
    const acc: Record<string, Set<string>> = {};
    for (const col of virtualColumns) acc[virtualColumnIdentity(col.source, col.key, "person")] = new Set<string>();
    for (const row of result?.rows ?? []) {
      for (const col of virtualColumns) {
        const identity = virtualColumnIdentity(col.source, col.key, "person");
        const v = row.virtualColumnValues?.[identity];
        if (typeof v === "string") {
          const t = v.trim();
          if (t) acc[identity].add(t);
        } else if (typeof v === "number" || typeof v === "boolean") {
          acc[identity].add(String(v));
        }
      }
    }
    return Object.fromEntries(Object.entries(acc).map(([k, s]) => [k, [...s]]));
  }, [result, virtualColumns]);

  const exportHref = `/people/export?${paramsStr}`;

  if (loading) {
    return (
      <div className="flex flex-col gap-6">
        <div className="h-4 w-28 rounded bg-rule animate-pulse" />
        <SkeletonTable rows={12} />
      </div>
    );
  }

  if (error || !result) {
    return (
      <p className="text-sm text-ink-soft">Failed to load people. Please refresh.</p>
    );
  }

  return (
    <>
      <div className="flex items-baseline justify-between gap-3">
        <div className="flex items-baseline gap-3">
          <h2 className="text-sm font-semibold text-ink">
            {result.total.toLocaleString("en-US")} people
          </h2>
          {selectedIdList.length > 0 && (
            <span className="inline-flex items-center gap-1.5 whitespace-nowrap text-xs text-ink-soft">
              {selectedIdList.length.toLocaleString("en-US")} selected
              <button
                type="button"
                onClick={clearSelection}
                className="inline-flex items-center gap-0.5 rounded text-ink-mute transition-smooth hover:text-ink focus-visible:ring-2 focus-visible:ring-stamp/50"
                aria-label="Clear selection"
              >
                <X size={12} />
                Clear
              </button>
            </span>
          )}
        </div>
        <div className="flex items-center gap-2">
          <DeleteRecordsButton
            kind="people"
            ids={selectedIdList}
            onDeleted={() => {
              cache.clear();
              clearSelection();
              load();
            }}
          />
          <ReverifyFilteredButton
            endpoint="/api/people/reverify"
            paramsStr={paramsStr}
            total={result.total}
            noun="people"
            fieldLabel="email"
            onDone={load}
          />
          <ReverifyFilteredButton
            endpoint="/api/people/reverify-phone"
            paramsStr={paramsStr}
            total={result.total}
            noun="people"
            fieldLabel="phone number"
            providerName="ClearoutPhone"
            onDone={load}
          />
          <PushToClayButton paramsStr={paramsStr} total={result.total} onDone={handlePushDone} />
          <PushToGhlButton
            paramsStr={paramsStr}
            total={result.total}
            virtualColumns={virtualColumns}
            onDone={handlePushDone}
          />
          <RefreshGhlActivityButton
            paramsStr={paramsStr}
            selectedIds={selectedIdList}
            // Every sub-account, including the inactive ones: people were
            // pushed to those too, and the dialog has to be able to name and
            // narrow to them.
            clients={clientOptions}
            onDone={handlePushDone}
          />
          <PushToEmailBisonButton
            paramsStr={paramsStr}
            total={result.total}
            virtualColumns={virtualColumns}
            onDone={handlePushDone}
          />
          <PushToEmailBisonCampaignButton
            paramsStr={paramsStr}
            total={result.total}
            virtualColumns={virtualColumns}
            onDone={handlePushDone}
          />
          <ExportButton href={exportHref} />
        </div>
      </div>

      <VirtualColumnsBar
        activeColumns={virtualColumns}
        activeFilterSet={virtualFilterSet}
        addColumn={addVirtualColumn}
        removeColumn={removeVirtualColumn}
        setFilterSet={setVirtualFilterSet}
        onScreenValues={onScreenValues}
        endpoint="/api/enrichment-fields"
        selfEntity="person"
      />

      <PeopleTable rows={result.rows} virtualColumns={virtualColumns} selection={selection} />

      <Pagination
        page={result.page}
        pageSize={result.pageSize}
        total={result.total}
        searchParams={new URLSearchParams(paramsStr)}
      />

      <AlertDialog.Root open={showRemoveColumnsPrompt} onOpenChange={setShowRemoveColumnsPrompt}>
        <AlertDialog.Portal>
          <AlertDialog.Overlay className="fixed inset-0 z-40 bg-black/60" />
          <AlertDialog.Content className="fixed top-[28%] left-1/2 z-50 w-full max-w-sm -translate-x-1/2 rounded-xl border border-rule bg-popover p-5 shadow-2xl outline-none">
            <AlertDialog.Title className="text-sm font-semibold text-ink">
              Remove temporary columns?
            </AlertDialog.Title>
            <AlertDialog.Description className="mt-2 text-sm text-ink-soft">
              The push finished. {virtualColumns.length} enrichment{" "}
              {virtualColumns.length === 1 ? "column is" : "columns are"} still active on this
              view — remove {virtualColumns.length === 1 ? "it" : "them"} now, or keep{" "}
              {virtualColumns.length === 1 ? "it" : "them"} until they expire.
            </AlertDialog.Description>
            <div className="mt-5 flex justify-end gap-2">
              <AlertDialog.Cancel asChild>
                <button
                  type="button"
                  className="rounded-md border border-rule px-3 py-1.5 text-xs font-medium text-ink transition-smooth hover:bg-hover focus-visible:ring-2 focus-visible:ring-stamp/50"
                >
                  No, keep them
                </button>
              </AlertDialog.Cancel>
              <button
                type="button"
                onClick={() => {
                  clearVirtualColumns();
                  setShowRemoveColumnsPrompt(false);
                }}
                className="rounded-md bg-stamp px-3 py-1.5 text-xs font-medium text-white transition-smooth hover:opacity-90 focus-visible:ring-2 focus-visible:ring-stamp/50"
              >
                Yes, remove
              </button>
            </div>
          </AlertDialog.Content>
        </AlertDialog.Portal>
      </AlertDialog.Root>
    </>
  );
}
