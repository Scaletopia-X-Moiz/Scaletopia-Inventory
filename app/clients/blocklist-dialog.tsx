"use client";

import { useEffect, useRef, useState, useTransition } from "react";
import { Dialog } from "radix-ui";
import { Loader2, ShieldBan, X } from "lucide-react";
import { guessBlocklistColumn, parseCsv, type BlocklistColumnKind } from "@/lib/data/blocklist-csv";
import {
  addBlocklistAction,
  getBlocklistAction,
  importBlocklistAction,
  removeBlocklistAction,
  type BlocklistView,
} from "./actions";

function summarize(r: { added: number; existing: number; skipped_freemail: number; invalid: number }): string {
  return `Added ${r.added}, already there ${r.existing}, skipped free-mail ${r.skipped_freemail}, invalid ${r.invalid}.`;
}

/** Why a row is on the blocklist (client_blocklist.reason). */
const REASON_LABELS: Record<string, string> = {
  meeting_booked: "Meeting booked",
  threat: "Threat",
  wrong_number: "Wrong number",
  imported: "Imported",
  manual: "Manual",
  contacted: "Contacted",
};

/** Per-client blocklist drawer: count, search, add one, remove one, CSV import with a column
 * picker (domain, website or email). Rows show their key (domain, email or phone) and reason. */
export function BlocklistDialog({ clientId, clientName }: { clientId: string; clientName: string }) {
  const [open, setOpen] = useState(false);
  const [view, setView] = useState<BlocklistView | null>(null);
  const [search, setSearch] = useState("");
  const [message, setMessage] = useState<string | null>(null);
  const [addValue, setAddValue] = useState("");
  const [csv, setCsv] = useState<{ header: string[]; rows: string[][]; col: number; kind: BlocklistColumnKind } | null>(null);
  const [isPending, startTransition] = useTransition();
  const fileRef = useRef<HTMLInputElement>(null);

  function refresh(q = search) {
    startTransition(async () => setView(await getBlocklistAction(clientId, q)));
  }

  useEffect(() => {
    if (open) refresh("");
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open]);

  async function onFile(file: File | undefined) {
    if (!file) return;
    const parsed = parseCsv(await file.text());
    if (parsed.length === 0) return setMessage("That file is empty.");
    const guess = guessBlocklistColumn(parsed[0]);
    setCsv({
      header: parsed[0],
      rows: guess ? parsed.slice(1) : parsed,
      col: guess?.index ?? 0,
      kind: guess?.kind ?? "domain",
    });
  }

  function runImport() {
    if (!csv) return;
    const values = csv.rows.map((r) => r[csv.col] ?? "");
    startTransition(async () => {
      const res = await importBlocklistAction(clientId, csv.kind, values);
      setMessage("error" in res ? res.error : summarize(res));
      setCsv(null);
      if (fileRef.current) fileRef.current.value = "";
      setView(await getBlocklistAction(clientId, search));
    });
  }

  function add() {
    if (!addValue.trim()) return;
    startTransition(async () => {
      const res = await addBlocklistAction(clientId, addValue);
      setMessage("error" in res ? res.error : summarize(res));
      setAddValue("");
      setView(await getBlocklistAction(clientId, search));
    });
  }

  function remove(id: string) {
    startTransition(async () => {
      const res = await removeBlocklistAction(clientId, id);
      if (res.error) setMessage(res.error);
      setView(await getBlocklistAction(clientId, search));
    });
  }

  return (
    <Dialog.Root open={open} onOpenChange={setOpen}>
      <Dialog.Trigger asChild>
        <button
          type="button"
          className="inline-flex items-center gap-1.5 rounded-md border border-rule px-2 py-1 text-xs text-ink-soft hover:bg-hover"
        >
          <ShieldBan className="size-3.5" />
          Blocklist
        </button>
      </Dialog.Trigger>
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 z-40 bg-black/40" />
        <Dialog.Content className="fixed left-1/2 top-1/2 z-50 flex max-h-[85vh] w-full max-w-2xl -translate-x-1/2 -translate-y-1/2 flex-col rounded-xl border border-rule bg-card p-5 shadow-xl outline-none">
          <div className="mb-3 flex items-start justify-between gap-3">
            <div>
              <Dialog.Title className="text-sm font-semibold text-ink">Blocklist for {clientName}</Dialog.Title>
              <Dialog.Description className="mt-0.5 text-xs text-ink-soft">
                {view ? `${view.count} entries` : "Loading"}
                {view?.lastAdded ? `, last added ${new Date(view.lastAdded).toLocaleDateString()}` : ""}. Blocked
                domains, emails and phone numbers can be hidden on the Companies and People pages and are skipped when pushing for this client.
              </Dialog.Description>
            </div>
            <Dialog.Close asChild>
              <button type="button" aria-label="Close" className="inline-flex size-7 items-center justify-center rounded-md text-ink-soft hover:bg-hover">
                <X className="size-4" />
              </button>
            </Dialog.Close>
          </div>

          <div className="mb-3 flex flex-wrap items-center gap-2">
            <input
              value={addValue}
              onChange={(e) => setAddValue(e.target.value)}
              onKeyDown={(e) => e.key === "Enter" && add()}
              placeholder="Add a domain, email or phone"
              className="min-w-0 flex-1 rounded-md border border-rule bg-transparent px-2 py-1.5 text-xs"
            />
            <button type="button" onClick={add} disabled={isPending} className="rounded-md bg-ink px-3 py-1.5 text-xs text-card disabled:opacity-50">
              Add
            </button>
            <label className="cursor-pointer rounded-md border border-rule px-3 py-1.5 text-xs text-ink-soft hover:bg-hover">
              Upload CSV
              <input ref={fileRef} type="file" accept=".csv,text/csv" className="hidden" onChange={(e) => onFile(e.target.files?.[0])} />
            </label>
          </div>

          {csv && (
            <div className="mb-3 flex flex-wrap items-center gap-2 rounded-md border border-rule bg-hover/40 p-2 text-xs">
              <span>{csv.rows.length} rows. Column:</span>
              <select value={csv.col} onChange={(e) => setCsv({ ...csv, col: Number(e.target.value) })} className="rounded border border-rule bg-card px-1 py-1">
                {csv.header.map((h, i) => (
                  <option key={i} value={i}>
                    {h.trim() || `Column ${i + 1}`}
                  </option>
                ))}
              </select>
              <span>holds a</span>
              <select value={csv.kind} onChange={(e) => setCsv({ ...csv, kind: e.target.value as BlocklistColumnKind })} className="rounded border border-rule bg-card px-1 py-1">
                <option value="domain">domain</option>
                <option value="website">website</option>
                <option value="email">email</option>
              </select>
              <button type="button" onClick={runImport} disabled={isPending} className="rounded-md bg-ink px-3 py-1 text-card disabled:opacity-50">
                Import
              </button>
              <button type="button" onClick={() => setCsv(null)} className="text-ink-soft underline">
                Cancel
              </button>
            </div>
          )}

          {message && <p className="mb-2 text-xs text-ink-soft">{message}</p>}

          <input
            value={search}
            onChange={(e) => {
              setSearch(e.target.value);
              refresh(e.target.value);
            }}
            placeholder="Search domains, emails, phones"
            className="mb-2 rounded-md border border-rule bg-transparent px-2 py-1.5 text-xs"
          />
          <div className="min-h-0 flex-1 overflow-y-auto rounded-md border border-rule">
            {isPending && !view && <Loader2 className="m-3 size-4 animate-spin" />}
            <table className="w-full text-xs">
              <tbody>
                {(view?.rows ?? []).map((r) => (
                  <tr key={r.id} className="border-b border-rule/60 last:border-0">
                    <td className="px-3 py-1.5 text-ink">
                      {r.domain ?? r.email ?? r.phone}
                      {!r.domain && <span className="ml-1 text-ink-mute">({r.email ? "email" : "phone"})</span>}
                    </td>
                    <td className="px-3 py-1.5 text-ink-mute">{REASON_LABELS[r.reason] ?? r.reason}</td>
                    <td className="px-3 py-1.5 text-ink-mute">{new Date(r.addedAt).toLocaleDateString()}</td>
                    <td className="px-3 py-1.5 text-right">
                      <button type="button" onClick={() => remove(r.id)} className="text-ink-soft underline">
                        Remove
                      </button>
                    </td>
                  </tr>
                ))}
                {view && view.rows.length === 0 && (
                  <tr>
                    <td className="px-3 py-3 text-ink-mute">Nothing on this blocklist yet.</td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
