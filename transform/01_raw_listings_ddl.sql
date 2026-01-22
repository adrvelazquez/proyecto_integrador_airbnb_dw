-- transform/01_raw_listings_ddl.sql
-- Crea la tabla RAW para el CSV de Airbnb tal cual viene (todo en texto).

BEGIN;

CREATE SCHEMA IF NOT EXISTS raw;

CREATE TABLE IF NOT EXISTS raw.ab_nyc_listings_raw (
  id text,
  name text,
  host_id text,
  host_name text,
  neighbourhood_group text,
  neighbourhood text,
  latitude text,
  longitude text,
  room_type text,
  price text,
  minimum_nights text,
  number_of_reviews text,
  last_review text,
  reviews_per_month text,
  calculated_host_listings_count text,
  availability_365 text
);

COMMIT;

-- Validación rápida
SELECT
  column_name,
  data_type
FROM information_schema.columns
WHERE table_schema = 'raw'
  AND table_name   = 'ab_nyc_listings_raw'
ORDER BY ordinal_position;