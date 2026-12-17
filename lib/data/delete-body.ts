/** Pure parts of the delete feature (no server imports, so they can be unit tested). */

/** One request deletes at most this many records (also enforced in the SQL functions). */
export const MAX_DELETE_IDS = 1000;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Pure body validation, kept apart from the route so it can be unit tested. */
export function parseDeleteBody(
  body: unknown
): { ids: string[]; dryRun: boolean } | { error: string } {
  if (typeof body !== "object" || body === null) return { error: "Invalid JSON body" };
  const { ids, dryRun } = body as { ids?: unknown; dryRun?: unknown };
  if (!Array.isArray(ids) || ids.length === 0) return { error: "ids must be a non-empty array" };
  if (ids.length > MAX_DELETE_IDS) {
    return { error: `At most ${MAX_DELETE_IDS} records per delete; select fewer and repeat.` };
  }
  if (!ids.every((i) => typeof i === "string" && UUID.test(i))) return { error: "ids must be UUIDs" };
  return { ids: [...new Set(ids as string[])], dryRun: dryRun === true };
}
