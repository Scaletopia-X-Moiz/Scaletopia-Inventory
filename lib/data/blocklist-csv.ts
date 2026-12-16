/** Minimal CSV reader for blocklist imports (quoted cells, CRLF). Pure, no server imports, so the
 * Clients page can parse in the browser and send only the chosen column to the server. */
export function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = "";
  let quoted = false;
  const src = text.replace(/^﻿/, "");
  for (let i = 0; i < src.length; i++) {
    const ch = src[i];
    if (quoted) {
      if (ch === '"' && src[i + 1] === '"') {
        cell += '"';
        i++;
      } else if (ch === '"') quoted = false;
      else cell += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === ",") {
      row.push(cell);
      cell = "";
    } else if (ch === "\n" || ch === "\r") {
      if (ch === "\r" && src[i + 1] === "\n") i++;
      row.push(cell);
      cell = "";
      if (row.some((c) => c.trim() !== "")) rows.push(row);
      row = [];
    } else cell += ch;
  }
  row.push(cell);
  if (row.some((c) => c.trim() !== "")) rows.push(row);
  return rows;
}

export type BlocklistColumnKind = "domain" | "website" | "email";

/** Guess which column holds what from the header row: returns the column index and kind, or null
 * when no header looks right (the user then picks one). */
export function guessBlocklistColumn(header: string[]): { index: number; kind: BlocklistColumnKind } | null {
  const names = header.map((h) => h.trim().toLowerCase());
  for (const kind of ["domain", "website", "email"] as const) {
    const index = names.findIndex((n) => n === kind || n.includes(kind) || (kind === "website" && n === "url"));
    if (index >= 0) return { index, kind };
  }
  return null;
}
