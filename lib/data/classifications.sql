-- Classification store + page text store (Saqlain Phase 1, plan section 4 steps 1.1 and 1.2,
-- docs/plans/2026-12-16-saqlain-phase1-plan.md). ADDITIVE ONLY: four new tables, seed rows.
-- ADR: docs/adr/0007-classification-store.md
--
-- Storage choice: one long table (company_classifications) plus a registry of allowed fields and
-- values. A new industry adds registry rows, not columns. Every row carries its own confidence and
-- classified_at, and multi fields (niche, sub_niche) hold several rows per company.
--
-- Naming: nothing here is called `niches` (that table belongs to the other system). The field key
-- `industry` lives in this table and does not clash with companies.industry (the provider's text);
-- the UI calls the old filter "Source industry" and the new one "Industry".
--
-- Rules that depend on open questions live in ONE place each:
--   Q1 "done" = a company has every field with required_for_done = true for its industry
--      -> classification_fields.required_for_done (default: only `qualification`).
--   Q2 replace vs keep on re-run -> lib/clay/rules.ts (REPLACE_ON_RERUN) and the p_mode argument
--      of clay_save_classification (lib/data/clay-classifications.sql).
--   Q3 Not a Fit handling -> lib/clay/rules.ts (QUALIFICATION_INDUSTRY_RULE).
--
-- RLS is ON with no policies on all four tables: only the service role (the app) can read or
-- write them. (This does not touch RLS on any existing table.)
--
-- Rollback: see the bottom of this file.

CREATE TABLE IF NOT EXISTS public.classification_fields (
  key                text PRIMARY KEY,
  label              text NOT NULL,
  industry           text,                         -- null = all industries; 'ecommerce' etc.
  multi              boolean NOT NULL DEFAULT false,
  required_for_done  boolean NOT NULL DEFAULT false,
  sort               int NOT NULL DEFAULT 0,
  active             boolean NOT NULL DEFAULT true
);

CREATE TABLE IF NOT EXISTS public.classification_values (
  field_key     text NOT NULL REFERENCES public.classification_fields(key) ON DELETE CASCADE,
  value         text NOT NULL,                     -- stored slug, e.g. d2c
  label         text NOT NULL,                     -- shown, e.g. D2C
  parent_value  text,                              -- sub-niche -> niche; services niche -> category
  industry      text,                              -- which industry this value belongs to
  tag           text,                              -- descriptive tag (services: local / non-local)
  aliases       text[] NOT NULL DEFAULT '{}',      -- other spellings Clay may send (lowercase)
  definition    text,
  sort          int NOT NULL DEFAULT 0,
  PRIMARY KEY (field_key, value)
);

CREATE TABLE IF NOT EXISTS public.company_classifications (
  company_id        uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  field_key         text NOT NULL,
  value             text NOT NULL,
  confidence        numeric(4,3),
  classified_at     timestamptz NOT NULL DEFAULT now(),
  source            text,
  pipeline_version  text,
  PRIMARY KEY (company_id, field_key, value),
  FOREIGN KEY (field_key, value) REFERENCES public.classification_values(field_key, value)
);
CREATE INDEX IF NOT EXISTS idx_company_classifications_field_value
  ON public.company_classifications (field_key, value, company_id);

CREATE TABLE IF NOT EXISTS public.company_page_text (
  company_id    uuid PRIMARY KEY REFERENCES public.companies(id) ON DELETE CASCADE,
  page_text     text,
  scraped_at    timestamptz NOT NULL DEFAULT now(),
  scraped_urls  text[],
  scraper       text,                              -- jina, spider
  chars         int
);

ALTER TABLE public.classification_fields   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.classification_values   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.company_classifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.company_page_text       ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------
-- Seed: fields
INSERT INTO public.classification_fields (key, label, industry, multi, required_for_done, sort) VALUES
  ('industry',      'Industry',       NULL,        false, false, 10),
  ('qualification', 'Qualification',  NULL,        false, true,  20),
  ('offering_model','Offering Model', 'ecommerce', false, false, 30),
  ('buyer_model',   'Buyer Model',    'ecommerce', false, false, 40),
  ('ownership',     'Ownership',      'ecommerce', false, false, 50),
  ('sales_channel', 'Sales channel',  'ecommerce', false, false, 60),
  ('revenue_model', 'Revenue model',  'ecommerce', false, false, 70),
  ('category',      'Category',       'services',  false, false, 80),
  ('niche',         'Niche',          NULL,        true,  false, 90),
  ('sub_niche',     'Sub-niche',      NULL,        true,  false, 100)
ON CONFLICT (key) DO NOTHING;

-- Seed: single-choice values (exact choices from Saqlain's e-commerce spec)
INSERT INTO public.classification_values (field_key, value, label, industry, sort) VALUES
  ('industry','ecommerce','E-commerce',NULL,1), ('industry','services','Services',NULL,2), ('industry','saas','SaaS',NULL,3),
  ('qualification','qualified','Qualified',NULL,1), ('qualification','needs_review','Needs review',NULL,2),
  ('qualification','not_qualified','Not a Fit',NULL,3),
  ('offering_model','product_service','Product + Service','ecommerce',1), ('offering_model','product_only','Product only','ecommerce',2),
  ('buyer_model','d2c','D2C','ecommerce',1), ('buyer_model','b2b','B2B','ecommerce',2), ('buyer_model','both','Both','ecommerce',3),
  ('ownership','own_brand','Own-brand','ecommerce',1),
  ('ownership','multi_brand_reseller','Multi-brand reseller / retailer','ecommerce',2),
  ('ownership','distributor','Distributor / wholesaler','ecommerce',3),
  ('sales_channel','own_site_only','Own-site only','ecommerce',1),
  ('sales_channel','marketplace_only','Amazon / marketplace only','ecommerce',2),
  ('sales_channel','retail_only','Retail only','ecommerce',3),
  ('sales_channel','multi_channel','Multi-channel','ecommerce',4),
  ('revenue_model','subscription','Subscription / replenishment','ecommerce',1),
  ('revenue_model','one_time','One-time purchase','ecommerce',2)
ON CONFLICT (field_key, value) DO NOTHING;

-- Himanshi's 21 e-commerce niches (decided 16 Dec 2026). Definitions: Saqlain's locked wording
-- where the niche maps to one of his names, else a short description from her name.
INSERT INTO public.classification_values (field_key, value, label, industry, definition, sort) VALUES
  ('niche','fashion_apparel_footwear','Fashion, Apparel & Footwear','ecommerce','Clothing and footwear. Accessories live under Jewelry, Watches & Accessories.',1),
  ('niche','beauty_cosmetics_grooming','Beauty, Cosmetics & Personal Grooming','ecommerce','Cosmetics, skincare, haircare, grooming.',2),
  ('niche','health_wellness_supplements','Health, Wellness & Supplements','ecommerce','Supplements, vitamins, nutrition. Overlaps Food, Beverage & Specialty Grocery; multi-tag.',3),
  ('niche','home_furniture_kitchen_decor','Home, Furniture, Kitchen & Décor','ecommerce','Furniture, kitchen, décor, household.',4),
  ('niche','food_beverage_grocery','Food, Beverage & Specialty Grocery','ecommerce','Packaged food and drink; functional food may also tag here.',5),
  ('niche','electronics_tech_gaming','Consumer Electronics, Tech Accessories & Gaming','ecommerce','Consumer electronics, tech accessories, gaming hardware and gear. Not video-game software.',6),
  ('niche','sports_fitness_outdoors','Sports, Fitness, Outdoors & Recreation','ecommerce','Sport, fitness, outdoor gear and equipment. Khizar wants this narrowed to Sports Equipment; name to be confirmed.',7),
  ('niche','baby_maternity_kids_toys','Baby, Maternity, Kids, Toys & Hobbies','ecommerce','Baby gear, maternity, kids products, toys, hobbies.',8),
  ('niche','pets_supplies','Pets & Pet Supplies','ecommerce','Pet products, food, treats.',9),
  ('niche','jewelry_watches_accessories','Jewelry, Watches & Accessories','ecommerce','Jewelry, watches, and fashion accessories (bags, belts, scarves, hats, sunglasses).',10),
  ('niche','automotive_powersports','Automotive & Powersports','ecommerce','Car and truck parts, accessories, powersports.',11),
  ('niche','tools_hardware_industrial','Tools, Hardware & Industrial','ecommerce','Tools and hardware.',12),
  ('niche','musical_instruments_pro_audio','Musical Instruments & Pro Audio','ecommerce','Instruments, pro audio.',13),
  ('niche','collectibles_trading','Collectibles & Trading','ecommerce','Collectibles and trading goods. Dropped from Saqlain''s 4 Dec list; kept here per the 16 Dec decision.',14),
  ('niche','office_stationery','Office & Stationery','ecommerce','Stationery, office supplies.',15),
  ('niche','books_media','Books & Media','ecommerce','Books, media.',16),
  ('niche','party_seasonal_occasion','Party, Seasonal & Occasion','ecommerce','Party supplies, holiday and seasonal décor, occasion and gift goods.',17),
  ('niche','adult_intimate','Adult & Intimate (age-gated)','ecommerce','Adult products.',18),
  ('niche','religious_cultural_metaphysical','Religious, Cultural & Metaphysical','ecommerce','Never targeted; kept here per the 16 Dec decision.',19),
  ('niche','travel_luggage','Travel & Luggage','ecommerce','Luggage, travel goods.',20),
  ('niche','creator_pod_digital','Creator, Print-on-Demand & Digital Products','ecommerce','Custom-printed merch, ebooks, templates, presets, courses, digital downloads.',21)
ON CONFLICT (field_key, value) DO NOTHING;

-- Services (Saqlain's locked map, 4 Dec): category -> niche -> sub-niche. tag = local / non-local.
INSERT INTO public.classification_values (field_key, value, label, industry, sort) VALUES
  ('category','home_trade','Home & trade services','services',1),
  ('category','professional','Professional services','services',2),
  ('category','healthcare','Healthcare providers','services',3),
  ('category','tech_services','Tech services','services',4)
ON CONFLICT (field_key, value) DO NOTHING;

INSERT INTO public.classification_values (field_key, value, label, parent_value, industry, tag, sort) VALUES
  ('niche','roofing','Roofing','home_trade','services','local',101),
  ('niche','plumbing','Plumbing','home_trade','services','local',102),
  ('niche','painting','Painting','home_trade','services','local',103),
  ('niche','remodeling_home_improvement','Remodeling & home improvement','home_trade','services','local',104),
  ('niche','cleaning','Cleaning','home_trade','services','local',105),
  ('niche','hvac','HVAC','home_trade','services','local',106),
  ('niche','electrical','Electrical','home_trade','services','local',107),
  ('niche','flooring','Flooring','home_trade','services','local',108),
  ('niche','pest_control','Pest control','home_trade','services','local',109),
  ('niche','legal','Legal','professional','services','local',110),
  ('niche','accounting_tax','Accounting & tax','professional','services','non-local',111),
  ('niche','wealth_financial_advisory','Wealth & financial advisory','professional','services','non-local',112),
  ('niche','marketing_agencies','Marketing agencies','professional','services','non-local',113),
  ('niche','consulting','Consulting','professional','services','non-local',114),
  ('niche','insurance_agencies_brokers','Insurance agencies / brokers','professional','services','non-local',115),
  ('niche','dental','Dental','healthcare','services','local',116),
  ('niche','therapy_counseling','Therapy & counseling','healthcare','services','local',117),
  ('niche','hospitals','Hospitals','healthcare','services','local',118),
  ('niche','weight_loss_clinics','Weight-loss clinics','healthcare','services','local',119),
  ('niche','physiotherapy','Physiotherapy','healthcare','services','local',120),
  ('niche','med_spa_aesthetics','Med spa / aesthetics','healthcare','services','local',121),
  ('niche','veterinary','Veterinary','healthcare','services','local',122),
  ('niche','ai_agencies','AI agencies','tech_services','services','non-local',123),
  ('niche','development_shops','Development shops','tech_services','services','non-local',124),
  ('niche','it_support_msps','IT support / MSPs','tech_services','services','non-local',125),
  ('niche','cybersecurity','Cybersecurity','tech_services','services','non-local',126),
  ('niche','automation_agencies','Automation agencies','tech_services','services','non-local',127)
ON CONFLICT (field_key, value) DO NOTHING;

INSERT INTO public.classification_values (field_key, value, label, parent_value, industry, sort) VALUES
  ('sub_niche','legal_criminal_defense','Criminal defense','legal','services',1),
  ('sub_niche','legal_personal_injury','Personal injury','legal','services',2),
  ('sub_niche','legal_family','Family','legal','services',3),
  ('sub_niche','legal_estate_probate','Estate & probate','legal','services',4)
ON CONFLICT (field_key, value) DO NOTHING;

UPDATE public.classification_values SET aliases = ARRAY['borderline'] WHERE field_key = 'qualification' AND value = 'needs_review';
UPDATE public.classification_values SET aliases = ARRAY['not qualified','not a fit'] WHERE field_key = 'qualification' AND value = 'not_qualified';

-- ---------------------------------------------------------------------------
-- Rollback (run by hand if needed; drops only objects created here):
--   DROP TABLE IF EXISTS public.company_page_text;
--   DROP TABLE IF EXISTS public.company_classifications;
--   DROP TABLE IF EXISTS public.classification_values;
--   DROP TABLE IF EXISTS public.classification_fields;
