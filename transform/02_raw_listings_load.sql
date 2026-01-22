-- transform/02_raw_listings_load.sql
-- Carga el archivo AB_NYC.csv desde S3 a raw.ab_nyc_listings_raw
-- Idempotente: trunca y recarga.

BEGIN;

-- Asegurar tabla (por si no se corrió el DDL)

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

-- Recarga completa
TRUNCATE TABLE raw.ab_nyc_listings_raw;

-- Import desde S3
SELECT aws_s3.table_import_from_s3(
  'raw.ab_nyc_listings_raw',
  '',
  '(format csv, header true, delimiter '','', quote ''"'', escape ''"'', null '''')',
  aws_commons.create_s3_uri(
    'ab-nyc-raw-av-2026',
    'raw/ab_nyc/AB_NYC.csv',
    'sa-east-1'
  )
);

COMMIT;

-- Validaciones rápidas
SELECT COUNT(*) AS filas FROM raw.ab_nyc_listings_raw;

SELECT * FROM raw.ab_nyc_listings_raw LIMIT 10;