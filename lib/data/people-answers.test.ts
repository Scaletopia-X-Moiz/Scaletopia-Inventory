import { describe, expect, it } from "vitest";
import { parsePersonFilters } from "@/lib/data/people-search-params";
import { needsMatchingRpc, toFilterOptionsRpcPayload } from "@/lib/data/people";
import { normalizePhone } from "@/lib/data/blocklist";

describe("people filters share the Companies URL params (Q9)", () => {
  const sp = new URLSearchParams(
    "cls.niche=roofing&cls.qualification_exclude=not_qualified&clsconf=0.6&state=TX&state_exclude=CA" +
      "&blockClient=c1&enriched=yes&enrichedFrom=2026-12-16&enrichedTo=2026-12-17&pipelineVersion=ecom-v1.2"
  );
  const f = parsePersonFilters(sp);

  it("parses every new param", () => {
    expect(f.classification?.fields.niche).toEqual({ include: ["roofing"], exclude: [] });
    expect(f.classification?.fields.qualification).toEqual({ include: [], exclude: ["not_qualified"] });
    expect(f.classification?.minConfidence).toBe(0.6);
    expect(f.state).toEqual({ include: ["TX"], exclude: ["CA"] });
    expect(f.blockClient).toBe("c1");
    expect(f.enriched).toBe("yes");
    expect(f.enrichedFrom).toBe("2026-12-16");
    expect(f.enrichedTo).toBe("2026-12-17");
    expect(f.pipelineVersion).toEqual(["ecom-v1.2"]);
  });

  it("sends them to the RPC payload under the Companies key names", () => {
    const p = toFilterOptionsRpcPayload(f);
    expect(p.classification).toHaveLength(2);
    expect(p).toMatchObject({
      blockClient: "c1",
      enriched: "yes",
      enrichedFrom: "2026-12-16",
      enrichedTo: "2026-12-17",
      pipelineVersion: ["ecom-v1.2"],
      state: { include: ["TX"], exclude: ["CA"] },
    });
  });

  it("each one forces the SQL path, an empty filter does not, the push guard does not", () => {
    expect(needsMatchingRpc(parsePersonFilters(new URLSearchParams()))).toBe(false);
    for (const q of ["cls.niche=roofing", "state=TX", "blockClient=c1", "enriched=no", "enrichedFrom=2026-12-16", "pipelineVersion=v1"]) {
      expect(needsMatchingRpc(parsePersonFilters(new URLSearchParams(q)))).toBe(true);
    }
    expect(needsMatchingRpc({ pushGuardClient: "c1" })).toBe(false);
  });

  it("leaves the payload unchanged when none are set", () => {
    const p = toFilterOptionsRpcPayload({});
    for (const k of ["classification", "blockClient", "enriched", "enrichedFrom", "enrichedTo", "pipelineVersion", "state"]) {
      expect(p).not.toHaveProperty(k);
    }
  });
});

describe("normalizePhone mirrors the SQL function", () => {
  it("keeps digits, drops a leading US 1, rejects short numbers", () => {
    expect(normalizePhone("(555) 123-4567")).toBe("5551234567");
    expect(normalizePhone("+1 555 123 4567")).toBe("5551234567");
    expect(normalizePhone("+44 20 7946 0958")).toBe("442079460958");
    expect(normalizePhone("12")).toBeNull();
    expect(normalizePhone(null)).toBeNull();
  });
});
