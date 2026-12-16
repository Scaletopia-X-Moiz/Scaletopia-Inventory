-- Legacy niche back-fill (17 Dec 2026, Saqlain's answer to Q5: copy the 33 old niche names into the
-- new niche tags as a starting point; the niche tagger's result overrides them).
--
-- What it does:
--   1. Adds four niche values the registry lacked (active): home_services, manufacturing, saas,
--      pain_management_clinics. Nothing is dropped: every real old name gets a tag.
--   2. Copies companies.niche ("List niche") into company_classifications (field niche) through the
--      mapping below, one tag per company, with source = 'legacy_niche', confidence 0.5 and
--      classified_at = now(). companies.niche itself is NOT touched.
--   3. Skips junk and test values (test_data, __test-*) and companies that are enriched or already
--      have any niche tag (so Himanshi's ecom-v1.2 rows and any tagged company are never touched).
--
-- Legacy tags are second-class by design (see lib/data/answers-clay-functions.sql):
--   * clay_save_classification replaces them when the tagger writes niche tags (it deletes every row
--     of the field before inserting);
--   * they do NOT count toward "done" (clay_missing_fields ignores source = 'legacy_niche'), so
--     clay_lookup_company.missing still lists niche for a company that only has legacy tags;
--   * the Niche classification filter matches them (same table), which is the point of the copy.
--
-- Idempotent: ON CONFLICT DO NOTHING and the "no niche tag yet" guard make a re-run a no-op.
-- Apply the registry block (part 1) once, then part 2 in id-range chunks on a large table: the
-- production run used 16 ranges (one per leading hex digit of id, e.g. '00000000-0000-0000-0000-000000000000'
-- to '0fffffff-ffff-ffff-ffff-ffffffffffff'), each well under the statement timeout. The defaults
-- below cover the whole table in one statement.
--
-- Rollback: see the bottom of this file.

-- ---------------------------------------------------------------------------
-- Part 1: registry additions
INSERT INTO public.classification_values (field_key, value, label, parent_value, industry, tag, definition, sort) VALUES
  ('niche','home_services','Home services (general)','home_trade','services','local','General home services where no single trade fits (old list name "Home Services").',150),
  ('niche','manufacturing','Manufacturing',NULL,NULL,NULL,'Manufacturing firms (old list name "Manufacturing Firms").',160),
  ('niche','saas','SaaS',NULL,'saas',NULL,'Software as a service companies (old list name "SaaS").',170),
  ('niche','pain_management_clinics','Pain management & accident clinics','healthcare','services','local','Pain management and accident injury clinics (old list name "Pain Management and Accidental Clinics").',180)
ON CONFLICT (field_key, value) DO NOTHING;

-- ---------------------------------------------------------------------------
-- Part 2: back-fill. Mapping: old companies.niche text -> registry niche value (slug).
INSERT INTO public.company_classifications (company_id, field_key, value, confidence, classified_at, source, pipeline_version)
SELECT c.id, 'niche', m.new_value, 0.5, now(), 'legacy_niche', NULL
FROM public.companies c
JOIN (VALUES
  ('Food & Drinks',                          'food_beverage_grocery'),
  ('Fashion & Apparel',                      'fashion_apparel_footwear'),
  ('Home & Garden',                          'home_furniture_kitchen_decor'),
  ('Health & Wellness',                      'health_wellness_supplements'),
  ('Home Services',                          'home_services'),
  ('Personal Injury',                        'legal'),
  ('CPA & Accounting Firms',                 'accounting_tax'),
  ('Therapy & Counselling',                  'therapy_counseling'),
  ('Beauty & Skincare',                      'beauty_cosmetics_grooming'),
  ('Manufacturing Firms',                    'manufacturing'),
  ('Commercial Cleaning',                    'cleaning'),
  ('SaaS',                                   'saas'),
  ('Criminal Defense Law Firms',             'legal'),
  ('HVAC',                                   'hvac'),
  ('Home Renovation/Remodelling',            'remodeling_home_improvement'),
  ('Pets & Animals',                         'pets_supplies'),
  ('Business & Estate Law Firms',            'legal'),
  ('Family Law',                             'legal'),
  ('Baby & Parenting',                       'baby_maternity_kids_toys'),
  ('Cyber Security',                         'cybersecurity'),
  ('Plumbing',                               'plumbing'),
  ('Marketing & Advertising',                'marketing_agencies'),
  ('Painters',                               'painting'),
  ('Toys & Games',                           'baby_maternity_kids_toys'),
  ('Roofing',                                'roofing'),
  ('Pain Management and Accidental Clinics', 'pain_management_clinics')
) AS m(old_niche, new_value) ON m.old_niche = c.niche
WHERE c.id >= '00000000-0000-0000-0000-000000000000'   -- chunk lower bound
  AND c.id <= 'ffffffff-ffff-ffff-ffff-ffffffffffff'   -- chunk upper bound
  AND NOT c.enriched
  AND NOT EXISTS (SELECT 1 FROM public.company_classifications cc WHERE cc.company_id = c.id AND cc.field_key = 'niche')
ON CONFLICT (company_id, field_key, value) DO NOTHING;
-- Not mapped on purpose: test_data (4,500 rows) and __test-* (29 rows) are test junk.

-- ---------------------------------------------------------------------------
-- Rollback (removes only what this file added; leaves tagger-written niche tags alone):
--   DELETE FROM public.company_classifications WHERE field_key = 'niche' AND source = 'legacy_niche';
--   DELETE FROM public.classification_values WHERE field_key = 'niche'
--     AND value IN ('home_services','manufacturing','saas','pain_management_clinics');
