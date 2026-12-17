"use client";

import { useRouter } from "next/navigation";
import { DeleteRecordsButton } from "@/components/shared/delete-records-button";

/** Single delete on a company / person record page. Back to the list afterwards. */
export function DeleteRecordPageButton({
  kind,
  id,
  label,
}: {
  kind: "companies" | "people";
  id: string;
  label: string;
}) {
  const router = useRouter();
  return (
    <DeleteRecordsButton
      kind={kind}
      ids={[id]}
      label={label}
      onDeleted={() => {
        router.push(`/${kind}`);
        router.refresh();
      }}
    />
  );
}
