-- transform/02_core.sql
-- CORE: dims + fact desde stg.listings
-- Incluye FX (stg.fx_usd_ars_daily) con join as-of y control de "stale"

BEGIN;

CREATE SCHEMA IF NOT EXISTS core;

-- Parámetro simple: si el FX encontrado está a más de X días de snapshot_date, lo consideramos "stale"
-- (Lo dejamos amplio para que hoy calcule aunque tengamos solo 1 FX; luego lo bajamos a 7/30)
-- Postgres no tiene "constantes" fáciles: lo usamos inline con 365.
-- FX_MAX_AGE_DAYS = 365

-- =========================================================
-- 1) DIM: Hosts
-- =========================================================
CREATE TABLE IF NOT EXISTS core.dim_host (
  host_id   bigint PRIMARY KEY,
  host_name text,
  updated_at timestamptz DEFAULT now()
);

WITH src AS (
  SELECT DISTINCT ON (host_id)
    host_id,
    host_name
  FROM stg.listings
  WHERE host_id IS NOT NULL
  ORDER BY host_id, snapshot_date DESC, ingest_ts DESC
)
INSERT INTO core.dim_host (host_id, host_name)
SELECT host_id, host_name
FROM src
ON CONFLICT (host_id) DO UPDATE SET
  host_name  = EXCLUDED.host_name,
  updated_at = now();

-- =========================================================
-- 2) DIM: Neighbourhood
-- =========================================================
CREATE TABLE IF NOT EXISTS core.dim_neighbourhood (
  neighbourhood_group text NOT NULL,
  neighbourhood       text NOT NULL,
  updated_at          timestamptz DEFAULT now(),
  PRIMARY KEY (neighbourhood_group, neighbourhood)
);

INSERT INTO core.dim_neighbourhood (neighbourhood_group, neighbourhood)
SELECT DISTINCT
  neighbourhood_group,
  neighbourhood
FROM stg.listings
WHERE neighbourhood_group IS NOT NULL
  AND neighbourhood IS NOT NULL
ON CONFLICT (neighbourhood_group, neighbourhood) DO UPDATE SET
  updated_at = now();

-- =========================================================
-- 3) DIM: Room Type
-- =========================================================
CREATE TABLE IF NOT EXISTS core.dim_room_type (
  room_type  text PRIMARY KEY,
  updated_at timestamptz DEFAULT now()
);

INSERT INTO core.dim_room_type (room_type)
SELECT DISTINCT room_type
FROM stg.listings
WHERE room_type IS NOT NULL
ON CONFLICT (room_type) DO UPDATE SET
  updated_at = now();

-- =========================================================
-- 4) FACT: Listings Snapshot
-- =========================================================
CREATE TABLE IF NOT EXISTS core.fact_listings_snapshot (
  listing_id bigint NOT NULL,
  snapshot_date date NOT NULL,

  host_id bigint,
  neighbourhood_group text,
  neighbourhood text,
  room_type text,

  latitude  numeric(9,6),
  longitude numeric(9,6),

  price_usd numeric(12,2),

  fx_rate_date date,
  usd_ars_rate numeric(18,6),
  price_ars numeric(18,2),

  minimum_nights int,
  number_of_reviews int,
  last_review date,
  reviews_per_month numeric(12,2),
  calculated_host_listings_count int,
  availability_365 int,

  ingest_ts timestamptz,
  source_file text,
  load_id text,

  PRIMARY KEY (listing_id, snapshot_date),

  CONSTRAINT fk_fact_host
    FOREIGN KEY (host_id)
    REFERENCES core.dim_host(host_id),

  CONSTRAINT fk_fact_room_type
    FOREIGN KEY (room_type)
    REFERENCES core.dim_room_type(room_type),

  CONSTRAINT fk_fact_neighbourhood
    FOREIGN KEY (neighbourhood_group, neighbourhood)
    REFERENCES core.dim_neighbourhood(neighbourhood_group, neighbourhood)
);

CREATE INDEX IF NOT EXISTS ix_core_fact_snapshot_date ON core.fact_listings_snapshot(snapshot_date);
CREATE INDEX IF NOT EXISTS ix_core_fact_ngroup       ON core.fact_listings_snapshot(neighbourhood_group);
CREATE INDEX IF NOT EXISTS ix_core_fact_neigh        ON core.fact_listings_snapshot(neighbourhood);
CREATE INDEX IF NOT EXISTS ix_core_fact_room         ON core.fact_listings_snapshot(room_type);
CREATE INDEX IF NOT EXISTS ix_core_fact_host         ON core.fact_listings_snapshot(host_id);

-- =========================================================
-- 5) Upsert FACT (con FX as-of)
-- =========================================================
WITH src AS (
  SELECT
    s.listing_id,
    s.snapshot_date,
    s.host_id,
    s.neighbourhood_group,
    s.neighbourhood,
    s.room_type,
    s.latitude,
    s.longitude,
    s.price_usd,
    s.minimum_nights,
    s.number_of_reviews,
    s.last_review,
    s.reviews_per_month,
    s.calculated_host_listings_count,
    s.availability_365,
    s.ingest_ts,
    s.source_file,
    s.load_id,

    fx.rate_date AS fx_rate_date,
    CASE
      WHEN fx.rate_date IS NOT NULL
       AND (s.snapshot_date - fx.rate_date) <= 365
      THEN fx.usd_ars_bna_sell
    END AS usd_ars_rate,

    CASE
      WHEN s.price_usd IS NOT NULL
       AND fx.rate_date IS NOT NULL
       AND (s.snapshot_date - fx.rate_date) <= 365
      THEN round((s.price_usd * fx.usd_ars_bna_sell)::numeric, 2)
    END AS price_ars
  FROM stg.listings s
  LEFT JOIN LATERAL (
    SELECT rate_date, usd_ars_bna_sell
    FROM stg.fx_usd_ars_daily
    WHERE rate_date <= s.snapshot_date
    ORDER BY rate_date DESC
    LIMIT 1
  ) fx ON true
)
INSERT INTO core.fact_listings_snapshot (
  listing_id, snapshot_date,
  host_id, neighbourhood_group, neighbourhood, room_type,
  latitude, longitude,
  price_usd,
  fx_rate_date, usd_ars_rate, price_ars,
  minimum_nights, number_of_reviews, last_review, reviews_per_month,
  calculated_host_listings_count, availability_365,
  ingest_ts, source_file, load_id
)
SELECT
  listing_id, snapshot_date,
  host_id, neighbourhood_group, neighbourhood, room_type,
  latitude, longitude,
  price_usd,
  fx_rate_date, usd_ars_rate, price_ars,
  minimum_nights, number_of_reviews, last_review, reviews_per_month,
  calculated_host_listings_count, availability_365,
  ingest_ts, source_file, load_id
FROM src
ON CONFLICT (listing_id, snapshot_date) DO UPDATE SET
  host_id = EXCLUDED.host_id,
  neighbourhood_group = EXCLUDED.neighbourhood_group,
  neighbourhood = EXCLUDED.neighbourhood,
  room_type = EXCLUDED.room_type,
  latitude = EXCLUDED.latitude,
  longitude = EXCLUDED.longitude,
  price_usd = EXCLUDED.price_usd,
  fx_rate_date = EXCLUDED.fx_rate_date,
  usd_ars_rate = EXCLUDED.usd_ars_rate,
  price_ars = EXCLUDED.price_ars,
  minimum_nights = EXCLUDED.minimum_nights,
  number_of_reviews = EXCLUDED.number_of_reviews,
  last_review = EXCLUDED.last_review,
  reviews_per_month = EXCLUDED.reviews_per_month,
  calculated_host_listings_count = EXCLUDED.calculated_host_listings_count,
  availability_365 = EXCLUDED.availability_365,
  ingest_ts = EXCLUDED.ingest_ts,
  source_file = EXCLUDED.source_file,
  load_id = EXCLUDED.load_id;

COMMIT;