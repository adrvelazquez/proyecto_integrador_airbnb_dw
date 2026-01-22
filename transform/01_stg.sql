-- transform/01_stg.sql
-- Capa STG: tipado + limpieza mínima para análisis
-- Idempotente: se puede ejecutar múltiples veces sin duplicar

BEGIN;

-- 0) Asegurar schemas (por si se corre en una DB limpia)
CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS stg;

-- 1) Patch mínimo a RAW (porque la tabla actual no tiene snapshot_date / ingest_ts)
--    Solo agrega columnas y backfillea donde esté NULL.
ALTER TABLE raw.ab_nyc_listings_raw
  ADD COLUMN IF NOT EXISTS snapshot_date date,
  ADD COLUMN IF NOT EXISTS ingest_ts     timestamptz,
  ADD COLUMN IF NOT EXISTS source_file   text,
  ADD COLUMN IF NOT EXISTS load_id       text;

-- Defaults (metadata-only)
ALTER TABLE raw.ab_nyc_listings_raw
  ALTER COLUMN ingest_ts SET DEFAULT now();

-- Backfill: si ya hay filas cargadas, les ponemos valores razonables
UPDATE raw.ab_nyc_listings_raw
SET
  snapshot_date = COALESCE(snapshot_date, CURRENT_DATE),
  ingest_ts     = COALESCE(ingest_ts, now()),
  source_file   = COALESCE(source_file, 'raw/ab_nyc/AB_NYC.csv'),
  load_id       = COALESCE(load_id, md5(COALESCE(id,'') || '|' || COALESCE(host_id,'') || '|' || COALESCE(name,'')))
WHERE snapshot_date IS NULL
   OR ingest_ts IS NULL
   OR source_file IS NULL
   OR load_id IS NULL;

-- 2) Tabla de rechazos (filas que no se pueden tipar bien)
CREATE TABLE IF NOT EXISTS stg.listings_rejects (
  snapshot_date date,
  ingest_ts     timestamptz,
  reason        text,
  raw_row       jsonb
);

-- 3) Tabla STG principal (tipada)
CREATE TABLE IF NOT EXISTS stg.listings (
  listing_id bigint NOT NULL,
  snapshot_date date NOT NULL,

  name text,
  host_id bigint,
  host_name text,

  neighbourhood_group text,
  neighbourhood text,

  latitude  numeric(9,6),
  longitude numeric(9,6),

  room_type text,

  price_usd numeric(12,2),
  minimum_nights int,
  number_of_reviews int,
  last_review date,
  reviews_per_month numeric(12,2),
  calculated_host_listings_count int,
  availability_365 int,

  ingest_ts timestamptz,
  source_file text,
  load_id text,

  CONSTRAINT pk_stg_listings PRIMARY KEY (listing_id, snapshot_date)
);

-- Índices útiles para análisis
CREATE INDEX IF NOT EXISTS ix_stg_listings_snapshot_date ON stg.listings(snapshot_date);
CREATE INDEX IF NOT EXISTS ix_stg_listings_ngroup       ON stg.listings(neighbourhood_group);
CREATE INDEX IF NOT EXISTS ix_stg_listings_neigh        ON stg.listings(neighbourhood);
CREATE INDEX IF NOT EXISTS ix_stg_listings_room         ON stg.listings(room_type);
CREATE INDEX IF NOT EXISTS ix_stg_listings_host         ON stg.listings(host_id);

-- 4) Cargar rechazos (IDs inválidos, etc.)
INSERT INTO stg.listings_rejects (snapshot_date, ingest_ts, reason, raw_row)
SELECT
  COALESCE(r.snapshot_date, CURRENT_DATE) AS snapshot_date,
  COALESCE(r.ingest_ts, now())            AS ingest_ts,
  CASE
    WHEN r.id IS NULL OR btrim(r.id) = '' THEN 'id vacío'
    WHEN NOT (r.id ~ '^[0-9]+$')          THEN 'id no numérico'
    ELSE 'otro'
  END AS reason,
  to_jsonb(r) AS raw_row
FROM raw.ab_nyc_listings_raw r
WHERE r.id IS NULL
   OR btrim(r.id) = ''
   OR NOT (r.id ~ '^[0-9]+$');

-- 5) Upsert a STG (tipado + limpiezas)
WITH src AS (
  SELECT
    (r.id)::bigint                                                AS listing_id,
    COALESCE(r.snapshot_date, CURRENT_DATE)                        AS snapshot_date,

    NULLIF(btrim(r.name), '')                                      AS name,
    CASE WHEN r.host_id ~ '^[0-9]+$' THEN r.host_id::bigint END     AS host_id,
    NULLIF(btrim(r.host_name), '')                                 AS host_name,

    NULLIF(btrim(r.neighbourhood_group), '')                       AS neighbourhood_group,
    NULLIF(btrim(r.neighbourhood), '')                             AS neighbourhood,

    CASE
      WHEN r.latitude ~ '^-?[0-9]+(\.[0-9]+)?$' THEN r.latitude::numeric(9,6)
    END                                                            AS latitude,
    CASE
      WHEN r.longitude ~ '^-?[0-9]+(\.[0-9]+)?$' THEN r.longitude::numeric(9,6)
    END                                                            AS longitude,

    NULLIF(btrim(r.room_type), '')                                 AS room_type,

    CASE
      WHEN regexp_replace(COALESCE(r.price,''), '[^0-9\.]', '', 'g') <> ''
      THEN regexp_replace(r.price, '[^0-9\.]', '', 'g')::numeric(12,2)
    END                                                            AS price_usd,

    CASE WHEN r.minimum_nights ~ '^[0-9]+$' THEN r.minimum_nights::int END AS minimum_nights,
    CASE WHEN r.number_of_reviews ~ '^[0-9]+$' THEN r.number_of_reviews::int END AS number_of_reviews,

    CASE
      WHEN NULLIF(btrim(r.last_review), '') IS NOT NULL THEN r.last_review::date
    END                                                            AS last_review,

    CASE
      WHEN r.reviews_per_month ~ '^[0-9]+(\.[0-9]+)?$' THEN r.reviews_per_month::numeric(12,2)
    END                                                            AS reviews_per_month,

    CASE WHEN r.calculated_host_listings_count ~ '^[0-9]+$' THEN r.calculated_host_listings_count::int END AS calculated_host_listings_count,
    CASE WHEN r.availability_365 ~ '^[0-9]+$' THEN r.availability_365::int END AS availability_365,

    COALESCE(r.ingest_ts, now())                                   AS ingest_ts,
    r.source_file,
    r.load_id
  FROM raw.ab_nyc_listings_raw r
  WHERE r.id ~ '^[0-9]+$'
)
INSERT INTO stg.listings (
  listing_id, snapshot_date,
  name, host_id, host_name,
  neighbourhood_group, neighbourhood,
  latitude, longitude,
  room_type,
  price_usd, minimum_nights, number_of_reviews, last_review, reviews_per_month,
  calculated_host_listings_count, availability_365,
  ingest_ts, source_file, load_id
)
SELECT
  listing_id, snapshot_date,
  name, host_id, host_name,
  neighbourhood_group, neighbourhood,
  -- Limpiezas de rango (si vienen coords raras, van a NULL)
  CASE WHEN latitude  BETWEEN -90  AND 90  THEN latitude  END,
  CASE WHEN longitude BETWEEN -180 AND 180 THEN longitude END,
  room_type,
  -- Reglas mínimas: precio debe ser > 0
  CASE WHEN price_usd > 0 THEN price_usd END,
  minimum_nights, number_of_reviews, last_review, reviews_per_month,
  calculated_host_listings_count, availability_365,
  ingest_ts, source_file, load_id
FROM src
ON CONFLICT (listing_id, snapshot_date) DO UPDATE SET
  name                         = EXCLUDED.name,
  host_id                      = EXCLUDED.host_id,
  host_name                    = EXCLUDED.host_name,
  neighbourhood_group          = EXCLUDED.neighbourhood_group,
  neighbourhood                = EXCLUDED.neighbourhood,
  latitude                     = EXCLUDED.latitude,
  longitude                    = EXCLUDED.longitude,
  room_type                    = EXCLUDED.room_type,
  price_usd                    = EXCLUDED.price_usd,
  minimum_nights               = EXCLUDED.minimum_nights,
  number_of_reviews            = EXCLUDED.number_of_reviews,
  last_review                  = EXCLUDED.last_review,
  reviews_per_month            = EXCLUDED.reviews_per_month,
  calculated_host_listings_count = EXCLUDED.calculated_host_listings_count,
  availability_365             = EXCLUDED.availability_365,
  ingest_ts                    = EXCLUDED.ingest_ts,
  source_file                  = EXCLUDED.source_file,
  load_id                      = EXCLUDED.load_id;

COMMIT;
