-- Client blocklist (Saqlain Phase 1, plan step 1.6). ADDITIVE ONLY: one table, two functions.
-- A blocklist row means "never prospect this domain for this client" (an existing customer, a booked
-- meeting, an imported do-not-contact list). Keyed by client + domain.
--
-- blocklist_upsert is the ONE write path: the Clients page CSV import, the manual add, and the
-- booked-meeting webhook (app/api/internal/blocklist) all call it. It cleans the domain with
-- normalize_domain (lib/data/clay-classifications.sql, apply that file first), derives the domain
-- from an email when only an email is given, refuses free-mail domains (gmail.com etc.) so we never
-- block "gmail.com" for a client, links company_id when the domain is already in the data bank, and
-- is idempotent (same client + domain twice = one row).
--
-- RLS ON, no policies: service role only.
-- Rollback: see the bottom of this file.

CREATE OR REPLACE FUNCTION public.is_free_mail_domain(p_domain text) RETURNS boolean
LANGUAGE sql IMMUTABLE
AS $$
  SELECT lower(coalesce(p_domain, '')) = ANY (ARRAY[
    'gmail.com','googlemail.com','yahoo.com','yahoo.co.uk','ymail.com','outlook.com','hotmail.com',
    'hotmail.co.uk','live.com','msn.com','icloud.com','me.com','mac.com','aol.com','proton.me',
    'protonmail.com','gmx.com','gmx.net','mail.com','zoho.com','yandex.com','qq.com','163.com',
    'comcast.net','verizon.net','att.net','sbcglobal.net','bellsouth.net','cox.net','rocketmail.com'])
$$;

CREATE TABLE IF NOT EXISTS public.client_blocklist (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id    uuid NOT NULL REFERENCES public.clients(id) ON DELETE CASCADE,
  domain       text NOT NULL,
  company_id   uuid REFERENCES public.companies(id) ON DELETE SET NULL,
  email        text,
  reason       text NOT NULL DEFAULT 'manual',   -- meeting_booked, imported, manual, contacted
  source       text,                              -- csv, manual, webhook:<caller>, clay
  external_ref text,
  added_at     timestamptz NOT NULL DEFAULT now(),
  added_by     text,
  UNIQUE (client_id, domain)
);
CREATE INDEX IF NOT EXISTS idx_client_blocklist_domain ON public.client_blocklist (domain);
ALTER TABLE public.client_blocklist ENABLE ROW LEVEL SECURITY;

-- p_rows: [{domain?, website?, email?, reason?, source?, external_ref?}]
-- Returns {added, existing, skipped_freemail, invalid}.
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
  v_new int;
BEGIN
  IF jsonb_typeof(p_rows) <> 'array' THEN
    RAISE EXCEPTION 'blocklist_upsert: p_rows must be an array';
  END IF;
  v_total := jsonb_array_length(p_rows);

  CREATE TEMP TABLE _bl_in ON COMMIT DROP AS
  SELECT
    coalesce(
      normalize_domain(r.domain),
      normalize_domain(r.website),
      CASE WHEN position('@' IN coalesce(r.email, '')) > 0
           THEN normalize_domain(split_part(btrim(r.email), '@', 2)) END) AS domain,
    NULLIF(btrim(r.email), '') AS email,
    coalesce(NULLIF(btrim(r.reason), ''), p_default_reason) AS reason,
    coalesce(NULLIF(btrim(r.source), ''), p_default_source) AS source,
    NULLIF(btrim(r.external_ref), '') AS external_ref
  FROM jsonb_to_recordset(p_rows) AS r(domain text, website text, email text, reason text, source text, external_ref text);

  SELECT count(*) INTO v_invalid FROM _bl_in WHERE domain IS NULL OR position('.' IN domain) = 0;
  SELECT count(*) INTO v_free FROM _bl_in WHERE domain IS NOT NULL AND is_free_mail_domain(domain);

  WITH ins AS (
    INSERT INTO client_blocklist (client_id, domain, company_id, email, reason, source, external_ref, added_by)
    SELECT DISTINCT ON (i.domain) p_client_id, i.domain, c.id, i.email, i.reason, i.source, i.external_ref, p_added_by
    FROM _bl_in i LEFT JOIN companies c ON c.domain = i.domain
    WHERE i.domain IS NOT NULL AND position('.' IN i.domain) > 0 AND NOT is_free_mail_domain(i.domain)
    ORDER BY i.domain
    ON CONFLICT (client_id, domain) DO NOTHING
    RETURNING 1)
  SELECT count(*) INTO v_new FROM ins;

  RETURN jsonb_build_object('added', v_new,
    'existing', v_total - v_new - v_free - v_invalid,
    'skipped_freemail', v_free, 'invalid', v_invalid);
END;
$$;

REVOKE ALL ON FUNCTION public.blocklist_upsert(uuid, jsonb, text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.blocklist_upsert(uuid, jsonb, text, text, text) TO service_role;

-- ---------------------------------------------------------------------------
-- Rollback:
--   DROP FUNCTION IF EXISTS public.blocklist_upsert(uuid, jsonb, text, text, text);
--   DROP TABLE IF EXISTS public.client_blocklist;
--   DROP FUNCTION IF EXISTS public.is_free_mail_domain(text);
