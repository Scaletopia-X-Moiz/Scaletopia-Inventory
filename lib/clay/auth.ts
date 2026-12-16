import { timingSafeEqual } from "node:crypto";

/** Constant-time compare of a header value against an env secret. False when the secret is not
 * configured, so an unset env var can never open the endpoint. */
export function secretMatches(provided: string | null, envName: string): boolean {
  const secret = process.env[envName];
  if (!secret || !provided) return false;
  const a = Buffer.from(provided);
  const b = Buffer.from(secret);
  return a.length === b.length && timingSafeEqual(a, b);
}

export function requireClayKey(request: Request): Response | null {
  return secretMatches(request.headers.get("x-clay-key"), "CLAY_WRITE_SECRET")
    ? null
    : Response.json({ error: "Unauthorized" }, { status: 401 });
}
