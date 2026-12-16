-- Enriched / Enriched at / Pipeline version filters for the Companies list (17 Dec 2026, so the
-- Clay pipeline's saved companies can be found in the UI). ADDITIVE: one partial index, one helper
-- function, and the same one-anchor patch as classification-filters.sql on the two functions it
-- already patched (companies_matching_virtual_filters, company_push_status_counts). No-op when
-- already applied. Apply AFTER classification-filters.sql.
--
-- Payload keys (all optional):
--   enriched:        "yes" | "no"        companies.enriched
--   enrichedFrom:    "YYYY-MM-DD"        enriched_at on or after that day (UTC)
--   enrichedTo:      "YYYY-MM-DD"        enriched_at up to and including that day (UTC)
--   pipelineVersion: ["ecom-v1.2", ...]  companies.pipeline_version in the list
--
-- Rollback: restore the two functions from their pre-patch bodies (lib/data/open-tags.sql plus the
-- block in lib/data/classification-filters.sql), then:
--   DROP FUNCTION IF EXISTS public.company_pipeline_versions();
--   DROP INDEX IF EXISTS public.idx_companies_enriched_at;

CREATE INDEX IF NOT EXISTS idx_companies_enriched_at ON public.companies (enriched_at) WHERE enriched;

CREATE OR REPLACE FUNCTION public.company_pipeline_versions() RETURNS jsonb
LANGUAGE sql STABLE
AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', pipeline_version, 'count', n) ORDER BY n DESC), '[]'::jsonb)
  FROM (SELECT pipeline_version, count(*) AS n FROM public.companies
        WHERE pipeline_version IS NOT NULL GROUP BY pipeline_version) s
$$;
REVOKE ALL ON FUNCTION public.company_pipeline_versions() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.company_pipeline_versions() TO service_role;

DO $patch$
DECLARE
  v_extra constant text := $x$
      AND (COALESCE(filters->>'enriched', '') NOT IN ('yes', 'no')
            OR (filters->>'enriched' = 'yes' AND c.enriched) OR (filters->>'enriched' = 'no' AND NOT c.enriched))
      AND (NULLIF(filters->>'enrichedFrom', '') IS NULL OR c.enriched_at >= (filters->>'enrichedFrom')::date)
      AND (NULLIF(filters->>'enrichedTo', '') IS NULL OR c.enriched_at < ((filters->>'enrichedTo')::date + 1))
      AND (COALESCE(jsonb_array_length(filters->'pipelineVersion'), 0) = 0
            OR c.pipeline_version IN (SELECT jsonb_array_elements_text(filters->'pipelineVersion')))$x$;
  v_anchor constant text := 'AND NOT (c.id IN (SELECT classification_exclude_ids(filters)))))';
  v_def text;
  fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY['public.companies_matching_virtual_filters', 'public.company_push_status_counts'] LOOP
    v_def := pg_get_functiondef(fn::regproc);
    IF position('enrichedFrom' IN v_def) = 0 THEN
      IF (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 THEN
        RAISE EXCEPTION '%: anchor not found exactly once (apply classification-filters.sql first)', fn;
      END IF;
      EXECUTE replace(v_def, v_anchor, v_anchor || v_extra);
    END IF;
  END LOOP;
END
$patch$;
