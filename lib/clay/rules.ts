/** Clay write path constants. The rules that depend on questions still open with Saqlain (replace
 * vs keep on re-run, which qualification verdicts set Industry to the workflow industry (qualification_sets_industry), whether Not a Fit counts as
 * done, the default industry) live in ONE place: the clay_rules table (lib/data/clay-pipeline-v2.sql),
 * read by every write path. "Done" itself is classification_fields.required_for_done. Change a
 * rule with one UPDATE, for example:
 *   update clay_rules set value = 'false' where key = 'replace_on_rerun';
 */

/** Max items in one batch call from Clay. */
export const MAX_BATCH = 100;
