-- Blocklist reasons and non-domain keys (17 Dec 2026, Saqlain Q3: the blocklist webhook has three block
-- reasons: meeting booked, threat, wrong number). Apply AFTER client-blocklist.sql.
--
-- * Reason: client_blocklist.reason already exists (text). The webhook now accepts and stores
--   meeting_booked (default), threat or wrong_number; the CSV import and the manual add keep
--   imported / manual. The webhook validates the value; the column stays free text.
-- * Keys: a row used to be keyed by (client, domain) only. A wrong number can arrive with only a phone,
--   and a free-mail lead (gmail.com) has no domain we may block, so a row can now also be keyed by
--   an email address or a phone number:
--     domain row  : domain set (company domain, or the domain of a business email). Blocks every
--                   company with that domain and their people. email / phone are kept for reference.
--                   Unique per (client, domain), as before.
--     email row   : domain NULL, email set (free-mail address). Blocks people with that exact email.
--                   Unique per (client, lower(email)).
--     phone row   : domain and email NULL, phone set. Blocks people with that phone. Unique per
--                   (client, phone).
--   The phone is stored normalized (digits only, a leading US 1 dropped) by normalize_phone().
-- * The first row for a key wins: re-sending the same lead with another reason does not change it.
-- * blocklist_upsert keeps its signature and its old result keys; it adds added_email and added_phone
--   (both already counted inside added).
--
-- Rollback: see the bottom of this file.

CREATE OR REPLACE FUNCTION public.normalize_phone(p_phone text) RETURNS text
LANGUAGE sql IMMUTABLE
AS $$
  SELECT CASE WHEN length(d) = 11 AND left(d, 1) = '1' THEN substr(d, 2)
              WHEN length(d) >= 7 THEN d
              ELSE NULL END
  FROM (SELECT regexp_replace(coalesce(p_phone, ''), '\D', '', 'g') AS d) s
$$;

ALTER TABLE public.client_blocklist ADD COLUMN IF NOT EXISTS phone text;
ALTER TABLE public.client_blocklist ALTER COLUMN domain DROP NOT NULL;
DO $c$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'client_blocklist_has_key') THEN
    ALTER TABLE public.client_blocklist
      ADD CONSTRAINT client_blocklist_has_key CHECK (domain IS NOT NULL OR email IS NOT NULL OR phone IS NOT NULL);
  END IF;
END
$c$;
CREATE UNIQUE INDEX IF NOT EXISTS uq_client_blocklist_email
  ON public.client_blocklist (client_id, lower(email)) WHERE domain IS NULL AND email IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_client_blocklist_phone
  ON public.client_blocklist (client_id, phone) WHERE domain IS NULL AND email IS NULL AND phone IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_client_blocklist_email ON public.client_blocklist (client_id, lower(email)) WHERE email IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_client_blocklist_phone ON public.client_blocklist (client_id, phone) WHERE phone IS NOT NULL;

-- p_rows: [{domain?, website?, email?, phone?, reason?, source?, external_ref?}]
-- Returns {added, existing, skipped_freemail, invalid, added_email, added_phone}.
CREATE OR REPLACE FUNCTION public.blocklist_upsert(
  p_client_id uuid,
  p_rows jsonb,
  p_default_reason text DEFAULT 'manual',
  p_default_source text DEFAULT NULL,
  p_added_by text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_total int;
  v_free int;
  v_invalid int;
  v_new_domain int;
  v_new_email int;
  v_new_phone int;
BEGIN
  IF jsonb_typeof(p_rows) <> 'array' THEN
    RAISE EXCEPTION 'blocklist_upsert: p_rows must be an array';
  END IF;
  v_total := jsonb_array_length(p_rows);

  DROP TABLE IF EXISTS _bl_in;
  CREATE TEMP TABLE _bl_in ON COMMIT DROP AS
  SELECT s.*,
    CASE
      WHEN s.explicit_domain IS NOT NULL AND position('.' IN s.explicit_domain) > 0 THEN
        CASE WHEN is_free_mail_domain(s.explicit_domain) THEN 'freemail' ELSE 'domain' END
      WHEN s.email_domain IS NOT NULL AND position('.' IN s.email_domain) > 0 THEN
        CASE WHEN is_free_mail_domain(s.email_domain) THEN 'email' ELSE 'domain' END
      WHEN s.phone IS NOT NULL THEN 'phone'
      ELSE 'invalid'
    END AS kind,
    CASE WHEN s.explicit_domain IS NOT NULL AND position('.' IN s.explicit_domain) > 0 THEN s.explicit_domain
         ELSE s.email_domain END AS domain
  FROM (
    SELECT
      coalesce(normalize_domain(r.domain), normalize_domain(r.website)) AS explicit_domain,
      CASE WHEN position('@' IN coalesce(r.email, '')) > 0
           THEN normalize_domain(split_part(btrim(r.email), '@', 2)) END AS email_domain,
      NULLIF(lower(btrim(r.email)), '') AS email,
      normalize_phone(r.phone) AS phone,
      coalesce(NULLIF(btrim(r.reason), ''), p_default_reason) AS reason,
      coalesce(NULLIF(btrim(r.source), ''), p_default_source) AS source,
      NULLIF(btrim(r.external_ref), '') AS external_ref
    FROM jsonb_to_recordset(p_rows) AS r(domain text, website text, email text, phone text, reason text, source text, external_ref text)
  ) s;

  SELECT count(*) INTO v_invalid FROM _bl_in WHERE kind = 'invalid';
  SELECT count(*) INTO v_free FROM _bl_in WHERE kind = 'freemail';

  WITH ins AS (
    INSERT INTO client_blocklist (client_id, domain, company_id, email, phone, reason, source, external_ref, added_by)
    SELECT DISTINCT ON (i.domain) p_client_id, i.domain, c.id, i.email, i.phone, i.reason, i.source, i.external_ref, p_added_by
    FROM _bl_in i LEFT JOIN companies c ON c.domain = i.domain
    WHERE i.kind = 'domain'
    ORDER BY i.domain
    ON CONFLICT DO NOTHING
    RETURNING 1)
  SELECT count(*) INTO v_new_domain FROM ins;

  WITH ins AS (
    INSERT INTO client_blocklist (client_id, domain, email, phone, reason, source, external_ref, added_by)
    SELECT DISTINCT ON (i.email) p_client_id, NULL, i.email, i.phone, i.reason, i.source, i.external_ref, p_added_by
    FROM _bl_in i
    WHERE i.kind = 'email'
    ORDER BY i.email
    ON CONFLICT DO NOTHING
    RETURNING 1)
  SELECT count(*) INTO v_new_email FROM ins;

  WITH ins AS (
    INSERT INTO client_blocklist (client_id, domain, email, phone, reason, source, external_ref, added_by)
    SELECT DISTINCT ON (i.phone) p_client_id, NULL, NULL, i.phone, i.reason, i.source, i.external_ref, p_added_by
    FROM _bl_in i
    WHERE i.kind = 'phone'
    ORDER BY i.phone
    ON CONFLICT DO NOTHING
    RETURNING 1)
  SELECT count(*) INTO v_new_phone FROM ins;

  RETURN jsonb_build_object(
    'added', v_new_domain + v_new_email + v_new_phone,
    'existing', v_total - v_new_domain - v_new_email - v_new_phone - v_free - v_invalid,
    'skipped_freemail', v_free, 'invalid', v_invalid,
    'added_email', v_new_email, 'added_phone', v_new_phone);
END;
$$;

REVOKE ALL ON FUNCTION public.normalize_phone(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.normalize_phone(text) TO service_role;
REVOKE ALL ON FUNCTION public.blocklist_upsert(uuid, jsonb, text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.blocklist_upsert(uuid, jsonb, text, text, text) TO service_role;

-- ---------------------------------------------------------------------------
-- Rollback (only valid while no email-only / phone-only rows exist; delete them first):
--   DELETE FROM public.client_blocklist WHERE domain IS NULL;
--   -- put blocklist_upsert back: re-run its CREATE OR REPLACE from lib/data/client-blocklist.sql
--   ALTER TABLE public.client_blocklist DROP CONSTRAINT IF EXISTS client_blocklist_has_key;
--   DROP INDEX IF EXISTS public.uq_client_blocklist_email, public.uq_client_blocklist_phone,
--     public.idx_client_blocklist_email, public.idx_client_blocklist_phone;
--   ALTER TABLE public.client_blocklist ALTER COLUMN domain SET NOT NULL;
--   ALTER TABLE public.client_blocklist DROP COLUMN IF EXISTS phone;
--   DROP FUNCTION IF EXISTS public.normalize_phone(text);
