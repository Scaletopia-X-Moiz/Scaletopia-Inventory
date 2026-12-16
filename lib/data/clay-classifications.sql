-- Clay write and lookup functions (Saqlain Phase 1, plan step 1.3). ADDITIVE ONLY: new functions.
-- clay_save_company (lib/data/clay-enriched-and-save.sql) is NOT changed; the app endpoint
-- (app/api/internal/clay/save) computes industry_id / country_id / source_tokens in TypeScript and
-- passes them in p_fields, so ADR 0001 stays true.
--
-- All functions are service_role only. Clay never calls them directly: it calls the app endpoints
-- under /api/internal/clay/ with its own secret.
--
-- Rules and where they live:
--   Q1 "done": after a classification write, the company is marked enriched when every field with
--      classification_fields.required_for_done = true (for its industry) is present. Change the
--      flag in the registry, not this function.
--   Q2 replace vs keep: p_mode = 'replace' (default; latest run wins) or 'keep' (skip a field that
--      already has a value). The app passes the choice from lib/clay/rules.ts.
--
-- Rollback: see the bottom of this file.

CREATE OR REPLACE FUNCTION public.normalize_domain(p_domain text) RETURNS text
LANGUAGE sql IMMUTABLE
AS $$
  SELECT NULLIF(
    split_part(split_part(regexp_replace(lower(btrim(coalesce(p_domain, ''))), '^(https?://)?(www\.)?', ''), '/', 1), '?', 1),
    '')
$$;

CREATE OR REPLACE FUNCTION public.clay_save_classification(
  p_domain text,
  p_field text,
  p_values jsonb,
  p_source text DEFAULT NULL,
  p_pipeline_version text DEFAULT NULL,
  p_mode text DEFAULT 'replace'
) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_domain  text := normalize_domain(p_domain);
  v_field   record;
  v_id      uuid;
  v_item    jsonb;
  v_raw     text;
  v_conf    numeric;
  v_slug    text;
  v_rows    jsonb := '[]'::jsonb;
  v_industry text;
  v_missing text[];
  v_done    boolean := false;
BEGIN
  IF v_domain IS NULL OR position('.' IN v_domain) = 0 THEN
    RAISE EXCEPTION 'clay_save_classification: invalid domain "%"', p_domain;
  END IF;
  IF p_mode NOT IN ('replace', 'keep') THEN
    RAISE EXCEPTION 'clay_save_classification: p_mode must be replace or keep';
  END IF;
  SELECT * INTO v_field FROM classification_fields WHERE key = p_field AND active;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'clay_save_classification: unknown field "%"', p_field;
  END IF;
  IF p_values IS NULL OR jsonb_typeof(p_values) <> 'array' OR jsonb_array_length(p_values) = 0 THEN
    RAISE EXCEPTION 'clay_save_classification: p_values must be a non-empty array';
  END IF;
  IF NOT v_field.multi AND jsonb_array_length(p_values) > 1 THEN
    RAISE EXCEPTION 'clay_save_classification: field "%" takes one value', p_field;
  END IF;

  -- Resolve every item (string or {value, confidence}) to a registry slug, by slug or label.
  FOR v_item IN SELECT * FROM jsonb_array_elements(p_values) LOOP
    IF jsonb_typeof(v_item) = 'object' THEN
      v_raw := v_item->>'value';
      v_conf := NULLIF(v_item->>'confidence', '')::numeric;
    ELSE
      v_raw := v_item #>> '{}';
      v_conf := NULL;
    END IF;
    SELECT value INTO v_slug FROM classification_values
      WHERE field_key = p_field AND (lower(value) = lower(btrim(v_raw)) OR lower(label) = lower(btrim(v_raw)) OR lower(btrim(v_raw)) = ANY (aliases));
    IF v_slug IS NULL THEN
      RAISE EXCEPTION 'clay_save_classification: value "%" is not allowed for field "%"', v_raw, p_field;
    END IF;
    IF v_conf IS NOT NULL AND (v_conf < 0 OR v_conf > 1) THEN
      RAISE EXCEPTION 'clay_save_classification: confidence must be between 0 and 1';
    END IF;
    v_rows := v_rows || jsonb_build_object('value', v_slug, 'confidence', v_conf);
  END LOOP;

  -- Company: find, or create a minimal one (same as clay_save_company).
  SELECT id INTO v_id FROM companies WHERE domain = v_domain;
  IF NOT FOUND THEN
    v_id := (clay_save_company(v_domain, '{}'::jsonb) ->> 'id')::uuid;
  END IF;

  IF p_mode = 'keep' AND EXISTS (SELECT 1 FROM company_classifications WHERE company_id = v_id AND field_key = p_field) THEN
    RETURN jsonb_build_object('status', 'skipped_existing', 'id', v_id, 'domain', v_domain, 'field', p_field);
  END IF;

  DELETE FROM company_classifications WHERE company_id = v_id AND field_key = p_field;
  INSERT INTO company_classifications (company_id, field_key, value, confidence, source, pipeline_version)
  SELECT v_id, p_field, r.value, r.confidence, p_source, p_pipeline_version
  FROM jsonb_to_recordset(v_rows) AS r(value text, confidence numeric)
  ON CONFLICT (company_id, field_key, value) DO UPDATE
    SET confidence = EXCLUDED.confidence, classified_at = now(),
        source = EXCLUDED.source, pipeline_version = EXCLUDED.pipeline_version;

  -- Q1: mark done when every required field (for this company's industry) is present.
  SELECT value INTO v_industry FROM company_classifications WHERE company_id = v_id AND field_key = 'industry' LIMIT 1;
  SELECT array_agg(f.key) INTO v_missing FROM classification_fields f
    WHERE f.required_for_done AND f.active AND (f.industry IS NULL OR f.industry = v_industry)
      AND NOT EXISTS (SELECT 1 FROM company_classifications cc WHERE cc.company_id = v_id AND cc.field_key = f.key);
  IF v_missing IS NULL AND EXISTS (SELECT 1 FROM classification_fields WHERE required_for_done AND active) THEN
    UPDATE companies SET enriched = true, enriched_at = now(),
      pipeline_version = coalesce(p_pipeline_version, pipeline_version), last_updated = now()
    WHERE id = v_id AND NOT enriched;
    v_done := true;
  END IF;

  RETURN jsonb_build_object('status', 'saved', 'id', v_id, 'domain', v_domain, 'field', p_field,
    'values', v_rows, 'enriched', v_done);
END;
$$;

CREATE OR REPLACE FUNCTION public.clay_save_page_text(
  p_domain text,
  p_text text,
  p_urls text[] DEFAULT NULL,
  p_scraper text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_domain text := normalize_domain(p_domain);
  v_id uuid;
BEGIN
  IF v_domain IS NULL OR position('.' IN v_domain) = 0 THEN
    RAISE EXCEPTION 'clay_save_page_text: invalid domain "%"', p_domain;
  END IF;
  SELECT id INTO v_id FROM companies WHERE domain = v_domain;
  IF NOT FOUND THEN
    v_id := (clay_save_company(v_domain, '{}'::jsonb) ->> 'id')::uuid;
  END IF;
  INSERT INTO company_page_text (company_id, page_text, scraped_at, scraped_urls, scraper, chars)
  VALUES (v_id, p_text, now(), p_urls, p_scraper, coalesce(length(p_text), 0))
  ON CONFLICT (company_id) DO UPDATE
    SET page_text = EXCLUDED.page_text, scraped_at = now(), scraped_urls = EXCLUDED.scraped_urls,
        scraper = EXCLUDED.scraper, chars = EXCLUDED.chars;
  RETURN jsonb_build_object('status', 'saved', 'id', v_id, 'domain', v_domain, 'chars', coalesce(length(p_text), 0));
END;
$$;

CREATE OR REPLACE FUNCTION public.clay_lookup_company(
  p_domain text,
  p_include_page_text boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = public
AS $$
DECLARE
  v_domain text := normalize_domain(p_domain);
  v_co record;
  v_cls jsonb;
  v_pt record;
BEGIN
  IF v_domain IS NULL OR position('.' IN v_domain) = 0 THEN
    RAISE EXCEPTION 'clay_lookup_company: invalid domain "%"', p_domain;
  END IF;
  SELECT id, enriched, enriched_at, pipeline_version INTO v_co FROM companies WHERE domain = v_domain;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false, 'domain', v_domain);
  END IF;
  SELECT coalesce(jsonb_object_agg(field_key, vals), '{}'::jsonb) INTO v_cls FROM (
    SELECT field_key, jsonb_agg(jsonb_build_object('value', value, 'confidence', confidence,
             'classified_at', classified_at) ORDER BY value) AS vals
    FROM company_classifications WHERE company_id = v_co.id GROUP BY field_key) s;
  SELECT scraped_at, page_text, chars INTO v_pt FROM company_page_text WHERE company_id = v_co.id;
  RETURN jsonb_build_object('found', true, 'id', v_co.id, 'domain', v_domain,
    'enriched', v_co.enriched, 'enriched_at', v_co.enriched_at, 'pipeline_version', v_co.pipeline_version,
    'classifications', v_cls,
    'page_text_present', v_pt.scraped_at IS NOT NULL, 'scraped_at', v_pt.scraped_at, 'page_text_chars', v_pt.chars,
    'page_text', CASE WHEN p_include_page_text THEN v_pt.page_text ELSE NULL END);
END;
$$;

REVOKE ALL ON FUNCTION public.clay_save_classification(text, text, jsonb, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.clay_save_page_text(text, text, text[], text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.clay_lookup_company(text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.clay_save_classification(text, text, jsonb, text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.clay_save_page_text(text, text, text[], text) TO service_role;
GRANT EXECUTE ON FUNCTION public.clay_lookup_company(text, boolean) TO service_role;

-- ---------------------------------------------------------------------------
-- Rollback:
--   DROP FUNCTION IF EXISTS public.clay_lookup_company(text, boolean);
--   DROP FUNCTION IF EXISTS public.clay_save_page_text(text, text, text[], text);
--   DROP FUNCTION IF EXISTS public.clay_save_classification(text, text, jsonb, text, text, text);
--   DROP FUNCTION IF EXISTS public.normalize_domain(text);
