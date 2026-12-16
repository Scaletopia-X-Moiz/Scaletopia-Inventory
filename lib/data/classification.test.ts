import { describe, expect, it } from "vitest";
import { classificationRpcPayload, parseClassificationParams } from "@/lib/data/classification-shared";
import { guessBlocklistColumn, parseCsv } from "@/lib/data/blocklist-csv";
import { normalizeState } from "@/lib/data/state";
import { buildCompanyFields } from "@/lib/clay/save";
import { secretMatches } from "@/lib/clay/auth";

describe("classification URL params", () => {
  it("parses include, exclude and min confidence", () => {
    const sp = new URLSearchParams(
      "cls.niche=pets_supplies&cls.niche=books_media&cls.buyer_model_exclude=b2b&clsconf=0.7&q=x"
    );
    const f = parseClassificationParams(sp)!;
    expect(f.fields.niche).toEqual({ include: ["pets_supplies", "books_media"], exclude: [] });
    expect(f.fields.buyer_model).toEqual({ include: [], exclude: ["b2b"] });
    expect(f.minConfidence).toBe(0.7);
    expect(classificationRpcPayload(f)).toHaveLength(2);
  });

  it("is undefined when nothing is selected", () => {
    expect(parseClassificationParams(new URLSearchParams("q=x&clsconf=0.5"))).toBeUndefined();
  });
});

describe("blocklist csv", () => {
  it("reads quoted cells and guesses the column", () => {
    const rows = parseCsv('name,Website\r\n"Acme, Inc",https://acme.com\r\nB,b.com\r\n');
    expect(rows).toEqual([["name", "Website"], ["Acme, Inc", "https://acme.com"], ["B", "b.com"]]);
    expect(guessBlocklistColumn(rows[0])).toEqual({ index: 1, kind: "website" });
  });
});

describe("normalizeState", () => {
  it("maps names and codes, and rejects unknowns", () => {
    expect(normalizeState("Texas")).toBe("TX");
    expect(normalizeState(" tx ")).toBe("TX");
    expect(normalizeState("new  york")).toBe("NY");
    expect(normalizeState("Narnia")).toBeNull();
  });
});

describe("clay save field mapping (ADR 0001)", () => {
  it("maps Himanshi names and computes the canonical columns", () => {
    const out = buildCompanyFields({
      website: "https://a.com",
      company_linkedin_url: "https://linkedin.com/company/a",
      company_country: "United States",
      industry: "E-Commerce",
      source: "Clay",
      industry_id: "forged",
    });
    expect(out.website_url).toBe("https://a.com");
    expect(out.linkedin_url).toBeDefined();
    expect(out.country_id).toBe("US");
    expect(out.industry_id).toBe("e-commerce");
    expect(out.source_tokens).toEqual(["clay"]);
  });
});

describe("secretMatches", () => {
  it("fails closed when the env var is unset", () => {
    delete process.env.ZZ_TEST_SECRET;
    expect(secretMatches("anything", "ZZ_TEST_SECRET")).toBe(false);
    process.env.ZZ_TEST_SECRET = "abc";
    expect(secretMatches("abc", "ZZ_TEST_SECRET")).toBe(true);
    expect(secretMatches("abd", "ZZ_TEST_SECRET")).toBe(false);
    expect(secretMatches(null, "ZZ_TEST_SECRET")).toBe(false);
  });
});
