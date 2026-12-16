/** Rules for the Clay write path that depend on questions still open with Saqlain
 * (docs/plans/2026-12-16-saqlain-phase1-plan.md, section 5). Each rule is a single constant
 * here, so changing an answer is a one-line edit. */

/** Q2: when a workflow runs again on a company that already has that classification field,
 * true = the new answer replaces the old one (latest run wins), false = keep the old one. */
export const REPLACE_ON_RERUN = true;

/** Q3: what a general qualification verdict writes for Industry. Keys are qualification values.
 * A string sets Industry to that value; null leaves Industry untouched (the company stays
 * "not qualified" so it is not re-run). Applies to workflows whose industry is the key of the
 * request's `industry` (default DEFAULT_WORKFLOW_INDUSTRY). */
export const QUALIFICATION_INDUSTRY_RULE: Record<string, string | null> = {
  qualified: "ecommerce",
  needs_review: "ecommerce",
  not_qualified: null,
};
export const DEFAULT_WORKFLOW_INDUSTRY = "ecommerce";

/** Q9: page text shape. true = one combined text per company with the scraped URLs listed next
 * to it (one row in company_page_text). */
export const PAGE_TEXT_ONE_PER_COMPANY = true;

/** Max items in one batch call from Clay. */
export const MAX_BATCH = 100;
