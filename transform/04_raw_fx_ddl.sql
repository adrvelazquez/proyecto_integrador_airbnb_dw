-- raw/04_raw_fx_ddl.sql
-- RAW FX: estructura para guardar el CSV de tipo de cambio tal como viene de S3 (texto + metadata)

BEGIN;

CREATE SCHEMA IF NOT EXISTS raw;

CREATE TABLE IF NOT EXISTS raw.fx_usd_ars_daily_raw (
  -- columnas tal cual el CSV (en texto para no fallar por tipado)
  rate_date         text,
  usd_ars_bna_sell  text,
  series_id         text,
  fx_is_fallback    text,

  -- metadata de ingesta
  snapshot_date date,
  ingest_ts     timestamptz DEFAULT now(),
  source_file   text,
  load_id       text
);

-- Índices útiles
CREATE INDEX IF NOT EXISTS ix_raw_fx_snapshot_date ON raw.fx_usd_ars_daily_raw(snapshot_date);
CREATE INDEX IF NOT EXISTS ix_raw_fx_rate_date     ON raw.fx_usd_ars_daily_raw(rate_date);

COMMIT;

-- Validación rápida (deberíamos ver 8 columnas)
SELECT column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'raw'
  AND table_name   = 'fx_usd_ars_daily_raw'
ORDER BY ordinal_position;
