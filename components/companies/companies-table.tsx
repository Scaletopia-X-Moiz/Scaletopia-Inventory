"use client";

import Link from "next/link";
import { Tooltip } from "radix-ui";
import { Users } from "lucide-react";
import { cn } from "@/lib/utils";
import type { CompanyListRow } from "@/lib/data/companies";
import type { ActiveVirtualColumn } from "@/lib/data/virtual-columns";
import { virtualColumnIdentity } from "@/lib/data/virtual-columns";
import { SourceChip } from "@/components/companies/source-chip";
import { PeopleDrawerTrigger } from "@/components/companies/people-drawer-trigger";
import { EmailStatusBadge } from "@/components/people/email-status-badge";
import { PhoneStatusBadge } from "@/components/people/phone-status-badge";
import { formatValue } from "@/components/companies/enrichment-list";
import { mxProviderLabel } from "@/lib/data/mx-provider";
import { ScrollableTable } from "@/components/shared/scrollable-table";

function formatLastUpdated(value: string | null): string {
  if (!value) return "—";
  return new Date(value).toLocaleDateString("en-US", {
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  });
}

function locationOf(row: CompanyListRow): string {
  return [row.city, row.state, row.country].filter(Boolean).join(", ") || "—";
}

const HEADERS = [
  "Company Name",
  "Brand Name",
  "Domain",
  "LinkedIn",
  "Email",
  "ESP",
  "Phone",
  "Industry",
  "Employees",
  "People",
  "Location",
  "Source",
  "Last Updated",
  "Enriched",
  "Enriched at",
  "Pipeline version",
];

/** Row selection, owned by CompaniesResultsClient. Only passed for admin / dev users (it feeds Delete),
 * so the table renders without a checkbox column for everyone else. */
export interface CompaniesTableSelection {
  selectedIds: ReadonlySet<string>;
  toggleRow: (id: string, selected: boolean) => void;
  /** Selects/deselects every row currently rendered (the page). */
  togglePage: (selected: boolean) => void;
}

export function CompaniesTable({
  rows,
  virtualColumns = [],
  selection,
}: {
  rows: CompanyListRow[];
  virtualColumns?: ActiveVirtualColumn[];
  selection?: CompaniesTableSelection;
}) {
  if (rows.length === 0) {
    return (
      <div className="rounded-lg border border-dashed border-rule bg-card px-6 py-12 text-center text-sm text-ink-soft">
        No companies match these filters.
      </div>
    );
  }

  const selectedOnPage = selection
    ? rows.reduce((n, row) => (selection.selectedIds.has(row.id) ? n + 1 : n), 0)
    : 0;

  return (
    <ScrollableTable>
      <Tooltip.Provider delayDuration={200}>
      <table className="w-full min-w-[1680px] border-collapse text-sm">
        <thead>
          <tr className="border-b border-rule bg-card">
            {selection && (
              <th scope="col" className="w-10 px-3 py-2.5">
                <SelectCheckbox
                  checked={selectedOnPage > 0 && selectedOnPage === rows.length}
                  indeterminate={selectedOnPage > 0 && selectedOnPage < rows.length}
                  onChange={(next) => selection.togglePage(next)}
                  label="Select every company on this page"
                />
              </th>
            )}
            {HEADERS.map((h) => (
              <th
                key={h}
                className="whitespace-nowrap px-3 py-2.5 text-left text-xs font-semibold text-ink-soft"
              >
                {h}
              </th>
            ))}
            {virtualColumns.map((col) => (
              <th
                key={virtualColumnIdentity(col.source, col.key, "company")}
                className="whitespace-nowrap px-3 py-2.5 text-left text-xs font-semibold text-stamp"
              >
                <span className="inline-flex items-center gap-1">
                  {col.source === "person" && <Users size={14} className="text-ink-soft" />}
                  {col.key}
                </span>
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr key={row.id} className="group border-b border-rule last:border-0">
              {selection && (
                <td className="px-3 py-2.5" onClick={(e) => e.stopPropagation()}>
                  <SelectCheckbox
                    checked={selection.selectedIds.has(row.id)}
                    onChange={(next) => selection.toggleRow(row.id, next)}
                    label={`Select ${row.companyName ?? "this company"}`}
                  />
                </td>
              )}
              <td className="p-0">
                <Link
                  href={`/companies/${row.id}`}
                  className="block max-w-[260px] truncate px-3 py-2.5 font-medium text-ink group-hover:bg-rule/30"
                  title={row.companyName ?? undefined}
                >
                  {row.companyName ?? "—"}
                </Link>
              </td>
              <CompanyCell href={`/companies/${row.id}`}>{row.brandName ?? "—"}</CompanyCell>
              <td className="p-0">
                {row.domain ? (
                  <a
                    href={`https://${row.domain}`}
                    target="_blank"
                    rel="noreferrer"
                    className="block whitespace-nowrap px-3 py-2.5 text-ink underline-offset-2 hover:underline group-hover:bg-rule/30"
                  >
                    {row.domain}
                  </a>
                ) : (
                  <Link
                    href={`/companies/${row.id}`}
                    className="block whitespace-nowrap px-3 py-2.5 text-ink group-hover:bg-rule/30"
                  >
                    —
                  </Link>
                )}
              </td>
              <td className="p-0">
                {row.linkedinUrl ? (
                  <a
                    href={row.linkedinUrl}
                    target="_blank"
                    rel="noreferrer"
                    className="block whitespace-nowrap px-3 py-2.5 text-ink underline-offset-2 hover:underline group-hover:bg-rule/30"
                  >
                    LinkedIn ↗
                  </a>
                ) : (
                  <Link
                    href={`/companies/${row.id}`}
                    className="block whitespace-nowrap px-3 py-2.5 text-ink group-hover:bg-rule/30"
                  >
                    —
                  </Link>
                )}
              </td>
              <CompanyCell href={`/companies/${row.id}`}>
                <span className="inline-flex items-center gap-1.5">
                  {row.email ?? "—"}
                  <EmailStatusBadge
                    email={row.email}
                    status={row.emailStatus}
                    verifiedAt={row.emailVerifiedAt}
                  />
                </span>
              </CompanyCell>
              <CompanyCell href={`/companies/${row.id}`}>{row.mxProvider ? mxProviderLabel(row.mxProvider) : "—"}</CompanyCell>
              <CompanyCell href={`/companies/${row.id}`} mono>
                <span className="inline-flex items-center gap-1.5">
                  {row.phone ?? "—"}
                  <PhoneStatusBadge
                    phone={row.phone}
                    status={row.phoneStatus}
                    verifiedAt={row.phoneVerifiedAt}
                  />
                </span>
              </CompanyCell>
              <CompanyCell href={`/companies/${row.id}`}>{row.industry ?? "—"}</CompanyCell>
              <CompanyCell href={`/companies/${row.id}`} mono>
                {row.employeeCount?.toLocaleString("en-US") ?? "—"}
              </CompanyCell>
              <td className="p-0">
                <div className="flex items-center px-2 py-1.5">
                  <PeopleDrawerTrigger
                    companyId={row.id}
                    companyName={row.companyName}
                    count={row.peopleCount ?? 0}
                  />
                </div>
              </td>
              <CompanyCell href={`/companies/${row.id}`}>{locationOf(row)}</CompanyCell>
              <td className="p-0">
                <Link
                  href={`/companies/${row.id}`}
                  className="flex flex-wrap gap-1 px-3 py-2.5 group-hover:bg-rule/30"
                >
                  {row.sources.length > 0
                    ? row.sources.map((id) => <SourceChip key={id} id={id} />)
                    : "—"}
                </Link>
              </td>
              <CompanyCell href={`/companies/${row.id}`} mono>
                {formatLastUpdated(row.lastUpdated)}
              </CompanyCell>
              <CompanyCell href={`/companies/${row.id}`}>{row.enriched ? "Yes" : "No"}</CompanyCell>
              <CompanyCell href={`/companies/${row.id}`} mono>
                {formatLastUpdated(row.enrichedAt)}
              </CompanyCell>
              <CompanyCell href={`/companies/${row.id}`}>{row.pipelineVersion ?? "—"}</CompanyCell>
              {virtualColumns.map((col) => {
                const value = row.virtualColumnValues?.[virtualColumnIdentity(col.source, col.key, "company")];
                return (
                  <CompanyCell key={virtualColumnIdentity(col.source, col.key, "company")} href={`/companies/${row.id}`}>
                    {value == null ? "—" : formatValue(value)}
                  </CompanyCell>
                );
              })}
            </tr>
          ))}
        </tbody>
      </table>
      </Tooltip.Provider>
    </ScrollableTable>
  );
}

function SelectCheckbox({
  checked,
  indeterminate = false,
  onChange,
  label,
}: {
  checked: boolean;
  indeterminate?: boolean;
  onChange: (checked: boolean) => void;
  label: string;
}) {
  return (
    <input
      type="checkbox"
      checked={checked}
      ref={(el) => {
        if (el) el.indeterminate = indeterminate;
      }}
      onChange={(e) => onChange(e.target.checked)}
      onClick={(e) => e.stopPropagation()}
      aria-label={label}
      aria-checked={indeterminate ? "mixed" : checked}
      className="size-3.5 cursor-pointer accent-stamp align-middle"
    />
  );
}

function CompanyCell({
  href,
  mono,
  children,
}: {
  href: string;
  mono?: boolean;
  children: React.ReactNode;
}) {
  return (
    <td className="p-0">
      <Link
        href={href}
        className={cn(
          "block whitespace-nowrap px-3 py-2.5 text-ink group-hover:bg-rule/30",
          mono && "font-mono tabular-nums"
        )}
      >
        {children}
      </Link>
    </td>
  );
}
