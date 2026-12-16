-- Clay pipeline, round 2 (17 Dec 2026, from Himanshi's updated plan). ADDITIVE ONLY: new columns on
-- companies, one new rules table, new functions; clay_save_company and clay_lookup_company are
-- replaced in place with the SAME signatures (the old profile logic is kept verbatim as
-- clay_save_company_profile). clay_save_classification (created 16 Dec, unused by anything else)
-- is replaced with one extra argument.
--
-- 1. "Done" = all five classifications. required_for_done is now true for qualification, offering
--    model, buyer model, niche tags and the three sub-business fields (ownership, sales channel,
--    revenue model). A company's required set is the fields with industry NULL (qualification,
--    niche) plus the fields of its industry (the e-commerce axes). Industry comes from the
--    company's industry classification, else clay_rules.default_industry. A company whose
--    qualification is not_qualified counts as done (clay_rules.not_qualified_counts_as_done),
--    because nothing else applies to it. enriched is set the moment a company is done.
-- 2. Sub-niches are parked: field sub_niche set inactive (seed rows stay, hidden from the UI,
--    /schema and writes).
-- 3. Profile columns missing today are added as real columns (the rest already exist).
-- 4. Rules that waited on open questions live in ONE table, clay_rules, read by every write path:
--      replace_on_rerun (Q2), qualification_industry (Q3), default_industry,
--      not_qualified_counts_as_done.
-- 5. ONE code path for classifications: clay_save_company now accepts classification keys inside
--    p_fields and runs them through clay_save_classification, exactly like the app endpoint
--    /api/internal/clay/save, which calls this same function. Keys: qualification_status /
--    qualification (+ qualification_confidence), offering_model, buyer_model, ownership,
--    sales_channel, revenue_model (each + <name>_confidence), niche_tags (array of strings or
--    {tag|niche|name|value, confidence}), classifications (generic list of {field, values}),
--    workflow_industry (hint), page_text (+ scraped_urls, scraper). niche_status, niche_low_conf,
--    needs_review, row_cost_usd are merged into custom_data. The old text column companies.niche
--    stays writable under its own name `niche` (List niche); it is NOT the niche tags.
--    A classification value that is not allowed is reported in the result under
--    classification.errors and the rest of the save still happens.
--
-- Rollback: see the bottom of this file.

-- ---------------------------------------------------------------------------
-- 3. Profile columns (instant: no defaults)
ALTER TABLE public.companies
  ADD COLUMN IF NOT EXISTS categories text[],
  ADD COLUMN IF NOT EXISTS products_services text,
  ADD COLUMN IF NOT EXISTS extra_emails text[],
  ADD COLUMN IF NOT EXISTS facebook_url text,
  ADD COLUMN IF NOT EXISTS instagram_url text,
  ADD COLUMN IF NOT EXISTS twitter_url text,
  ADD COLUMN IF NOT EXISTS estimated_monthly_sales numeric,
  ADD COLUMN IF NOT EXISTS estimated_yearly_sales numeric,
  ADD COLUMN IF NOT EXISTS monthly_visits integer,
  ADD COLUMN IF NOT EXISTS installed_apps jsonb,
  ADD COLUMN IF NOT EXISTS installed_apps_count integer;

-- ---------------------------------------------------------------------------
-- 1 and 2. Registry
UPDATE public.classification_fields SET required_for_done = true
  WHERE key IN ('qualification','offering_model','buyer_model','niche','ownership','sales_channel','revenue_model');
UPDATE public.classification_fields SET active = false WHERE key = 'sub_niche';

-- 4. Rules table
CREATE TABLE IF NOT EXISTS public.clay_rules (
  key   text PRIMARY KEY,
  value jsonb NOT NULL,
  note  text
);
ALTER TABLE public.clay_rules ENABLE ROW LEVEL SECURITY;
INSERT INTO public.clay_rules (key, value, note) VALUES
  ('replace_on_rerun', 'true'::jsonb, 'Q2: a re-run replaces the old answer for a classification field (false = keep the old one).'),
  ('qualification_industry', '{"qualified":"ecommerce","needs_review":"ecommerce","not_qualified":null}'::jsonb,
     'Q3: what a qualification verdict writes for Industry (null = leave Industry alone).'),
  ('default_industry', '"ecommerce"'::jsonb, 'Industry assumed when a company has none yet, and the industry the Q3 rule applies to.'),
  ('not_qualified_counts_as_done', 'true'::jsonb, 'A not_qualified company is done: nothing else applies, so it is not re-run.')
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.clay_rule(p_key text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = public
AS $$ SELECT value FROM clay_rules WHERE key = p_key $$;

-- Fields still missing for a company to be done (empty array = done).
CREATE OR REPLACE FUNCTION public.clay_missing_fields(p_company_id uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SET search_path = public
AS $$
DECLARE
  v_industry text;
  v_qual text;
  v_missing text[];
BEGIN
  SELECT value INTO v_industry FROM company_classifications WHERE company_id = p_company_id AND field_key = 'industry' LIMIT 1;
  SELECT value INTO v_qual FROM company_classifications WHERE company_id = p_company_id AND field_key = 'qualification' LIMIT 1;
  IF v_qual = 'not_qualified' AND coalesce((clay_rule('not_qualified_counts_as_done'))::boolean, false) THEN
    RETURN ARRAY[]::text[];
  END IF;
  v_industry := coalesce(v_industry, clay_rule('default_industry') #>> '{}');
  SELECT coalesce(array_agg(f.key ORDER BY f.sort), ARRAY[]::text[]) INTO v_missing
  FROM classification_fields f
  WHERE f.required_for_done AND f.active AND (f.industry IS NULL OR f.industry = v_industry)
    AND NOT EXISTS (SELECT 1 FROM company_classifications cc WHERE cc.company_id = p_company_id AND cc.field_key = f.key);
  RETURN v_missing;
END;
$$;

-- ---------------------------------------------------------------------------
-- clay_save_classification: now reads clay_rules, applies the Q3 industry rule and the done rule.
DROP FUNCTION IF EXISTS public.clay_save_classification(text, text, jsonb, text, text, text);
CREATE OR REPLACE FUNCTION public.clay_save_classification(
  p_domain text,
  p_field text,
  p_values jsonb,
  p_source text DEFAULT NULL,
  p_pipeline_version text DEFAULT NULL,
  p_mode text DEFAULT NULL,                 -- replace | keep; NULL = clay_rules.replace_on_rerun
  p_workflow_industry text DEFAULT NULL     -- industry of the calling workflow (Q3 rule scope)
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
  v_mode    text := coalesce(p_mode, CASE WHEN coalesce((clay_rule('replace_on_rerun'))::boolean, true) THEN 'replace' ELSE 'keep' END);
  v_default text := clay_rule('default_industry') #>> '{}';
  v_ind     text;
  v_missing text[];
  v_done    boolean := false;
BEGIN
  IF v_domain IS NULL OR position('.' IN v_domain) = 0 THEN
    RAISE EXCEPTION 'clay_save_classification: invalid domain "%"', p_domain;
  END IF;
  IF v_mode NOT IN ('replace', 'keep') THEN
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

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_values) LOOP
    IF jsonb_typeof(v_item) = 'object' THEN
      v_raw := coalesce(v_item->>'value', v_item->>'tag', v_item->>'niche', v_item->>'name');
      v_conf := NULLIF(coalesce(v_item->>'confidence', v_item->>'conf', v_item->>'score'), '')::numeric;
    ELSE
      v_raw := v_item #>> '{}';
      v_conf := NULL;
    END IF;
    v_slug := NULL;
    SELECT value INTO v_slug FROM classification_values
      WHERE field_key = p_field AND (lower(value) = lower(btrim(v_raw)) OR lower(label) = lower(btrim(v_raw))
            OR lower(btrim(v_raw)) = ANY (aliases));
    IF v_slug IS NULL THEN
      RAISE EXCEPTION 'clay_save_classification: value "%" is not allowed for field "%"', v_raw, p_field;
    END IF;
    IF v_conf IS NOT NULL AND (v_conf < 0 OR v_conf > 1) THEN
      RAISE EXCEPTION 'clay_save_classification: confidence must be between 0 and 1';
    END IF;
    v_rows := v_rows || jsonb_build_object('value', v_slug, 'confidence', v_conf);
  END LOOP;

  SELECT id INTO v_id FROM companies WHERE domain = v_domain;
  IF NOT FOUND THEN
    v_id := (clay_save_company_profile(v_domain, '{}'::jsonb, false, NULL, false) ->> 'id')::uuid;
  END IF;

  IF v_mode = 'keep' AND EXISTS (SELECT 1 FROM company_classifications WHERE company_id = v_id AND field_key = p_field) THEN
    RETURN jsonb_build_object('status', 'skipped_existing', 'id', v_id, 'domain', v_domain, 'field', p_field);
  END IF;

  DELETE FROM company_classifications WHERE company_id = v_id AND field_key = p_field;
  INSERT INTO company_classifications (company_id, field_key, value, confidence, source, pipeline_version)
  SELECT v_id, p_field, r.value, r.confidence, p_source, p_pipeline_version
  FROM jsonb_to_recordset(v_rows) AS r(value text, confidence numeric)
  ON CONFLICT (company_id, field_key, value) DO UPDATE
    SET confidence = EXCLUDED.confidence, classified_at = now(),
        source = EXCLUDED.source, pipeline_version = EXCLUDED.pipeline_version;

  -- Q3: a qualification verdict can set Industry (rule in clay_rules, scoped to the default industry).
  IF p_field = 'qualification' AND coalesce(p_workflow_industry, v_default) = v_default THEN
    v_ind := clay_rule('qualification_industry') ->> ((v_rows->0)->>'value');
    IF v_ind IS NOT NULL AND EXISTS (SELECT 1 FROM classification_values WHERE field_key = 'industry' AND value = v_ind) THEN
      DELETE FROM company_classifications WHERE company_id = v_id AND field_key = 'industry';
      INSERT INTO company_classifications (company_id, field_key, value, confidence, source, pipeline_version)
      VALUES (v_id, 'industry', v_ind, NULLIF((v_rows->0)->>'confidence', '')::numeric, p_source, p_pipeline_version);
    END IF;
  END IF;

  -- Done rule: nothing missing = enriched.
  v_missing := clay_missing_fields(v_id);
  IF cardinality(v_missing) = 0 THEN
    UPDATE companies SET enriched = true, enriched_at = now(),
      pipeline_version = coalesce(p_pipeline_version, pipeline_version), last_updated = now()
    WHERE id = v_id AND NOT enriched;
    v_done := true;
  END IF;

  RETURN jsonb_build_object('status', 'saved', 'id', v_id, 'domain', v_domain, 'field', p_field,
    'values', v_rows, 'enriched', v_done, 'missing', to_jsonb(v_missing));
END;
$$;

-- ---------------------------------------------------------------------------
-- clay_save_company: the profile logic (unchanged from lib/data/clay-enriched-and-save.sql) moves to
-- clay_save_company_profile; clay_save_company becomes the single entry point.
CREATE OR REPLACE FUNCTION public.clay_save_company_profile(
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
  v_domain := normalize_domain(p_domain);
  IF v_domain IS NULL OR position('.' IN v_domain) = 0 THEN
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
  v_fields   jsonb := coalesce(p_fields, '{}'::jsonb);
  v_profile  jsonb;
  v_custom   jsonb := '{}'::jsonb;
  v_res      jsonb;
  v_id       uuid;
  v_domain   text := normalize_domain(p_domain);
  v_items    jsonb := '[]'::jsonb;
  v_item     jsonb;
  v_el       jsonb;
  v_label    text;
  v_conf     numeric;
  v_tags     jsonb;
  v_hint     text := v_fields->>'workflow_industry';
  v_saved    text[] := ARRAY[]::text[];
  v_errors   jsonb := '[]'::jsonb;
  v_missing  text[];
  v_enriched boolean;
  k          text;
  -- keys that are not companies columns: classification sugar, page text, pipeline extras.
  v_sugar constant text[] := ARRAY['qualification_status','qualification','qualification_confidence',
    'offering_model','offering_model_confidence','buyer_model','buyer_model_confidence','ownership',
    'ownership_confidence','sales_channel','sales_channel_confidence','revenue_model',
    'revenue_model_confidence','niche_tags','classifications','workflow_industry','page_text',
    'scraped_urls','scraper'];
  v_extras constant text[] := ARRAY['niche_status','niche_low_conf','needs_review','row_cost_usd'];
BEGIN
  IF jsonb_typeof(v_fields) <> 'object' THEN
    RAISE EXCEPTION 'clay_save_company: p_fields must be a JSON object';
  END IF;

  -- Profile part: everything that is a companies column (pipeline extras go to custom_data).
  v_profile := v_fields;
  FOREACH k IN ARRAY v_sugar LOOP v_profile := v_profile - k; END LOOP;
  FOREACH k IN ARRAY v_extras LOOP
    IF v_fields ? k THEN
      v_custom := v_custom || jsonb_build_object(k, v_fields->k);
      v_profile := v_profile - k;
    END IF;
  END LOOP;
  IF v_custom <> '{}'::jsonb THEN
    v_profile := jsonb_set(v_profile, '{custom_data}', coalesce(v_profile->'custom_data', '{}'::jsonb) || v_custom);
  END IF;

  v_res := clay_save_company_profile(p_domain, v_profile, p_mark_enriched, p_pipeline_version, p_force);
  v_id := (v_res->>'id')::uuid;

  -- Classification items from the pipeline names (sugar) and the generic list.
  v_label := coalesce(
    CASE WHEN jsonb_typeof(v_fields->'qualification_status') = 'string' THEN v_fields->>'qualification_status' END,
    CASE WHEN jsonb_typeof(v_fields->'qualification') = 'string' AND (v_fields->>'qualification') !~ '^\s*[0-9.]+\s*$'
         THEN v_fields->>'qualification' END);
  v_conf := coalesce(
    CASE WHEN jsonb_typeof(v_fields->'qualification_confidence') IN ('number','string') THEN NULLIF(v_fields->>'qualification_confidence','')::numeric END,
    CASE WHEN (v_fields->>'qualification') ~ '^\s*[0-9.]+\s*$' THEN (v_fields->>'qualification')::numeric END);
  IF v_label IS NOT NULL AND btrim(v_label) <> '' THEN
    v_items := v_items || jsonb_build_object('field', 'qualification',
      'values', jsonb_build_array(jsonb_build_object('value', v_label, 'confidence', v_conf)));
  END IF;

  FOREACH k IN ARRAY ARRAY['offering_model','buyer_model','ownership','sales_channel','revenue_model'] LOOP
    IF coalesce(btrim(v_fields->>k), '') <> '' AND jsonb_typeof(v_fields->k) = 'string' THEN
      v_items := v_items || jsonb_build_object('field', k, 'values', jsonb_build_array(
        jsonb_build_object('value', v_fields->>k,
          'confidence', NULLIF(v_fields->>(k || '_confidence'), '')::numeric)));
    END IF;
  END LOOP;

  v_tags := v_fields->'niche_tags';
  IF jsonb_typeof(v_tags) = 'string' THEN
    BEGIN v_tags := (v_fields->>'niche_tags')::jsonb; EXCEPTION WHEN others THEN v_tags := to_jsonb(ARRAY[v_fields->>'niche_tags']); END;
  END IF;
  IF jsonb_typeof(v_tags) = 'array' AND jsonb_array_length(v_tags) > 0 THEN
    v_items := v_items || jsonb_build_object('field', 'niche', 'values', v_tags);
  END IF;

  IF jsonb_typeof(v_fields->'classifications') = 'array' THEN
    v_items := v_items || (v_fields->'classifications');
  END IF;

  -- qualification first so the Q3 industry rule is in place before the done check of later fields.
  FOR v_item IN SELECT x FROM jsonb_array_elements(v_items) x ORDER BY (x->>'field' <> 'qualification') LOOP
    BEGIN
      v_el := clay_save_classification(p_domain, v_item->>'field',
        CASE WHEN jsonb_typeof(v_item->'values') = 'array' THEN v_item->'values' ELSE jsonb_build_array(v_item->'values') END,
        'clay', p_pipeline_version, NULL, v_hint);
      v_saved := array_append(v_saved, v_item->>'field');
    EXCEPTION WHEN others THEN
      v_errors := v_errors || jsonb_build_object('field', v_item->>'field', 'error', SQLERRM);
    END;
  END LOOP;

  IF jsonb_typeof(v_fields->'page_text') = 'string' THEN
    PERFORM clay_save_page_text(p_domain, v_fields->>'page_text',
      CASE WHEN jsonb_typeof(v_fields->'scraped_urls') = 'array'
           THEN ARRAY(SELECT jsonb_array_elements_text(v_fields->'scraped_urls')) END,
      v_fields->>'scraper');
    v_saved := array_append(v_saved, 'page_text');
  END IF;

  v_missing := clay_missing_fields(v_id);
  SELECT enriched INTO v_enriched FROM companies WHERE id = v_id;
  RETURN v_res || jsonb_build_object('enriched', v_enriched,
    'classification', jsonb_build_object('saved', to_jsonb(v_saved), 'errors', v_errors, 'missing', to_jsonb(v_missing)));
END;
$$;

-- clay_save_page_text must create the company through the profile function (same as before).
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
    v_id := (clay_save_company_profile(v_domain, '{}'::jsonb, false, NULL, false) ->> 'id')::uuid;
  END IF;
  INSERT INTO company_page_text (company_id, page_text, scraped_at, scraped_urls, scraper, chars)
  VALUES (v_id, p_text, now(), p_urls, p_scraper, coalesce(length(p_text), 0))
  ON CONFLICT (company_id) DO UPDATE
    SET page_text = EXCLUDED.page_text, scraped_at = now(), scraped_urls = EXCLUDED.scraped_urls,
        scraper = EXCLUDED.scraper, chars = EXCLUDED.chars;
  RETURN jsonb_build_object('status', 'saved', 'id', v_id, 'domain', v_domain, 'chars', coalesce(length(p_text), 0));
END;
$$;

-- clay_lookup_company: add what is still missing for "done".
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
    'missing', to_jsonb(clay_missing_fields(v_co.id)),
    'classifications', v_cls,
    'page_text_present', v_pt.scraped_at IS NOT NULL, 'scraped_at', v_pt.scraped_at, 'page_text_chars', v_pt.chars,
    'page_text', CASE WHEN p_include_page_text THEN v_pt.page_text ELSE NULL END);
END;
$$;

REVOKE ALL ON FUNCTION public.clay_save_classification(text, text, jsonb, text, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.clay_save_company_profile(text, jsonb, boolean, text, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.clay_missing_fields(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.clay_rule(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.clay_save_classification(text, text, jsonb, text, text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.clay_save_company_profile(text, jsonb, boolean, text, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.clay_missing_fields(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.clay_rule(text) TO service_role;
REVOKE ALL ON FUNCTION public.clay_save_company(text, jsonb, boolean, text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.clay_save_company(text, jsonb, boolean, text, boolean) TO service_role;

-- ---------------------------------------------------------------------------
-- Rollback:
--   -- put clay_save_company back to the profile-only body: re-run lib/data/clay-enriched-and-save.sql
--   -- (its CREATE OR REPLACE section), then:
--   DROP FUNCTION IF EXISTS public.clay_save_company_profile(text, jsonb, boolean, text, boolean);
--   DROP FUNCTION IF EXISTS public.clay_missing_fields(uuid);
--   DROP FUNCTION IF EXISTS public.clay_rule(text);
--   DROP TABLE IF EXISTS public.clay_rules;
--   UPDATE public.classification_fields SET required_for_done = (key = 'qualification'), active = true
--     WHERE key IN ('qualification','offering_model','buyer_model','niche','ownership','sales_channel','revenue_model','sub_niche');
--   ALTER TABLE public.companies DROP COLUMN IF EXISTS categories, DROP COLUMN IF EXISTS products_services,
--     DROP COLUMN IF EXISTS extra_emails, DROP COLUMN IF EXISTS facebook_url, DROP COLUMN IF EXISTS instagram_url,
--     DROP COLUMN IF EXISTS twitter_url, DROP COLUMN IF EXISTS estimated_monthly_sales,
--     DROP COLUMN IF EXISTS estimated_yearly_sales, DROP COLUMN IF EXISTS monthly_visits,
--     DROP COLUMN IF EXISTS installed_apps, DROP COLUMN IF EXISTS installed_apps_count;
--   -- clay_save_classification (7 args): re-run lib/data/clay-classifications.sql for the 6-arg version.
