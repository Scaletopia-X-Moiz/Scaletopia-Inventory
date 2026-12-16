-- People-side filters (17 Dec 2026, Saqlain Q9: the people list, people filters and people exports get
-- the classification, state, blocklist and enriched filters too). Apply AFTER classification-filters.sql,
-- enriched-filters.sql and blocklist-reasons.sql.
--
-- The blocklist predicate likewise uses uncorrelated key sets (hashed once), not a correlated NOT EXISTS per
-- person (measured 35 s for one blocked domain with the correlated form), and never reads a companies column
-- directly: a bare co.<column> keeps the people-to-companies join alive (18 s), while a company-id set lets
-- the planner drop it.
-- Company-attribute predicates (state, enriched, enriched at, pipeline version) are written as uncorrelated
-- company-id sets (p.company_id IN (SELECT ... FROM companies ...)) so the planner hashes a small set
-- instead of joining every person to companies (measured 12-20 s with a plain co.<column> test).
--
-- Every one of these reads the person's LINKED COMPANY (people.company_id -> companies); people have no
-- classification, enrichment or state of their own that these filters use. A person with no linked
-- company has no classifications, is "not enriched", has no state, and matches only the exclude side of
-- a filter (an include never matches them).
--
-- Payload keys (same names and meaning as the companies side, all optional):
--   classification: [{field, include:[...], exclude:[...], minConfidence}]   company_classifications of the company
--   state:          {include:[...], exclude:[...]}   normalize_state(companies.state)
--   blockClient:    "<client uuid>"  hide people blocked for that client: their own domain or their company's
--                   domain is blocked, their email address is blocked, or their phone is blocked
--   enriched:       "yes" | "no"                companies.enriched ("no" includes people without a company)
--   enrichedFrom / enrichedTo: "YYYY-MM-DD"     companies.enriched_at, UTC, inclusive
--   pipelineVersion: ["ecom-v1.2", ...]         companies.pipeline_version
--
-- Patched in place with CREATE OR REPLACE, one predicate block each, inserted right after the open-tags
-- predicate (the same one-anchor patch as classification-filters.sql; reads the live function body, so it
-- cannot drift, and is a no-op when already applied):
--   people_matching_virtual_filters   the list, the export, push selection and every id-set caller
--   person_push_status_counts         the pushed / not pushed counts beside the filters
-- NOT patched: person_filter_options (the facet counts of the existing filters do not narrow by the new
-- ones, same as companies). Classification facet counts for people come from the new
-- person_classification_facets, which counts people and narrows by every other active filter.
--
-- Rollback: see the bottom of this file.

CREATE OR REPLACE FUNCTION public.person_classification_facets(filters jsonb DEFAULT '{}'::jsonb, p_all boolean DEFAULT false)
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
  IF NOT p_all THEN
    v_all := ARRAY(SELECT id FROM people_matching_virtual_filters(filters));
  END IF;
  FOR f IN SELECT key FROM classification_fields WHERE active LOOP
    IF p_all THEN
      SELECT coalesce(jsonb_agg(jsonb_build_object('id', value, 'count', n) ORDER BY n DESC), '[]'::jsonb) INTO arr
      FROM (SELECT cc.value, count(*) AS n
            FROM company_classifications cc JOIN people p ON p.company_id = cc.company_id
            WHERE cc.field_key = f.key GROUP BY cc.value) s;
    ELSE
      IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(filters->'classification', '[]'::jsonb)) x WHERE x->>'field' = f.key) THEN
        fx := jsonb_set(filters, '{classification}', coalesce((
                SELECT jsonb_agg(x) FROM jsonb_array_elements(coalesce(filters->'classification', '[]'::jsonb)) x
                WHERE x->>'field' <> f.key), '[]'::jsonb));
        v_ids := ARRAY(SELECT id FROM people_matching_virtual_filters(fx));
      ELSE
        v_ids := v_all;
      END IF;
      SELECT coalesce(jsonb_agg(jsonb_build_object('id', value, 'count', n) ORDER BY n DESC), '[]'::jsonb) INTO arr
      FROM (SELECT cc.value, count(*) AS n
            FROM unnest(v_ids) u(id)
            JOIN people p ON p.id = u.id
            JOIN company_classifications cc ON cc.company_id = p.company_id
            WHERE cc.field_key = f.key
            GROUP BY cc.value) s;
    END IF;
    res := res || jsonb_build_object(f.key, arr);
  END LOOP;
  RETURN res;
END;
$$;

REVOKE ALL ON FUNCTION public.person_classification_facets(jsonb, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.person_classification_facets(jsonb, boolean) TO service_role;

DO $patch$
DECLARE
  v_extra constant text := $x$
      AND (COALESCE(jsonb_array_length(filters->'classification'), 0) = 0 OR (
            (NOT EXISTS (SELECT 1 FROM jsonb_array_elements(filters->'classification') x WHERE jsonb_array_length(COALESCE(x->'include', '[]'::jsonb)) > 0)
              OR p.company_id IN (SELECT classification_include_ids(filters)))
            AND (p.company_id IS NULL OR NOT (p.company_id IN (SELECT classification_exclude_ids(filters))))))
      AND (filters->>'blockClient' IS NULL OR (
            (p.domain IS NULL OR NOT (p.domain IN (SELECT b.domain FROM client_blocklist b
                                                   WHERE b.client_id = safe_uuid(filters->>'blockClient') AND b.domain IS NOT NULL)))
            AND (p.company_id IS NULL OR NOT (p.company_id IN (SELECT c2.id FROM client_blocklist b JOIN companies c2 ON c2.domain = b.domain
                                                   WHERE b.client_id = safe_uuid(filters->>'blockClient'))))
            AND (p.email IS NULL OR NOT (lower(p.email) IN (SELECT lower(b.email) FROM client_blocklist b
                                                   WHERE b.client_id = safe_uuid(filters->>'blockClient') AND b.email IS NOT NULL)))
            AND (NOT EXISTS (SELECT 1 FROM client_blocklist b WHERE b.client_id = safe_uuid(filters->>'blockClient') AND b.phone IS NOT NULL)
                 OR normalize_phone(p.phone) IS NULL
                 OR NOT (normalize_phone(p.phone) IN (SELECT b.phone FROM client_blocklist b
                                                   WHERE b.client_id = safe_uuid(filters->>'blockClient') AND b.phone IS NOT NULL)))))
      AND (COALESCE(jsonb_array_length(filters#>'{state,include}'), 0) = 0
            OR p.company_id IN (SELECT s.id FROM companies s
                                WHERE normalize_state(s.state) = ANY (ARRAY(SELECT jsonb_array_elements_text(filters#>'{state,include}')))))
      AND (COALESCE(jsonb_array_length(filters#>'{state,exclude}'), 0) = 0 OR p.company_id IS NULL
            OR NOT (p.company_id IN (SELECT s.id FROM companies s
                                     WHERE normalize_state(s.state) = ANY (ARRAY(SELECT jsonb_array_elements_text(filters#>'{state,exclude}'))))))
      AND (COALESCE(filters->>'enriched', '') <> 'no' OR p.company_id IS NULL
            OR NOT (p.company_id IN (SELECT e.id FROM companies e WHERE e.enriched)))
      AND ((COALESCE(filters->>'enriched', '') <> 'yes' AND NULLIF(filters->>'enrichedFrom', '') IS NULL
              AND NULLIF(filters->>'enrichedTo', '') IS NULL AND COALESCE(jsonb_array_length(filters->'pipelineVersion'), 0) = 0)
            OR p.company_id IN (SELECT e.id FROM companies e
                WHERE (COALESCE(filters->>'enriched', '') <> 'yes' OR e.enriched)
                  AND (NULLIF(filters->>'enrichedFrom', '') IS NULL OR e.enriched_at >= (filters->>'enrichedFrom')::date)
                  AND (NULLIF(filters->>'enrichedTo', '') IS NULL OR e.enriched_at < ((filters->>'enrichedTo')::date + 1))
                  AND (COALESCE(jsonb_array_length(filters->'pipelineVersion'), 0) = 0
                       OR e.pipeline_version IN (SELECT jsonb_array_elements_text(filters->'pipelineVersion')))))$x$;
  v_anchor constant text := 'AND (cardinality(pr.opentags_inc) = 0 OR (p.open_tags IS NOT NULL AND p.open_tags && pr.opentags_inc))';
  v_def text;
  fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY['public.people_matching_virtual_filters', 'public.person_push_status_counts'] LOOP
    v_def := pg_get_functiondef(fn::regproc);
    IF position('classification_include_ids' IN v_def) = 0 THEN
      IF (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 THEN
        RAISE EXCEPTION '%: anchor not found exactly once', fn;
      END IF;
      EXECUTE replace(v_def, v_anchor, v_anchor || v_extra);
    END IF;
  END LOOP;
END
$patch$;

-- ---------------------------------------------------------------------------
-- Rollback. Restore the two patched functions from their pre-patch bodies (lib/data/virtual-columns.sql,
-- lib/data/push-status-counts.sql and lib/data/ticket-25-esp-filter.sql hold the last versions), then:
--   DROP FUNCTION IF EXISTS public.person_classification_facets(jsonb, boolean);
