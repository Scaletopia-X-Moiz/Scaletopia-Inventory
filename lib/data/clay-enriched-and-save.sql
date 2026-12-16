-- Clay classification pipeline: "enriched" marker + one safe save function.
-- Asked for by Himanshi (ClickUp z94amcxe54, Priority 1 of her data bank plan),
-- part of Saqlain's Phase 1 (ClickUp z94amcw9vf). Applied to production
-- (swfykpknnfunpapzoudn) 2026-12-16.
--
-- 1. companies.enriched / enriched_at / pipeline_version
--    The Clay pipeline checks `enriched` before spending credits on a domain.
--    Default false. Adding a column with a constant default does not rewrite
--    the table, so this is instant on ~400k rows.
--
-- 2. custom_data.about_us_url removed
--    The pipeline used to borrow this key as its "already done" check. All
--    39,519 rows that had it came from the August 2026 Store Leads import, not
--    from the pipeline, so they wrongly looked enriched. A copy of every
--    (id, about_us_url) pair is kept in backup_about_us_url_20261216; drop that
--    table once nobody needs it.
--
-- 3. clay_save_company(domain, fields, mark_enriched, pipeline_version, force)
--    The ONE write path for Clay. Rules live here and nowhere else:
--      - domain is cleaned (lowercase, no http(s)://, no www., no path) and is
--        the match key (idx_companies_domain_unique already exists).
--      - new domain        -> create the company with the given fields.
--      - existing, not enriched -> update ONLY the fields passed; every other
--        column is left alone. custom_data is merged, never replaced.
--      - existing, enriched     -> skipped (nothing written), unless force=true.
--      - mark_enriched=true sets enriched, enriched_at=now(), pipeline_version.
--        Only the LAST step of the pipeline should pass it, so the separate
--        classification workflows can each write their own field first.
--    `fields` keys must be real companies columns. Bookkeeping columns (id,
--    domain, created_at, enriched*, pipeline_version, pushed_*) cannot be set
--    through `fields`; unknown keys are an error, so a typo in Clay fails loudly.
--    Returns {"status": created|updated|skipped_enriched, "id": <uuid>, "domain": ...}.
--    service_role only (same as the other RPCs). Which key Clay holds is the
--    open RLS question (Priority 3).
--
-- Call from Clay (HTTP step):
--   POST https://swfykpknnfunpapzoudn.supabase.co/rest/v1/rpc/clay_save_company
--   body: {"p_domain":"acme.com","p_fields":{"industry":"e-commerce"},
--          "p_mark_enriched":false}
--
-- Rollback: see the bottom of this file.

ALTER TABLE public.companies ADD COLUMN IF NOT EXISTS enriched boolean NOT NULL DEFAULT false;
ALTER TABLE public.companies ADD COLUMN IF NOT EXISTS enriched_at timestamptz;
ALTER TABLE public.companies ADD COLUMN IF NOT EXISTS pipeline_version text;

-- ---------------------------------------------------------------------------
-- about_us_url: back up, then remove.
CREATE TABLE IF NOT EXISTS public.backup_about_us_url_20261216 AS
  SELECT id, custom_data->>'about_us_url' AS about_us_url
  FROM public.companies
  WHERE custom_data ? 'about_us_url';
-- RLS on with no policies: only service_role can read the backup.
ALTER TABLE public.backup_about_us_url_20261216 ENABLE ROW LEVEL SECURITY;

UPDATE public.companies
SET custom_data = custom_data - 'about_us_url'
WHERE custom_data ? 'about_us_url';

-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.clay_save_company(
  p_domain text,
  p_fields jsonb DEFAULT '{}'::jsonb,
  p_mark_enriched boolean DEFAULT false,
  p_pipeline_version text DEFAULT NULL,
  p_force boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_domain   text;
  v_fields   jsonb := coalesce(p_fields, '{}'::jsonb);
  v_existing record;
  v_cols     text[];
  v_bad      text[];
  v_set      text;
  v_id       uuid;
  v_blocked  constant text[] := ARRAY['id','domain','created_at','enriched',
    'enriched_at','pipeline_version','pushed_to_clay','pushed_to_clay_at',
    'pushed_to_emailbison','pushed_to_emailbison_at','last_updated'];
BEGIN
  v_domain := regexp_replace(lower(btrim(coalesce(p_domain, ''))), '^(https?://)?(www\.)?', '');
  v_domain := split_part(split_part(v_domain, '/', 1), '?', 1);
  IF v_domain = '' OR position('.' IN v_domain) = 0 THEN
    RAISE EXCEPTION 'clay_save_company: invalid domain "%"', p_domain;
  END IF;
  IF jsonb_typeof(v_fields) <> 'object' THEN
    RAISE EXCEPTION 'clay_save_company: p_fields must be a JSON object';
  END IF;

  SELECT array_agg(k) INTO v_cols FROM jsonb_object_keys(v_fields) k;
  v_cols := coalesce(v_cols, ARRAY[]::text[]);

  SELECT array_agg(k) INTO v_bad FROM unnest(v_cols) k
  WHERE k = ANY (v_blocked)
     OR NOT EXISTS (SELECT 1 FROM information_schema.columns c
                    WHERE c.table_schema = 'public' AND c.table_name = 'companies'
                      AND c.column_name = k);
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'clay_save_company: fields not allowed or unknown: %', array_to_string(v_bad, ', ');
  END IF;

  SELECT id, enriched INTO v_existing FROM companies WHERE domain = v_domain FOR UPDATE;

  IF NOT FOUND THEN
    -- Create: every passed field, typed via the companies row type.
    -- company_name is NOT NULL; fall back to the domain when Clay has none.
    IF coalesce(v_fields->>'company_name', '') = '' THEN
      v_fields := v_fields || jsonb_build_object('company_name', v_domain);
      IF NOT 'company_name' = ANY (v_cols) THEN v_cols := array_append(v_cols, 'company_name'); END IF;
    END IF;
    EXECUTE format(
      'INSERT INTO companies (domain%s) SELECT $1%s FROM jsonb_populate_record(NULL::companies, $2) r RETURNING id',
      (SELECT coalesce(string_agg(', ' || quote_ident(k), ''), '') FROM unnest(v_cols) k),
      (SELECT coalesce(string_agg(', r.' || quote_ident(k), ''), '') FROM unnest(v_cols) k))
    INTO v_id USING v_domain, v_fields;
    IF p_mark_enriched THEN
      UPDATE companies SET enriched = true, enriched_at = now(), pipeline_version = p_pipeline_version
      WHERE id = v_id;
    END IF;
    RETURN jsonb_build_object('status', 'created', 'id', v_id, 'domain', v_domain);
  END IF;

  v_id := v_existing.id;
  IF v_existing.enriched AND NOT p_force THEN
    RETURN jsonb_build_object('status', 'skipped_enriched', 'id', v_id, 'domain', v_domain);
  END IF;

  -- Update only the passed columns; custom_data is merged into what is there.
  SELECT string_agg(
           CASE WHEN k = 'custom_data'
                THEN 'custom_data = coalesce(c.custom_data, ''{}''::jsonb) || coalesce(r.custom_data, ''{}''::jsonb)'
                ELSE format('%1$I = r.%1$I', k) END, ', ')
    INTO v_set FROM unnest(v_cols) k;

  IF v_set IS NOT NULL THEN
    EXECUTE format(
      'UPDATE companies c SET %s, last_updated = now() FROM jsonb_populate_record(NULL::companies, $2) r WHERE c.id = $1',
      v_set)
    USING v_id, v_fields;
  END IF;

  IF p_mark_enriched THEN
    UPDATE companies SET enriched = true, enriched_at = now(),
      pipeline_version = p_pipeline_version, last_updated = now()
    WHERE id = v_id;
  END IF;

  RETURN jsonb_build_object('status', 'updated', 'id', v_id, 'domain', v_domain);
END;
$$;

REVOKE ALL ON FUNCTION public.clay_save_company(text, jsonb, boolean, text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.clay_save_company(text, jsonb, boolean, text, boolean) TO service_role;

-- ---------------------------------------------------------------------------
-- Rollback (run by hand if needed):
--   DROP FUNCTION IF EXISTS public.clay_save_company(text, jsonb, boolean, text, boolean);
--   UPDATE public.companies c SET custom_data = c.custom_data || jsonb_build_object('about_us_url', b.about_us_url)
--     FROM public.backup_about_us_url_20261216 b WHERE b.id = c.id;
--   ALTER TABLE public.companies DROP COLUMN IF EXISTS enriched,
--     DROP COLUMN IF EXISTS enriched_at, DROP COLUMN IF EXISTS pipeline_version;
