-- raw/06_raw_fx_backfill_metadata.sql
-- Completa metadata faltante para la carga FX 2025-12-04 (porque se importó con SELECT directo)

BEGIN;

-- 1) RAW
UPDATE raw.fx_usd_ars_daily_raw
SET
  snapshot_date = DATE '2025-12-04',
  source_file   = 'raw/fx/snapshot_date/2025-12-04/fx_usd_ars_daily.csv',
  load_id       = md5(
    COALESCE(rate_date,'') || '|' ||
    COALESCE(usd_ars_bna_sell,'') || '|' ||
    COALESCE(series_id,'') || '|' ||
    COALESCE(fx_is_fallback,'') || '|' ||
    'raw/fx/snapshot_date/2025-12-04/fx_usd_ars_daily.csv'
  )
WHERE snapshot_date IS NULL
   OR source_file IS NULL
   OR load_id IS NULL;

-- 2) STG (si querés que también quede completa)
UPDATE stg.fx_usd_ars_daily
SET
  snapshot_date = DATE '2025-12-04',
  source_file   = 'raw/fx/snapshot_date/2025-12-04/fx_usd_ars_daily.csv',
  load_id       = md5(
    COALESCE(rate_date::text,'') || '|' ||
    COALESCE(usd_ars_bna_sell::text,'') || '|' ||
    COALESCE(series_id,'') || '|' ||
    COALESCE(fx_is_fallback::text,'') || '|' ||
    'raw/fx/snapshot_date/2025-12-04/fx_usd_ars_daily.csv'
  )
WHERE snapshot_date IS NULL
   OR source_file IS NULL
   OR load_id IS NULL;

COMMIT;

-- Validación
SELECT * FROM stg.fx_usd_ars_daily ORDER BY rate_date DESC LIMIT 5;
