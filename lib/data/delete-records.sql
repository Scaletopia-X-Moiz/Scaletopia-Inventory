-- Delete companies and people from the UI (admin / dev only), with a backup.
--
-- Additive: two backup tables and four functions. Nothing existing is altered.
-- Apply by hand in the Supabase SQL editor (or MCP execute_sql). Rollback section at the bottom.
--
-- What a delete does (see docs/features/delete-records.md):
--   * Every row is copied to deleted_companies / deleted_people first (full row as json, who, when, plus the
--     rows that would otherwise vanish with it: classifications, page text, ghl messages, push ledger).
--   * Deleting a company also deletes its people (people.company_id is the only link; the FK already cascades).
--     Their copies go to deleted_people with the same batch_id.
--   * platform_pushes rows for the deleted records are removed (the table requires exactly one of person_id /
--     company_id, so the reference cannot be nulled). Copies are kept in the backup "related" json.
--   * push_job_records keep their row (outcome counts stay right) but person_id / company_id are set to null.
--   * client_blocklist rows survive: the FK already sets company_id to null and the domain key still blocks.
--   * One call is capped at 1000 ids. p_dry_run = true only counts, writes nothing.

CREATE TABLE IF NOT EXISTS public.deleted_companies (
  id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  batch_id         uuid        NOT NULL,
  company_id       uuid        NOT NULL,
  deleted_at       timestamptz NOT NULL DEFAULT now(),
  deleted_by       uuid,
  deleted_by_email text,
  row_data         jsonb       NOT NULL,
  related          jsonb       NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX IF NOT EXISTS deleted_companies_batch_idx ON public.deleted_companies (batch_id);
CREATE INDEX IF NOT EXISTS deleted_companies_company_idx ON public.deleted_companies (company_id);

CREATE TABLE IF NOT EXISTS public.deleted_people (
  id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  batch_id         uuid        NOT NULL,
  person_id        uuid        NOT NULL,
  company_id       uuid,
  deleted_at       timestamptz NOT NULL DEFAULT now(),
  deleted_by       uuid,
  deleted_by_email text,
  row_data         jsonb       NOT NULL,
  related          jsonb       NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX IF NOT EXISTS deleted_people_batch_idx ON public.deleted_people (batch_id);
CREATE INDEX IF NOT EXISTS deleted_people_person_idx ON public.deleted_people (person_id);

ALTER TABLE public.deleted_companies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.deleted_people ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.deleted_companies, public.deleted_people FROM PUBLIC, anon, authenticated;

-- Shared worker: p_company_ids and p_person_ids are the full sets to remove (people already expanded).
CREATE OR REPLACE FUNCTION public._delete_records(
  p_company_ids uuid[],
  p_person_ids  uuid[],
  p_user        uuid,
  p_email       text,
  p_dry_run     boolean
) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_batch uuid := gen_random_uuid();
  v_pushes int;
  v_jobrecs int;
  v_msgs int;
BEGIN
  SELECT count(*) INTO v_pushes FROM platform_pushes
   WHERE company_id = ANY(p_company_ids) OR person_id = ANY(p_person_ids);
  SELECT count(*) INTO v_jobrecs FROM push_job_records
   WHERE company_id = ANY(p_company_ids) OR person_id = ANY(p_person_ids);
  SELECT count(*) INTO v_msgs FROM ghl_messages WHERE person_id = ANY(p_person_ids);

  IF p_dry_run THEN
    RETURN jsonb_build_object('dry_run', true, 'companies', cardinality(p_company_ids),
      'people', cardinality(p_person_ids), 'push_records', v_pushes, 'push_job_records', v_jobrecs,
      'ghl_messages', v_msgs);
  END IF;

  INSERT INTO deleted_companies (batch_id, company_id, deleted_by, deleted_by_email, row_data, related)
  SELECT v_batch, c.id, p_user, p_email, to_jsonb(c),
    jsonb_build_object(
      'classifications', coalesce((SELECT jsonb_agg(to_jsonb(cc)) FROM company_classifications cc WHERE cc.company_id = c.id), '[]'::jsonb),
      'page_text', (SELECT to_jsonb(pt) FROM company_page_text pt WHERE pt.company_id = c.id),
      'platform_pushes', coalesce((SELECT jsonb_agg(to_jsonb(pp)) FROM platform_pushes pp WHERE pp.company_id = c.id), '[]'::jsonb),
      'push_job_records', coalesce((SELECT jsonb_agg(to_jsonb(pj)) FROM push_job_records pj WHERE pj.company_id = c.id), '[]'::jsonb),
      'client_blocklist_ids', coalesce((SELECT jsonb_agg(b.id) FROM client_blocklist b WHERE b.company_id = c.id), '[]'::jsonb))
  FROM companies c WHERE c.id = ANY(p_company_ids);

  INSERT INTO deleted_people (batch_id, person_id, company_id, deleted_by, deleted_by_email, row_data, related)
  SELECT v_batch, p.id, p.company_id, p_user, p_email, to_jsonb(p),
    jsonb_build_object(
      'ghl_messages', coalesce((SELECT jsonb_agg(to_jsonb(m)) FROM ghl_messages m WHERE m.person_id = p.id), '[]'::jsonb),
      'platform_pushes', coalesce((SELECT jsonb_agg(to_jsonb(pp)) FROM platform_pushes pp WHERE pp.person_id = p.id), '[]'::jsonb),
      'push_job_records', coalesce((SELECT jsonb_agg(to_jsonb(pj)) FROM push_job_records pj WHERE pj.person_id = p.id), '[]'::jsonb))
  FROM people p WHERE p.id = ANY(p_person_ids);

  DELETE FROM platform_pushes WHERE company_id = ANY(p_company_ids) OR person_id = ANY(p_person_ids);
  UPDATE push_job_records SET company_id = NULL WHERE company_id = ANY(p_company_ids);
  UPDATE push_job_records SET person_id = NULL WHERE person_id = ANY(p_person_ids);
  DELETE FROM people WHERE id = ANY(p_person_ids);
  DELETE FROM companies WHERE id = ANY(p_company_ids);

  RETURN jsonb_build_object('dry_run', false, 'batch_id', v_batch, 'companies', cardinality(p_company_ids),
    'people', cardinality(p_person_ids), 'push_records', v_pushes, 'push_job_records', v_jobrecs,
    'ghl_messages', v_msgs);
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_companies(
  p_ids uuid[], p_user uuid DEFAULT NULL, p_email text DEFAULT NULL, p_dry_run boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_companies uuid[];
  v_people uuid[];
BEGIN
  IF p_ids IS NULL OR cardinality(p_ids) = 0 THEN RAISE EXCEPTION 'delete_companies: no ids'; END IF;
  IF cardinality(p_ids) > 1000 THEN RAISE EXCEPTION 'delete_companies: at most 1000 ids per call'; END IF;
  SELECT coalesce(array_agg(id), '{}') INTO v_companies FROM companies WHERE id = ANY(p_ids);
  SELECT coalesce(array_agg(id), '{}') INTO v_people FROM people WHERE company_id = ANY(v_companies);
  RETURN _delete_records(v_companies, v_people, p_user, p_email, p_dry_run);
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_people(
  p_ids uuid[], p_user uuid DEFAULT NULL, p_email text DEFAULT NULL, p_dry_run boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_people uuid[];
BEGIN
  IF p_ids IS NULL OR cardinality(p_ids) = 0 THEN RAISE EXCEPTION 'delete_people: no ids'; END IF;
  IF cardinality(p_ids) > 1000 THEN RAISE EXCEPTION 'delete_people: at most 1000 ids per call'; END IF;
  SELECT coalesce(array_agg(id), '{}') INTO v_people FROM people WHERE id = ANY(p_ids);
  RETURN _delete_records('{}'::uuid[], v_people, p_user, p_email, p_dry_run);
END;
$$;

-- Undo one delete batch (companies, people, classifications, page text, ghl messages, push ledger).
-- push_job_records references that were nulled are not re-linked (the job counts stay as they were).
CREATE OR REPLACE FUNCTION public.restore_deleted_batch(p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  n_c int;
  n_p int;
BEGIN
  INSERT INTO companies SELECT (jsonb_populate_record(NULL::companies, row_data)).* FROM deleted_companies WHERE batch_id = p_batch;
  GET DIAGNOSTICS n_c = ROW_COUNT;
  INSERT INTO people SELECT (jsonb_populate_record(NULL::people, row_data)).* FROM deleted_people WHERE batch_id = p_batch;
  GET DIAGNOSTICS n_p = ROW_COUNT;
  INSERT INTO company_classifications
    SELECT (jsonb_populate_record(NULL::company_classifications, e)).* FROM deleted_companies d, jsonb_array_elements(d.related->'classifications') e WHERE d.batch_id = p_batch;
  INSERT INTO company_page_text
    SELECT (jsonb_populate_record(NULL::company_page_text, d.related->'page_text')).* FROM deleted_companies d WHERE d.batch_id = p_batch AND jsonb_typeof(d.related->'page_text') = 'object';
  INSERT INTO ghl_messages
    SELECT (jsonb_populate_record(NULL::ghl_messages, e)).* FROM deleted_people d, jsonb_array_elements(d.related->'ghl_messages') e WHERE d.batch_id = p_batch;
  INSERT INTO platform_pushes
    SELECT (jsonb_populate_record(NULL::platform_pushes, e)).* FROM deleted_companies d, jsonb_array_elements(d.related->'platform_pushes') e WHERE d.batch_id = p_batch;
  INSERT INTO platform_pushes
    SELECT (jsonb_populate_record(NULL::platform_pushes, e)).* FROM deleted_people d, jsonb_array_elements(d.related->'platform_pushes') e WHERE d.batch_id = p_batch;
  UPDATE client_blocklist b SET company_id = d.company_id
    FROM deleted_companies d, jsonb_array_elements_text(d.related->'client_blocklist_ids') x
   WHERE d.batch_id = p_batch AND b.id = x::uuid;
  RETURN jsonb_build_object('companies', n_c, 'people', n_p);
END;
$$;

REVOKE ALL ON FUNCTION public._delete_records(uuid[], uuid[], uuid, text, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_companies(uuid[], uuid, text, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_people(uuid[], uuid, text, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.restore_deleted_batch(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._delete_records(uuid[], uuid[], uuid, text, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_companies(uuid[], uuid, text, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_people(uuid[], uuid, text, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.restore_deleted_batch(uuid) TO service_role;

-- ROLLBACK (drops the feature; backup rows are lost, export them first if you need them):
--   DROP FUNCTION IF EXISTS public.restore_deleted_batch(uuid);
--   DROP FUNCTION IF EXISTS public.delete_people(uuid[], uuid, text, boolean);
--   DROP FUNCTION IF EXISTS public.delete_companies(uuid[], uuid, text, boolean);
--   DROP FUNCTION IF EXISTS public._delete_records(uuid[], uuid[], uuid, text, boolean);
--   DROP TABLE IF EXISTS public.deleted_people;
--   DROP TABLE IF EXISTS public.deleted_companies;
