# Transform SQL (Airbnb NYC + FX) — Orden de ejecución

Este directorio contiene los scripts SQL del proyecto, organizados por capas:
- **RAW**: datos crudos (sin tipado estricto)
- **STG**: tipado + limpieza mínima
- **CORE**: modelo consistente (dims + facts)
- **GOLD**: agregados / data mart listo para análisis

> Nota: algunos scripts son **one-time** (se ejecutan una sola vez) y otros son **daily** (se ejecutan por cada corrida/fecha).

---

## 1) One-time (setup inicial)

### 00_create_database.sql (opcional, 1 vez)
Crea la base de datos `airbnb` si no existe.

**Cómo ejecutarlo**
- Ejecutar conectado a la DB **`postgres`** (o una DB admin), NO dentro de `airbnb`.
- No se ejecuta dentro de `BEGIN/COMMIT`.

**Archivo**
- `transform/00_create_database.sql`

---

### 01_schemas_extensions.sql (1 vez)
Crea los schemas por capas y habilita extensiones para importar desde S3:
- Schemas: `raw`, `stg`, `core`, `gold`
- Extensiones: `aws_commons`, `aws_s3`

**Cómo ejecutarlo**
- Conectado a la DB `airbnb`.

**Archivo**
- `transform/01_schemas_extensions.sql`

---

## 2) RAW — Listings (one-time o “cuando recargás base”)

### 01_raw_listings_ddl.sql (1 vez)
Crea la tabla cruda de Airbnb NYC:

- `raw.ab_nyc_listings_raw`

**Archivo**
- `transform/01_raw_listings_ddl.sql`

---

### 02_raw_listings_load.sql (on-demand)
Carga el CSV desde S3 a `raw.ab_nyc_listings_raw`.

- Es idempotente (TRUNCATE + recarga completa)
- Fuente:
  - `s3://ab-nyc-raw-av-2026/raw/ab_nyc/AB_NYC.csv`

**Archivo**
- `transform/02_raw_listings_load.sql`

---

## 3) RAW — FX (setup + daily)

### 04_raw_fx_ddl.sql (1 vez)
Crea la tabla cruda para FX:

- `raw.fx_usd_ars_daily_raw`

**Archivo**
- `transform/04_raw_fx_ddl.sql`

---

### 05_raw_fx_load.sql (daily / por fecha)
Importa FX desde S3 hacia `raw.fx_usd_ars_daily_raw`.

> Importante: para evitar problemas con `=` en el prefijo, usamos keys tipo:
- `raw/fx/snapshot_date/YYYY-MM-DD/fx_usd_ars_daily.csv`

**Archivo**
- `transform/05_raw_fx_load.sql`

---

### 06_raw_fx_backfill_metadata.sql (opcional)
Completa metadata (`snapshot_date`, `source_file`, `load_id`) cuando el import se hizo “a mano” con `SELECT aws_s3.table_import_from_s3(...)`.

**Archivo**
- `transform/06_raw_fx_backfill_metadata.sql`

---

## 4) STG (daily)

### 01_stg.sql (daily)
Crea y carga STG de listings:
- Tipado de columnas
- Limpieza mínima
- Rechazos en `stg.listings_rejects` (si aplica)
- Idempotente (UPSERT por `listing_id + snapshot_date`)

**Archivo**
- `transform/01_stg.sql`

---

### 01b_stg_fx.sql (daily)
Crea y carga STG de FX:
- `stg.fx_usd_ars_daily`
- Tipado:
  - `rate_date` -> `date`
  - `usd_ars_bna_sell` -> `numeric`
  - `fx_is_fallback` -> `boolean`
- Deduplicación por `rate_date`

**Archivo**
- `transform/01b_stg_fx.sql`

---

## 5) CORE (daily)

### 02_core.sql (daily)
Crea modelo CORE:
- Dimensiones:
  - `core.dim_host`
  - `core.dim_neighbourhood`
  - `core.dim_room_type`
- Hechos:
  - `core.fact_listings_snapshot`

Incluye FX mediante **join “as-of”** (toma el último FX con `rate_date <= snapshot_date`), y calcula:
- `usd_ars_rate`
- `price_ars`

**Archivo**
- `transform/02_core.sql`

---

## 6) GOLD (daily)

### 03_gold.sql (daily)
Genera data mart (agregados para análisis):
- `gold.kpi_overview_daily`
- `gold.agg_neighbourhood_group_daily`
- `gold.agg_neighbourhood_daily`
- `gold.agg_room_type_daily`

**Archivo**
- `transform/03_gold.sql`

---

# Orden exacto recomendado

## Setup inicial (1 vez)
1. `00_create_database.sql` *(opcional, 1 vez; ejecutar en `postgres`)*
2. Conectarse a `airbnb`
3. `01_schemas_extensions.sql`
4. `01_raw_listings_ddl.sql`
5. `04_raw_fx_ddl.sql`

## Carga / corrida (daily o cuando quieras recalcular)
1. `02_raw_listings_load.sql` *(si recargás listings completo desde S3)*
2. `05_raw_fx_load.sql` *(por fecha)*
3. `01_stg.sql`
4. `01b_stg_fx.sql`
5. `02_core.sql`
6. `03_gold.sql`

> Si hiciste el import de FX “a mano”, correr antes:
- `06_raw_fx_backfill_metadata.sql` *(opcional)*

---

# Validaciones rápidas (recomendadas)

### STG vs CORE
```sql
SELECT
  (SELECT count(*) FROM stg.listings) AS stg_listings,
  (SELECT count(*) FROM core.fact_listings_snapshot) AS core_fact;
```

### Cobertura de FX en CORE
```sql
SELECT
  count(*) AS total,
  sum(CASE WHEN usd_ars_rate IS NOT NULL THEN 1 ELSE 0 END) AS con_fx
FROM core.fact_listings_snapshot;
```

### GOLD (conteos)
```sql
SELECT count(*) FROM gold.kpi_overview_daily;
SELECT count(*) FROM gold.agg_neighbourhood_group_daily;
SELECT count(*) FROM gold.agg_room_type_daily;
```

---

# Notas de operación (Airflow)
En orquestación diaria (Airflow), lo normal es ejecutar desde la carga RAW (listings/FX) y luego STG → CORE → GOLD.
En este proyecto, los scripts están preparados para ser idempotentes (UPSERT / recálculo controlado).
