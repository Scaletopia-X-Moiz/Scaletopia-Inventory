-- Question 14 (Himanshi's Clay data bank check): the old direct call was
--   select domain, custom_data from companies where domain = ...
-- /api/internal/clay/lookup now returns custom_data too, so Clay can switch without losing that column.
-- Only change to clay_lookup_company: the extra "custom_data" key in the result. Additive, safe to apply.
-- ROLLBACK: re-run the clay_lookup_company definition from lib/data/answers-clay-functions.sql.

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
  SELECT id, enriched, enriched_at, pipeline_version, custom_data INTO v_co FROM companies WHERE domain = v_domain;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false, 'domain', v_domain);
  END IF;
  SELECT coalesce(jsonb_object_agg(field_key, vals), '{}'::jsonb) INTO v_cls FROM (
    SELECT field_key, jsonb_agg(jsonb_build_object('value', value, 'confidence', confidence,
             'classified_at', classified_at, 'source', source) ORDER BY value) AS vals
    FROM company_classifications WHERE company_id = v_co.id GROUP BY field_key) s;
  SELECT scraped_at, page_text, chars INTO v_pt FROM company_page_text WHERE company_id = v_co.id;
  RETURN jsonb_build_object('found', true, 'id', v_co.id, 'domain', v_domain,
    'custom_data', coalesce(v_co.custom_data, '{}'::jsonb), 'enriched', v_co.enriched, 'enriched_at', v_co.enriched_at, 'pipeline_version', v_co.pipeline_version,
    'missing', to_jsonb(clay_missing_fields(v_co.id)),
    'classifications', v_cls,
    'page_text_present', v_pt.scraped_at IS NOT NULL, 'scraped_at', v_pt.scraped_at, 'page_text_chars', v_pt.chars,
    'page_text', CASE WHEN p_include_page_text THEN v_pt.page_text ELSE NULL END);
END;
$$;

REVOKE ALL ON FUNCTION public.clay_lookup_company(text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.clay_lookup_company(text, boolean) TO service_role;
