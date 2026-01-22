-- raw/05_raw_fx_load.sql
-- Carga FX desde S3 a RAW para una fecha específica (2025-12-04)
-- Requiere que exista en S3:
-- s3://ab-nyc-raw-av-2026/raw/fx/snapshot_date/2025-12-04/fx_usd_ars_daily.csv

BEGIN;

DO $$
DECLARE
  v_snap date := DATE '2025-12-04';
  v_key  text := 'raw/fx/snapshot_date/2025-12-04/fx_usd_ars_daily.csv';
  v_start_ts timestamptz := clock_timestamp();
BEGIN
  -- 1) Idempotente: borra lo cargado previamente para esa fecha o ese archivo
  DELETE FROM raw.fx_usd_ars_daily_raw
  WHERE source_file = v_key
     OR snapshot_date = v_snap;

  -- 2) Import desde S3 (solo columnas del CSV)
  PERFORM aws_s3.table_import_from_s3(
    'raw.fx_usd_ars_daily_raw',
    'rate_date,usd_ars_bna_sell,series_id,fx_is_fallback',
    '(format csv, header true, delimiter '','', quote ''"'', escape ''"'', null '''')',
    aws_commons.create_s3_uri(
      'ab-nyc-raw-av-2026',
      v_key,
      'sa-east-1'
    )
  );

  -- 3) Completar metadata SOLO para filas recién insertadas
  UPDATE raw.fx_usd_ars_daily_raw
  SET
    snapshot_date = v_snap,
    source_file   = v_key,
    load_id       = md5(
      COALESCE(rate_date,'') || '|' ||
      COALESCE(usd_ars_bna_sell,'') || '|' ||
      COALESCE(series_id,'') || '|' ||
      COALESCE(fx_is_fallback,'') || '|' ||
      v_key
    )
  WHERE ingest_ts >= v_start_ts
    AND (snapshot_date IS NULL OR source_file IS NULL OR load_id IS NULL);

END $$;

COMMIT;

-- =========================
-- Validaciones rápidas
-- =========================
-- 1) ¿Cuántas filas cargó?
SELECT snapshot_date, count(*) AS filas
FROM raw.fx_usd_ars_daily_raw
WHERE snapshot_date = DATE '2025-12-04'
GROUP BY 1;

-- 2) Vista rápida
SELECT *
FROM raw.fx_usd_ars_daily_raw
WHERE snapshot_date = DATE '2025-12-04'
ORDER BY ingest_ts DESC
LIMIT 20;