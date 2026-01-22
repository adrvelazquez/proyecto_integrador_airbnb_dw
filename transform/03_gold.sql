-- transform/03_gold.sql
-- GOLD: agregados / data mart listo para análisis desde core.fact_listings_snapshot
-- Idempotente (borra y recalcula por snapshot_date)

BEGIN;

CREATE SCHEMA IF NOT EXISTS gold;

-- =========================
-- 1) KPI overview por día
-- =========================
CREATE TABLE IF NOT EXISTS gold.kpi_overview_daily (
  snapshot_date date PRIMARY KEY,

  listings_count bigint,
  hosts_count bigint,

  price_usd_avg numeric(18,2),
  price_usd_median numeric(18,2),
  price_usd_min numeric(18,2),
  price_usd_max numeric(18,2),

  price_ars_avg numeric(18,2),
  price_ars_median numeric(18,2),
  price_ars_min numeric(18,2),
  price_ars_max numeric(18,2),

  reviews_total bigint,
  availability_avg numeric(18,2),

  updated_at timestamptz DEFAULT now()
);

-- Recalcular (full refresh por snapshot_date)
DELETE FROM gold.kpi_overview_daily;

INSERT INTO gold.kpi_overview_daily (
  snapshot_date,
  listings_count, hosts_count,
  price_usd_avg, price_usd_median, price_usd_min, price_usd_max,
  price_ars_avg, price_ars_median, price_ars_min, price_ars_max,
  reviews_total, availability_avg
)
SELECT
  snapshot_date,

  count(*)::bigint AS listings_count,
  count(DISTINCT host_id)::bigint AS hosts_count,

  round(avg(price_usd)::numeric, 2) AS price_usd_avg,
  round(percentile_cont(0.5) WITHIN GROUP (ORDER BY price_usd)::numeric, 2) AS price_usd_median,
  min(price_usd) AS price_usd_min,
  max(price_usd) AS price_usd_max,

  round(avg(price_ars)::numeric, 2) AS price_ars_avg,
  round(percentile_cont(0.5) WITHIN GROUP (ORDER BY price_ars)::numeric, 2) AS price_ars_median,
  min(price_ars) AS price_ars_min,
  max(price_ars) AS price_ars_max,

  sum(COALESCE(number_of_reviews,0))::bigint AS reviews_total,
  round(avg(availability_365)::numeric, 2) AS availability_avg
FROM core.fact_listings_snapshot
GROUP BY snapshot_date;

-- =========================
-- 2) Agregado por neighbourhood_group (borough) por día
-- =========================
CREATE TABLE IF NOT EXISTS gold.agg_neighbourhood_group_daily (
  snapshot_date date,
  neighbourhood_group text,

  listings_count bigint,
  hosts_count bigint,

  price_usd_avg numeric(18,2),
  price_usd_median numeric(18,2),

  price_ars_avg numeric(18,2),
  price_ars_median numeric(18,2),

  reviews_total bigint,

  updated_at timestamptz DEFAULT now(),
  PRIMARY KEY (snapshot_date, neighbourhood_group)
);

DELETE FROM gold.agg_neighbourhood_group_daily;

INSERT INTO gold.agg_neighbourhood_group_daily (
  snapshot_date, neighbourhood_group,
  listings_count, hosts_count,
  price_usd_avg, price_usd_median,
  price_ars_avg, price_ars_median,
  reviews_total
)
SELECT
  snapshot_date,
  neighbourhood_group,
  count(*)::bigint,
  count(DISTINCT host_id)::bigint,
  round(avg(price_usd)::numeric, 2),
  round(percentile_cont(0.5) WITHIN GROUP (ORDER BY price_usd)::numeric, 2),
  round(avg(price_ars)::numeric, 2),
  round(percentile_cont(0.5) WITHIN GROUP (ORDER BY price_ars)::numeric, 2),
  sum(COALESCE(number_of_reviews,0))::bigint
FROM core.fact_listings_snapshot
WHERE neighbourhood_group IS NOT NULL
GROUP BY snapshot_date, neighbourhood_group;

-- =========================
-- 3) Agregado por neighbourhood (barrio) por día
-- =========================
CREATE TABLE IF NOT EXISTS gold.agg_neighbourhood_daily (
  snapshot_date date,
  neighbourhood_group text,
  neighbourhood text,

  listings_count bigint,
  hosts_count bigint,

  price_usd_avg numeric(18,2),
  price_usd_median numeric(18,2),

  price_ars_avg numeric(18,2),
  price_ars_median numeric(18,2),

  reviews_total bigint,

  updated_at timestamptz DEFAULT now(),
  PRIMARY KEY (snapshot_date, neighbourhood_group, neighbourhood)
);

DELETE FROM gold.agg_neighbourhood_daily;

INSERT INTO gold.agg_neighbourhood_daily (
  snapshot_date, neighbourhood_group, neighbourhood,
  listings_count, hosts_count,
  price_usd_avg, price_usd_median,
  price_ars_avg, price_ars_median,
  reviews_total
)
SELECT
  snapshot_date,
  neighbourhood_group,
  neighbourhood,
  count(*)::bigint,
  count(DISTINCT host_id)::bigint,
  round(avg(price_usd)::numeric, 2),
  round(percentile_cont(0.5) WITHIN GROUP (ORDER BY price_usd)::numeric, 2),
  round(avg(price_ars)::numeric, 2),
  round(percentile_cont(0.5) WITHIN GROUP (ORDER BY price_ars)::numeric, 2),
  sum(COALESCE(number_of_reviews,0))::bigint
FROM core.fact_listings_snapshot
WHERE neighbourhood_group IS NOT NULL
  AND neighbourhood IS NOT NULL
GROUP BY snapshot_date, neighbourhood_group, neighbourhood;

-- =========================
-- 4) Agregado por room_type por día
-- =========================
CREATE TABLE IF NOT EXISTS gold.agg_room_type_daily (
  snapshot_date date,
  room_type text,

  listings_count bigint,
  hosts_count bigint,

  price_usd_avg numeric(18,2),
  price_usd_median numeric(18,2),

  price_ars_avg numeric(18,2),
  price_ars_median numeric(18,2),

  minimum_nights_avg numeric(18,2),

  updated_at timestamptz DEFAULT now(),
  PRIMARY KEY (snapshot_date, room_type)
);

DELETE FROM gold.agg_room_type_daily;

INSERT INTO gold.agg_room_type_daily (
  snapshot_date, room_type,
  listings_count, hosts_count,
  price_usd_avg, price_usd_median,
  price_ars_avg, price_ars_median,
  minimum_nights_avg
)
SELECT
  snapshot_date,
  room_type,
  count(*)::bigint,
  count(DISTINCT host_id)::bigint,
  round(avg(price_usd)::numeric, 2),
  round(percentile_cont(0.5) WITHIN GROUP (ORDER BY price_usd)::numeric, 2),
  round(avg(price_ars)::numeric, 2),
  round(percentile_cont(0.5) WITHIN GROUP (ORDER BY price_ars)::numeric, 2),
  round(avg(minimum_nights)::numeric, 2)
FROM core.fact_listings_snapshot
WHERE room_type IS NOT NULL
GROUP BY snapshot_date, room_type;

COMMIT;