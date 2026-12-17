import { describe, expect, it } from "vitest";
import { MAX_DELETE_IDS, parseDeleteBody } from "@/lib/data/delete-body";

const id = "9afbe124-01c8-4a7a-b176-6c43764d5057";

describe("parseDeleteBody", () => {
  it("accepts ids and dedupes them", () => {
    expect(parseDeleteBody({ ids: [id, id] })).toEqual({ ids: [id], dryRun: false });
  });
  it("reads dryRun", () => {
    expect(parseDeleteBody({ ids: [id], dryRun: true })).toEqual({ ids: [id], dryRun: true });
  });
  it("rejects empty, non-array, non-uuid and oversized input", () => {
    expect(parseDeleteBody({ ids: [] })).toHaveProperty("error");
    expect(parseDeleteBody({ ids: "x" })).toHaveProperty("error");
    expect(parseDeleteBody({ ids: ["not-a-uuid"] })).toHaveProperty("error");
    expect(parseDeleteBody(null)).toHaveProperty("error");
    const many = Array.from({ length: MAX_DELETE_IDS + 1 }, () => id);
    expect(parseDeleteBody({ ids: many })).toHaveProperty("error");
  });
});
