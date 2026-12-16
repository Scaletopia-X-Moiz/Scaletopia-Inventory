-- Classification, blocklist and State filters for the Companies list (Saqlain Phase 1, plan steps
-- 1.5, 1.6 and 1.8). Apply AFTER classifications.sql, clay-classifications.sql, client-blocklist.sql.
--
-- ADDITIVE: new helper functions plus one expression index. Two existing functions are patched in
-- place with CREATE OR REPLACE (companies_matching_virtual_filters, company_push_status_counts): the
-- patch inserts ONE block of predicates right after the open-tags predicate and changes nothing else.
-- The patch reads the live function body (pg_get_functiondef) and replaces one anchor line, so it
-- cannot drift from what is deployed. It is a no-op when already applied.
--
-- New filter payload keys (all optional, ignored when absent):
--   classification: [{field, include:[...], exclude:[...], minConfidence}]   (only active fields)
--   blockClient:    "<client uuid>"   hide companies whose domain is on that client's blocklist
--   state:          {include:[...], exclude:[...]}   two-letter US codes, via normalize_state(companies.state)
--
-- NOT patched: company_filter_options (the facet counts of the existing filters do not narrow by the
-- new filters) and the six people RPCs. Classification facet counts come from the new
-- company_classification_facets, which does narrow by every other filter.
--
-- Rollback: see the bottom of this file.

CREATE OR REPLACE FUNCTION public.normalize_state(p_state text) RETURNS text
LANGUAGE sql IMMUTABLE
AS $$
  SELECT ('{"al":"AL","alabama":"AL","ak":"AK","alaska":"AK","az":"AZ","arizona":"AZ","ar":"AR","arkansas":"AR","ca":"CA","california":"CA","co":"CO","colorado":"CO","ct":"CT","connecticut":"CT","de":"DE","delaware":"DE","dc":"DC","district of columbia":"DC","fl":"FL","florida":"FL","ga":"GA","georgia":"GA","hi":"HI","hawaii":"HI","id":"ID","idaho":"ID","il":"IL","illinois":"IL","in":"IN","indiana":"IN","ia":"IA","iowa":"IA","ks":"KS","kansas":"KS","ky":"KY","kentucky":"KY","la":"LA","louisiana":"LA","me":"ME","maine":"ME","md":"MD","maryland":"MD","ma":"MA","massachusetts":"MA","mi":"MI","michigan":"MI","mn":"MN","minnesota":"MN","ms":"MS","mississippi":"MS","mo":"MO","missouri":"MO","mt":"MT","montana":"MT","ne":"NE","nebraska":"NE","nv":"NV","nevada":"NV","nh":"NH","new hampshire":"NH","nj":"NJ","new jersey":"NJ","nm":"NM","new mexico":"NM","ny":"NY","new york":"NY","nc":"NC","north carolina":"NC","nd":"ND","north dakota":"ND","oh":"OH","ohio":"OH","ok":"OK","oklahoma":"OK","or":"OR","oregon":"OR","pa":"PA","pennsylvania":"PA","ri":"RI","rhode island":"RI","sc":"SC","south carolina":"SC","sd":"SD","south dakota":"SD","tn":"TN","tennessee":"TN","tx":"TX","texas":"TX","ut":"UT","utah":"UT","vt":"VT","vermont":"VT","va":"VA","virginia":"VA","wa":"WA","washington":"WA","wv":"WV","west virginia":"WV","wi":"WI","wisconsin":"WI","wy":"WY","wyoming":"WY","washington dc":"DC","washington d.c.":"DC","d.c.":"DC"}'::jsonb) ->> lower(regexp_replace(btrim(coalesce(p_state, '')), '\s+', ' ', 'g'))
$$;

-- Expression index so the State filter does not scan and normalize 400k rows.
CREATE INDEX IF NOT EXISTS idx_companies_state_norm ON public.companies (public.normalize_state(state));

CREATE OR REPLACE FUNCTION public.classification_include_ids(filters jsonb) RETURNS SETOF uuid
LANGUAGE sql STABLE
AS $$
  WITH f AS (
    SELECT x->>'field' AS field,
           ARRAY(SELECT jsonb_array_elements_text(x->'include')) AS inc,
           NULLIF(x->>'minConfidence', '')::numeric AS minconf
    FROM jsonb_array_elements(COALESCE(filters->'classification', '[]'::jsonb)) x
    WHERE jsonb_array_length(COALESCE(x->'include', '[]'::jsonb)) > 0)
  SELECT cc.company_id
  FROM f JOIN company_classifications cc
    ON cc.field_key = f.field AND cc.value = ANY (f.inc) AND (f.minconf IS NULL OR cc.confidence >= f.minconf)
  GROUP BY cc.company_id
  HAVING count(DISTINCT cc.field_key) = (SELECT count(*) FROM f)
$$;

CREATE OR REPLACE FUNCTION public.classification_exclude_ids(filters jsonb) RETURNS SETOF uuid
LANGUAGE sql STABLE
AS $$
  SELECT DISTINCT cc.company_id
  FROM jsonb_array_elements(COALESCE(filters->'classification', '[]'::jsonb)) x
  JOIN company_classifications cc
    ON cc.field_key = x->>'field'
   AND cc.value IN (SELECT jsonb_array_elements_text(COALESCE(x->'exclude', '[]'::jsonb)))
$$;

-- Facet counts per classification field, narrowed by every OTHER active filter (a field's own
-- selection is ignored for its own counts, same rule as the existing facets). p_all = true skips
-- the narrowing (nothing is active) and counts straight from the table.
CREATE OR REPLACE FUNCTION public.company_classification_facets(filters jsonb DEFAULT '{}'::jsonb, p_all boolean DEFAULT false)
RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = public
AS $$
DECLARE
  f record;
  fx jsonb;
  arr jsonb;
  v_ids uuid[];
  v_all uuid[];
  res jsonb := '{}'::jsonb;
BEGIN
  -- The matching scan is the expensive part, so run it once for the full filter set and again only
  -- for a field that has its own selection (its counts must ignore that selection).
  IF NOT p_all THEN
    v_all := ARRAY(SELECT id FROM companies_matching_virtual_filters(filters));
  END IF;
  FOR f IN SELECT key FROM classification_fields WHERE active LOOP
    IF p_all THEN
      SELECT coalesce(jsonb_agg(jsonb_build_object('id', value, 'count', n) ORDER BY n DESC), '[]'::jsonb) INTO arr
      FROM (SELECT value, count(*) AS n FROM company_classifications WHERE field_key = f.key GROUP BY value) s;
    ELSE
      IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(filters->'classification', '[]'::jsonb)) x WHERE x->>'field' = f.key) THEN
        fx := jsonb_set(filters, '{classification}', coalesce((
                SELECT jsonb_agg(x) FROM jsonb_array_elements(coalesce(filters->'classification', '[]'::jsonb)) x
                WHERE x->>'field' <> f.key), '[]'::jsonb));
        v_ids := ARRAY(SELECT id FROM companies_matching_virtual_filters(fx));
      ELSE
        v_ids := v_all;
      END IF;
      SELECT coalesce(jsonb_agg(jsonb_build_object('id', value, 'count', n) ORDER BY n DESC), '[]'::jsonb) INTO arr
      FROM (SELECT cc.value, count(*) AS n
            FROM company_classifications cc JOIN unnest(v_ids) u(id) ON u.id = cc.company_id
            WHERE cc.field_key = f.key
            GROUP BY cc.value) s;
    END IF;
    res := res || jsonb_build_object(f.key, arr);
  END LOOP;
  RETURN res;
END;
$$;

-- ---------------------------------------------------------------------------
-- Patch the two existing functions (one anchor each).
DO $patch$
DECLARE
  v_extra constant text := $x$
      AND (COALESCE(jsonb_array_length(filters->'classification'), 0) = 0 OR (
            (NOT EXISTS (SELECT 1 FROM jsonb_array_elements(filters->'classification') x WHERE jsonb_array_length(COALESCE(x->'include', '[]'::jsonb)) > 0)
              OR c.id IN (SELECT classification_include_ids(filters)))
            AND NOT (c.id IN (SELECT classification_exclude_ids(filters)))))
      AND (filters->>'blockClient' IS NULL OR NOT EXISTS (
            SELECT 1 FROM client_blocklist b WHERE b.client_id = safe_uuid(filters->>'blockClient') AND b.domain = c.domain))
      AND (COALESCE(jsonb_array_length(filters#>'{state,include}'), 0) = 0
            OR normalize_state(c.state) IN (SELECT jsonb_array_elements_text(filters#>'{state,include}')))
      AND (COALESCE(jsonb_array_length(filters#>'{state,exclude}'), 0) = 0 OR normalize_state(c.state) IS NULL
            OR NOT (normalize_state(c.state) IN (SELECT jsonb_array_elements_text(filters#>'{state,exclude}'))))$x$;
  v_anchor_match constant text := 'AND (cardinality(p.opentags_inc) = 0 OR (c.open_tags IS NOT NULL AND c.open_tags && p.opentags_inc))';
  v_anchor_counts constant text := 'AND (cardinality(pr.opentags_inc) = 0 OR (c.open_tags IS NOT NULL AND c.open_tags && pr.opentags_inc))';
  v_def text;
BEGIN
  v_def := pg_get_functiondef('public.companies_matching_virtual_filters'::regproc);
  IF position('classification_include_ids' IN v_def) = 0 THEN
    IF (length(v_def) - length(replace(v_def, v_anchor_match, ''))) / length(v_anchor_match) <> 1 THEN
      RAISE EXCEPTION 'companies_matching_virtual_filters: anchor not found exactly once';
    END IF;
    EXECUTE replace(v_def, v_anchor_match, v_anchor_match || v_extra);
  END IF;

  v_def := pg_get_functiondef('public.company_push_status_counts'::regproc);
  IF position('classification_include_ids' IN v_def) = 0 THEN
    IF (length(v_def) - length(replace(v_def, v_anchor_counts, ''))) / length(v_anchor_counts) <> 1 THEN
      RAISE EXCEPTION 'company_push_status_counts: anchor not found exactly once';
    END IF;
    EXECUTE replace(v_def, v_anchor_counts, v_anchor_counts || v_extra);
  END IF;
END
$patch$;

REVOKE ALL ON FUNCTION public.company_classification_facets(jsonb, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.company_classification_facets(jsonb, boolean) TO service_role;

-- ---------------------------------------------------------------------------
-- Rollback. Restore the two patched functions from their pre-patch bodies (lib/data/open-tags.sql
-- holds the last version of both), then:
--   DROP FUNCTION IF EXISTS public.company_classification_facets(jsonb, boolean);
--   DROP FUNCTION IF EXISTS public.classification_exclude_ids(jsonb);
--   DROP FUNCTION IF EXISTS public.classification_include_ids(jsonb);
--   DROP INDEX IF EXISTS public.idx_companies_state_norm;
--   DROP FUNCTION IF EXISTS public.normalize_state(text);
