"use client";

import { useState } from "react";
import { Loader2 } from "lucide-react";
import { formatAbsoluteDateTime, timeAgo } from "@/lib/utils";

export interface ActivityRow {
  id: number;
  user_email: string | null;
  action: string;
  details: Record<string, unknown>;
  created_at: string;
}

const ACTION_LABELS: Record<string, string> = {
  "auth.login": "Signed in",
  "auth.logout": "Signed out",
  "import.enqueue": "Queued import",
  "import.run": "Ran import",
  "clay.push": "Pushed to Clay",
  "verify.reverify": "Reverified (bulk)",
  "verify.reverify_one": "Reverified record",
  "companies.clean_names": "Cleaned names (bulk)",
  "companies.delete": "Deleted companies",
  "people.delete": "Deleted people",
  "user.invite": "Invited user",
  "user.invite_accepted": "Accepted invite",
  "user.role_change": "Changed role",
  "user.remove": "Removed user",
  "ticket.create": "Filed ticket",
  "ticket.update": "Edited ticket",
  "ticket.status_change": "Changed ticket status",
  "ticket.note_update": "Updated ticket note",
  "ticket.delete": "Deleted ticket",
};

function labelFor(action: string) {
  return ACTION_LABELS[action] ?? action;
}

/** Compact human summary of the details blob, tailored per action. */
function summarize(action: string, d: Record<string, unknown>): string {
  const parts: string[] = [];
  const push = (v: unknown) => v !== undefined && v !== null && parts.push(String(v));

  switch (action) {
    case "import.run":
      push(d.targetTable && `${d.targetTable}`);
      push(Number(d.stageCount) > 1 ? `stage ${d.stage}/${d.stageCount}` : undefined);
      push(d.sourceKey && `from ${d.sourceKey}`);
      // Legacy failure entries carry no counts; don't invent "0 new · 0 updated".
      if (d.insertedCount !== undefined || d.updatedCount !== undefined || d.failedCount !== undefined) {
        push(
          `${d.insertedCount ?? 0} new · ${d.updatedCount ?? 0} updated · ${d.failedCount ?? 0} failed`
        );
      }
      push(d.error && `error: ${d.error}`);
      break;
    case "import.enqueue":
      push(Array.isArray(d.stages) && d.stages.join(" + "));
      push(d.sourceKey && `from ${d.sourceKey}`);
      push(d.fileName);
      break;
    case "clay.push":
      push(d.target);
      push(`${d.pushed ?? 0} pushed · ${d.errors ?? 0} errors`);
      break;
    case "verify.reverify":
      push(`${d.target} ${d.kind}`);
      push(`${d.verified ?? 0} verified · ${d.errors ?? 0} errors`);
      break;
    case "verify.reverify_one":
      push(`${d.target} ${d.kind}`);
      break;
    case "companies.clean_names":
      push(`${d.cleaned ?? 0} cleaned · ${d.skipped ?? 0} skipped · ${d.errors ?? 0} errors`);
      break;
    case "companies.delete":
    case "people.delete":
      push(`${d.companies ?? 0} companies · ${d.people ?? 0} people`);
      break;
    case "user.invite":
      push(d.email);
      break;
    case "user.role_change":
      push(d.email && `${d.email} → ${d.role}`);
      break;
    case "user.remove":
      push(d.email);
      break;
    case "user.invite_accepted":
      push(d.email);
      break;
    case "ticket.create":
      push(d.title);
      break;
    case "ticket.update":
      push(d.title);
      break;
    case "ticket.status_change":
      push(`#${d.ticket_id}`);
      push(`${d.from} → ${d.to}`);
      break;
    case "ticket.note_update":
      push(`#${d.ticket_id}`);
      break;
    case "ticket.delete":
      push(d.title);
      break;
  }
  return parts.filter(Boolean).join(" · ");
}

export function ActivityView({
  rows: initialRows,
  initialHasMore,
}: {
  rows: ActivityRow[];
  initialHasMore: boolean;
}) {
  const [rows, setRows] = useState(initialRows);
  const [hasMore, setHasMore] = useState(initialHasMore);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function loadMore() {
    setLoading(true);
    setError(null);
    try {
      const res = await fetch(`/api/activity?offset=${rows.length}`);
      const body = await res.json();
      if (!res.ok) throw new Error(body.error ?? "Failed to load more activity.");
      setRows((prev) => [...prev, ...body.rows]);
      setHasMore(Boolean(body.hasMore));
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to load more activity.");
    } finally {
      setLoading(false);
    }
  }

  if (rows.length === 0) {
    return (
      <div className="rounded-xl border border-rule bg-card p-8 text-center text-sm text-ink-soft">
        No activity recorded yet.
      </div>
    );
  }

  return (
    <div className="flex flex-col gap-4">
      <div className="overflow-x-auto rounded-xl border border-rule bg-card">
        <table className="w-full min-w-[640px] text-sm">
          <thead>
            <tr className="border-b border-rule text-left text-xs text-ink-mute">
              <th className="px-4 py-3 font-medium">Who</th>
              <th className="px-4 py-3 font-medium">Action</th>
              <th className="px-4 py-3 font-medium">Details</th>
              <th className="px-4 py-3 font-medium">When</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.id} className="border-b border-rule/60 last:border-0">
                <td className="px-4 py-3 text-ink">{r.user_email ?? "—"}</td>
                <td className="px-4 py-3">
                  <span className="inline-flex items-center rounded bg-hover px-2 py-0.5 text-xs font-medium text-ink">
                    {labelFor(r.action)}
                  </span>
                </td>
                <td className="px-4 py-3 text-ink-soft">
                  {summarize(r.action, r.details ?? {}) || "—"}
                </td>
                <td className="whitespace-nowrap px-4 py-3 text-ink-soft" title={formatAbsoluteDateTime(r.created_at)}>
                  {timeAgo(r.created_at)}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {error && <p className="text-center text-xs text-red-500">{error}</p>}

      {hasMore && (
        <button
          type="button"
          onClick={loadMore}
          disabled={loading}
          className="flex items-center justify-center gap-2 self-center rounded-lg border border-rule bg-card px-4 py-2 text-sm font-medium text-ink transition-opacity hover:opacity-90 disabled:opacity-60"
        >
          {loading && <Loader2 size={15} className="animate-spin" />}
          Load more
        </button>
      )}
    </div>
  );
}
