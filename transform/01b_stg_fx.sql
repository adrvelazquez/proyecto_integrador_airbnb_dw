-- transform/01b_stg_fx.sql
-- STG FX: tipado + dedupe desde raw.fx_usd_ars_daily_raw
-- Idempotente

BEGIN;

CREATE SCHEMA IF NOT EXISTS stg;

CREATE TABLE IF NOT EXISTS stg.fx_usd_ars_daily (
  rate_date date PRIMARY KEY,
  usd_ars_bna_sell numeric(18,6) NOT NULL,
  series_id text,
  fx_is_fallback boolean,

  snapshot_date date,
  ingest_ts timestamptz,
  source_file text,
  load_id text
);

CREATE INDEX IF NOT EXISTS ix_stg_fx_snapshot_date ON stg.fx_usd_ars_daily(snapshot_date);

WITH src AS (
  SELECT
    -- Tipado seguro
    CASE
      WHEN NULLIF(btrim(rate_date), '') IS NOT NULL THEN btrim(rate_date)::date
    END AS rate_date,

    CASE
      WHEN NULLIF(btrim(usd_ars_bna_sell), '') IS NOT NULL
      THEN btrim(usd_ars_bna_sell)::numeric(18,6)
    END AS usd_ars_bna_sell,

    NULLIF(btrim(series_id), '') AS series_id,

    CASE
      WHEN lower(btrim(COALESCE(fx_is_fallback,''))) IN ('true','t','1','yes','y')  THEN true
      WHEN lower(btrim(COALESCE(fx_is_fallback,''))) IN ('false','f','0','no','n') THEN false
      ELSE NULL
    END AS fx_is_fallback,

    snapshot_date,
    ingest_ts,
    source_file,
    load_id
  FROM raw.fx_usd_ars_daily_raw
),
dedup AS (
  SELECT DISTINCT ON (rate_date)
    rate_date,
    usd_ars_bna_sell,
    series_id,
    fx_is_fallback,
    snapshot_date,
    ingest_ts,
    source_file,
    load_id
  FROM src
  WHERE rate_date IS NOT NULL
    AND usd_ars_bna_sell IS NOT NULL
  ORDER BY rate_date, ingest_ts DESC NULLS LAST
)
INSERT INTO stg.fx_usd_ars_daily (
  rate_date, usd_ars_bna_sell, series_id, fx_is_fallback,
  snapshot_date, ingest_ts, source_file, load_id
)
SELECT
  rate_date, usd_ars_bna_sell, series_id, fx_is_fallback,
  snapshot_date, ingest_ts, source_file, load_id
FROM dedup
ON CONFLICT (rate_date) DO UPDATE SET
  usd_ars_bna_sell = EXCLUDED.usd_ars_bna_sell,
  series_id        = EXCLUDED.series_id,
  fx_is_fallback   = EXCLUDED.fx_is_fallback,
  snapshot_date    = EXCLUDED.snapshot_date,
  ingest_ts        = EXCLUDED.ingest_ts,
  source_file      = EXCLUDED.source_file,
  load_id          = EXCLUDED.load_id;

COMMIT;

-- =========================
-- Validaciones rápidas
-- =========================
-- 1) Conteo
SELECT count(*) AS filas_stg_fx
FROM stg.fx_usd_ars_daily;

-- 2) Ver la fila
SELECT *
FROM stg.fx_usd_ars_daily
ORDER BY rate_date DESC
LIMIT 20;