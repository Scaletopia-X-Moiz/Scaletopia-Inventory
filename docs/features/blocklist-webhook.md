# Blocklist webhook

`POST /api/internal/blocklist` blocks a lead for one client. The Airtable automations call it when a meeting is
booked, when a lead's categorization is set to threat, and when a number is a wrong number (Saqlain, 17 Dec 2026,
question 3). It is reachable without a session (`/api/internal` rule in `proxy.ts`) and guarded by a secret.

## Request

Header `x-blocklist-key: <BLOCKLIST_WEBHOOK_SECRET>` (a missing or wrong key is a 401). Body is one item or an
array of 1 to 1000 items:

```json
{
  "client": "growth-lab",
  "reason": "wrong_number",
  "domain": "acme.com",
  "email": "jane@acme.com",
  "phone": "+1 555 123 4567",
  "external_ref": "recABC123"
}
```

| Field | Required | Meaning |
|-------|----------|---------|
| `client` | yes | Client slug, id or name (a bad value is a 400 that lists the valid slugs). |
| `reason` | no | `meeting_booked` (default), `threat` or `wrong_number`. Anything else is a 400. Shown in the Blocklist drawer on the Clients page. |
| `domain`, `website` | one of these four | The lead's company domain or site. Blocks every company with that domain and all their people. |
| `email` | | If there is no domain, the email's domain is used. A free-mail address (gmail.com and similar) cannot block its domain, so the address itself is blocked. |
| `phone` | | Any format; stored as digits (a leading US 1 is dropped). Used when it is the only key, and kept on the row otherwise. |
| `external_ref` | no | Your record id, stored for reference. |

Which key is used, in order: company domain (`domain` or `website`), then the domain of a business email, then a
free-mail email address, then the phone. A row with none of these counts as `invalid`.

## Response

```json
{ "added": 3, "existing": 1, "skipped_freemail": 0, "invalid": 0, "added_email": 1, "added_phone": 1 }
```

`added` is new rows (it includes `added_email` and `added_phone`). `skipped_freemail` is an explicit `domain` or
`website` that is a free-mail domain (never blocked). The call is idempotent: sending the same lead again adds
nothing, and the first row for a key wins, so a later call with another reason does not change the stored reason.

## What a block does

- Companies and People lists: the Blocklist filter ("hide blocklisted for client") hides the blocked company, its
  people, a person blocked by email address and a person blocked by phone.
- Pushes (GHL and EmailBison, people and companies): the push worker drops blocked records for that client before
  sending. Skips are written to the server log, not shown on the job.

This app only stores and applies blocks. Adding the lead to the client's Clay blocklist and blocking it in
EmailBison and GHL stay in the Airtable automations.
