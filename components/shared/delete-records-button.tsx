"use client";

import { useEffect, useState } from "react";
import { AlertDialog } from "radix-ui";
import { Loader2, Trash2 } from "lucide-react";
import { cn } from "@/lib/utils";
import { showToast } from "@/components/shared/toast";
import { useRegisterDialogOpen } from "@/components/shared/dialog-stack";
import { useSession } from "@/components/dashboard/session-context";

interface Counts {
  companies: number;
  people: number;
  push_records: number;
  ghl_messages: number;
}

type Status = "idle" | "confirming" | "deleting";

const fmt = (n: number) => n.toLocaleString("en-US");

/** Delete button for admin / dev users (renders nothing for anyone else; the API enforces the same).
 * Used twice: the list toolbar (ids = the ticked rows) and a record page (one id, then `onDeleted`
 * sends the user back to the list). Opening the dialog asks the API for a dry run so the confirmation
 * shows the real counts, including the people a company delete takes with it. */
export function DeleteRecordsButton({
  kind,
  ids,
  label,
  onDeleted,
  className,
}: {
  kind: "companies" | "people";
  ids: string[];
  /** Name shown for a single record in the dialog, e.g. the company name. */
  label?: string;
  onDeleted?: () => void;
  className?: string;
}) {
  const session = useSession();
  const allowed = session?.role === "admin" || session?.role === "dev";
  const [status, setStatus] = useState<Status>("idle");
  const [counts, setCounts] = useState<Counts | null>(null);
  const [error, setError] = useState<string | null>(null);
  useRegisterDialogOpen(status !== "idle");

  const endpoint = `/api/${kind}/delete`;
  const tooMany = ids.length > 1000;

  useEffect(() => {
    if (status !== "confirming") return;
    let cancelled = false;
    fetch(endpoint, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ ids, dryRun: true }),
    })
      .then(async (r) => {
        const data = await r.json();
        if (!r.ok) throw new Error(data.error ?? `Request failed (${r.status})`);
        if (!cancelled) setCounts(data);
      })
      .catch((e: Error) => {
        if (!cancelled) setError(e.message);
      });
    return () => {
      cancelled = true;
    };
    // ids identity changes while the dialog is open would restart the preview; the list is fixed once open.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [status, endpoint]);

  if (!allowed || ids.length === 0) return null;

  async function confirm() {
    setStatus("deleting");
    try {
      const r = await fetch(endpoint, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ ids }),
      });
      const data = await r.json();
      if (!r.ok) throw new Error(data.error ?? `Request failed (${r.status})`);
      const parts = [`${fmt(data.companies)} ${data.companies === 1 ? "company" : "companies"}`];
      if (kind === "people" || data.people > 0) parts.push(`${fmt(data.people)} ${data.people === 1 ? "person" : "people"}`);
      showToast(`Deleted ${kind === "companies" ? parts.join(" and ") : parts[parts.length - 1]}.`, "success");
      setStatus("idle");
      onDeleted?.();
    } catch (e) {
      showToast((e as Error).message || "Delete failed.", "error");
      setStatus("confirming");
    }
  }

  const noun =
    kind === "companies"
      ? ids.length === 1 ? "company" : "companies"
      : ids.length === 1 ? "person" : "people";
  const busy = status === "deleting";

  return (
    <AlertDialog.Root
      open={status !== "idle"}
      onOpenChange={(open) => {
        if (!open && !busy) setStatus("idle");
      }}
    >
      <button
        type="button"
        onClick={() => {
          setCounts(null);
          setError(null);
          setStatus("confirming");
        }}
        className={cn(
          "inline-flex items-center gap-2 rounded-md border border-red-500/40 px-3 py-1.5 text-xs font-medium text-red-500 transition-smooth hover:bg-red-500/10 focus-visible:ring-2 focus-visible:ring-red-500/40",
          className
        )}
      >
        <Trash2 size={14} />
        {ids.length === 1 && label ? "Delete" : `Delete ${fmt(ids.length)} selected`}
      </button>

      <AlertDialog.Portal>
        <AlertDialog.Overlay className="fixed inset-0 z-40 bg-black/60" />
        <AlertDialog.Content className="fixed top-[28%] left-1/2 z-50 w-full max-w-md -translate-x-1/2 rounded-xl border border-rule bg-popover p-5 shadow-2xl outline-none">
          <AlertDialog.Title className="text-sm font-semibold text-ink">
            Delete {ids.length === 1 && label ? label : `${fmt(ids.length)} ${noun}`}?
          </AlertDialog.Title>
          <AlertDialog.Description asChild>
            <div className="mt-2 space-y-2 text-sm text-ink-soft">
              {tooMany ? (
                <p className="text-red-500">Select at most 1,000 records per delete.</p>
              ) : error ? (
                <p className="text-red-500">{error}</p>
              ) : counts === null ? (
                <p className="inline-flex items-center gap-2">
                  <Loader2 size={14} className="animate-spin" /> Counting what this removes...
                </p>
              ) : (
                <>
                  <p>
                    This removes{" "}
                    <strong className="text-ink">
                      {kind === "companies"
                        ? `${fmt(counts.companies)} ${counts.companies === 1 ? "company" : "companies"} and ${fmt(counts.people)} linked ${counts.people === 1 ? "person" : "people"}`
                        : `${fmt(counts.people)} ${counts.people === 1 ? "person" : "people"}`}
                    </strong>
                    {counts.push_records > 0 && <>, plus {fmt(counts.push_records)} push history {counts.push_records === 1 ? "record" : "records"}</>}
                    {counts.ghl_messages > 0 && <> and {fmt(counts.ghl_messages)} GHL {counts.ghl_messages === 1 ? "message" : "messages"}</>}
                    .
                  </p>
                  {counts.companies + counts.people === 0 && <p>Nothing to delete: those records are already gone.</p>}
                </>
              )}
              <p className="font-medium text-ink">This cannot be undone from the app.</p>
              <p className="text-xs text-ink-mute">
                A copy is kept in a backup table, so a developer can restore it from the database if needed.
              </p>
            </div>
          </AlertDialog.Description>

          <div className="mt-5 flex justify-end gap-2">
            <AlertDialog.Cancel asChild>
              <button
                type="button"
                disabled={busy}
                className="rounded-md border border-rule px-3 py-1.5 text-xs font-medium text-ink transition-smooth hover:bg-hover disabled:opacity-50 focus-visible:ring-2 focus-visible:ring-stamp/50"
              >
                Cancel
              </button>
            </AlertDialog.Cancel>
            <button
              type="button"
              onClick={confirm}
              disabled={busy || tooMany || counts === null || counts.companies + counts.people === 0}
              className="inline-flex items-center gap-2 rounded-md bg-red-600 px-3 py-1.5 text-xs font-medium text-white transition-smooth hover:opacity-90 disabled:cursor-not-allowed disabled:opacity-50 focus-visible:ring-2 focus-visible:ring-red-500/50"
            >
              {busy && <Loader2 size={14} className="animate-spin" />}
              Delete permanently
            </button>
          </div>
        </AlertDialog.Content>
      </AlertDialog.Portal>
    </AlertDialog.Root>
  );
}
