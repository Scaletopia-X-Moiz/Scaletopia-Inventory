-- Answers round (17 Dec 2026, Saqlain): Clay write-path changes for Q1, Q5 and Q7.
-- Replaces four functions in place (same signatures; bodies are the lib/data/clay-pipeline-v2.sql
-- versions plus the edits below) and updates one clay_rules row. Apply AFTER clay-pipeline-v2.sql.
--
--   Q5  Legacy list-niche tags (source = 'legacy_niche', lib/data/legacy-niche-backfill.sql):
--       * do NOT count toward "done": clay_missing_fields ignores them, so clay_lookup_company.missing
--         still lists niche for a company that only has legacy tags;
--       * are replaced by the tagger: clay_save_classification already deletes every row of the field
--         before inserting; in 'keep' mode a legacy row no longer blocks the write.
--   Q1  Latest run wins for classifications, also on an enriched company: clay_save_company protects
--       profile columns on an enriched company (status skipped_enriched unless p_force) but always
--       writes classification keys and page text. The response now has "skipped": ["profile"] when
--       the profile part was skipped.
--   Q7  Industry-extensible qualification rule: a Qualified or Borderline verdict from an industry's
--       qualification workflow sets Industry to THAT industry (ecommerce, services, saas). Clay says
--       which one with workflow_industry (or qualification_industry) in the save payload; default is
--       clay_rules.default_industry (ecommerce). Not a Fit leaves Industry empty and counts as done.
--       The rule is now clay_rules.qualification_sets_industry ({verdict: true|false}); the old
--       qualification_industry row (verdict -> industry) is removed.
--   clay_lookup_company also returns "source" per classification value, so Clay can tell a legacy tag.
--
-- Rollback: re-run the four function bodies from lib/data/clay-pipeline-v2.sql, then
--   INSERT INTO public.clay_rules (key, value, note) VALUES ('qualification_industry',
--     '{"qualified":"ecommerce","needs_review":"ecommerce","not_qualified":null}'::jsonb,
--     'Q3: what a qualification verdict writes for Industry (null = leave Industry alone).')
--     ON CONFLICT (key) DO NOTHING;
--   DELETE FROM public.clay_rules WHERE key = 'qualification_sets_industry';

INSERT INTO public.clay_rules (key, value, note) VALUES
  ('qualification_sets_industry', '{"qualified":true,"needs_review":true,"not_qualified":false}'::jsonb,
   'Q3/Q7: which qualification verdicts set Industry to the workflow''s industry (workflow_industry in the save payload, default default_industry). false = leave Industry alone.')
ON CONFLICT (key) DO NOTHING;
DELETE FROM public.clay_rules WHERE key = 'qualification_industry';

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
    AND NOT EXISTS (SELECT 1 FROM company_classifications cc WHERE cc.company_id = p_company_id AND cc.field_key = f.key
                    AND cc.source IS DISTINCT FROM 'legacy_niche');  -- legacy tags never count toward done (Q5)
  RETURN v_missing;
END;
$$;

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
  v_wf      text;     -- industry slug of the calling workflow (Q7)
  v_missing text[];
  v_done    boolean := false;
BEGIN
  IF v_domain IS NULL OR position('.' IN v_domain) = 0 THEN
    RAISE EXCEPTION 'clay_save_classification: invalid domain "%"', p_domain;
  END IF;
  IF v_mode NOT IN ('replace', 'keep') THEN
    RAISE EXCEPTION 'clay_save_classification: p_mode must be replace or keep';
  END IF;
  -- Q7: the workflow's industry (e-commerce, services, saas) or the default when none is sent.
  SELECT value INTO v_wf FROM classification_values
    WHERE field_key = 'industry' AND (lower(value) = lower(btrim(coalesce(p_workflow_industry, v_default)))
       OR lower(label) = lower(btrim(coalesce(p_workflow_industry, v_default)))
       OR lower(btrim(coalesce(p_workflow_industry, v_default))) = ANY (aliases));
  IF p_workflow_industry IS NOT NULL AND v_wf IS NULL THEN
    RAISE EXCEPTION 'clay_save_classification: workflow industry "%" is not an Industry value', p_workflow_industry;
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

  -- A legacy list-niche tag never blocks a real one (Q5), so 'keep' ignores it.
  IF v_mode = 'keep' AND EXISTS (SELECT 1 FROM company_classifications WHERE company_id = v_id AND field_key = p_field
                                  AND source IS DISTINCT FROM 'legacy_niche') THEN
    RETURN jsonb_build_object('status', 'skipped_existing', 'id', v_id, 'domain', v_domain, 'field', p_field);
  END IF;

  -- Replace: every row of the field goes first, legacy rows included (Q5: the tagger overrides the old name).
  DELETE FROM company_classifications WHERE company_id = v_id AND field_key = p_field;
  INSERT INTO company_classifications (company_id, field_key, value, confidence, source, pipeline_version)
  SELECT v_id, p_field, r.value, r.confidence, p_source, p_pipeline_version
  FROM jsonb_to_recordset(v_rows) AS r(value text, confidence numeric)
  ON CONFLICT (company_id, field_key, value) DO UPDATE
    SET confidence = EXCLUDED.confidence, classified_at = now(),
        source = EXCLUDED.source, pipeline_version = EXCLUDED.pipeline_version;

  -- Q3/Q7: a Qualified or Borderline verdict from an industry's qualification workflow sets Industry to
  -- that industry (rule clay_rules.qualification_sets_industry per verdict; workflow industry from the
  -- caller, default e-commerce). Not a Fit leaves Industry alone.
  IF p_field = 'qualification' AND v_wf IS NOT NULL
     AND coalesce((clay_rule('qualification_sets_industry') ->> ((v_rows->0)->>'value'))::boolean, false) THEN
    DELETE FROM company_classifications WHERE company_id = v_id AND field_key = 'industry';
    INSERT INTO company_classifications (company_id, field_key, value, confidence, source, pipeline_version)
    VALUES (v_id, 'industry', v_wf, NULLIF((v_rows->0)->>'confidence', '')::numeric, p_source, p_pipeline_version);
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
  v_hint     text := coalesce(NULLIF(v_fields->>'workflow_industry', ''), NULLIF(v_fields->>'qualification_industry', ''));
  v_skipped  text[] := ARRAY[]::text[];
  v_saved    text[] := ARRAY[]::text[];
  v_errors   jsonb := '[]'::jsonb;
  v_missing  text[];
  v_enriched boolean;
  k          text;
  -- keys that are not companies columns: classification sugar, page text, pipeline extras.
  v_sugar constant text[] := ARRAY['qualification_status','qualification','qualification_confidence',
    'offering_model','offering_model_confidence','buyer_model','buyer_model_confidence','ownership',
    'ownership_confidence','sales_channel','sales_channel_confidence','revenue_model',
    'revenue_model_confidence','niche_tags','classifications','workflow_industry','qualification_industry','page_text',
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
  -- Q1: an enriched company keeps its profile fields (unless p_force) but classifications and page text
  -- are always refreshable (latest run wins). Say which part was skipped.
  IF v_res->>'status' = 'skipped_enriched' THEN v_skipped := ARRAY['profile']; END IF;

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
  RETURN v_res || jsonb_build_object('enriched', v_enriched, 'skipped', to_jsonb(v_skipped),
    'classification', jsonb_build_object('saved', to_jsonb(v_saved), 'errors', v_errors, 'missing', to_jsonb(v_missing)));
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
             'classified_at', classified_at, 'source', source) ORDER BY value) AS vals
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

REVOKE ALL ON FUNCTION public.clay_missing_fields(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.clay_save_classification(text, text, jsonb, text, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.clay_save_company(text, jsonb, boolean, text, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.clay_lookup_company(text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.clay_missing_fields(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.clay_save_classification(text, text, jsonb, text, text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.clay_save_company(text, jsonb, boolean, text, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.clay_lookup_company(text, boolean) TO service_role;
