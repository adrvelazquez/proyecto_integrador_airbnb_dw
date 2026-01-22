# Decisiones técnicas (ADR)

## ADR-001: Fuente de tipo de cambio USD/ARS (oficial)

**Decisión:** usar la API de Series de Tiempo de datos.gob.ar, serie `168.1_T_CAMBIOR_D_0_0_26` (Tipo de Cambio BNA Vendedor).

### Motivo
- Es oficial/open data, sin API key, y soporta histórico y filtros por fecha.
- Facilita backfill y reproducibilidad (mismo endpoint, distintos rangos).
- Encaja con ELT por capas: se guarda respuesta cruda en S3/RAW y luego se normaliza para consumo.

### Implementación
- **Ingesta diaria (Airflow):** consultar el tipo de cambio para la fecha lógica del DAG (`ds`).
- **Persistencia:**
  - **S3 (raw):** guardar la respuesta cruda (JSON) y artefactos auxiliares por fecha:
    - `s3://<bucket>/raw/fx/snapshot_date={{ ds }}/fx_usd_ars.json`
    - `s3://<bucket>/raw/fx/snapshot_date={{ ds }}/fx_usd_ars_daily.csv`
    - `s3://<bucket>/raw/fx/snapshot_date={{ ds }}/_meta.json`
  - **PostgreSQL (RDS):**
    - `raw.fx_usd_ars_raw` (opcional: si se persiste la respuesta cruda también en tablas; si no, queda sólo en S3)
    - `core.fx_usd_ars_daily` (normalizada)
      - `rate_date` (DATE, PK/UNIQUE)
      - `usd_ars_bna_sell` (NUMERIC(18,6))
      - `source` (TEXT)
      - `series_id` (TEXT)
      - `ingest_ts` (TIMESTAMP)
      - `fx_is_fallback` (BOOLEAN) *(opcional, recomendado si se habilita fallback)*

### Observación de datos (staleness)
**Hallazgo:** al momento de implementación, la serie en datos.gob.ar **no devuelve valores más allá de `2025-12-04`**.  
Por lo tanto, pedir una fecha futura (ej: `2026-01-20`) puede retornar `data=[]` aunque el HTTP sea 200.

### Fallback controlado (modo estricto configurable)
Para manejar el staleness sin “inventar” datos:

- **Modo estricto (recomendado en prod):** si no existe dato para `ds`, **fallar el pipeline**.
- **Modo degradado (opcional):** usar el **último valor disponible** anterior a `ds`, **solo si** la antigüedad no supera un umbral de staleness.

Parámetros sugeridos (en el extractor):
- `LOOKBACK_DAYS` (ej. 7): cuántos días hacia atrás buscar.
- `ALLOW_FALLBACK` (`false` por defecto): habilitar o no fallback.
- `MAX_FALLBACK_AGE_DAYS` (ej. 7): edad máxima permitida del dato fallback; si excede, falla.

Si se usa fallback, registrar:
- `fx_is_fallback=true`
- `fallback_from_date=<fecha del último dato disponible>`
- `staleness_days=<días de diferencia>`

### Consumo
- En GOLD, hacer el join por fecha:
  - `gold.fact_listing_snapshot_daily.snapshot_date = core.fx_usd_ars_daily.rate_date`

### Riesgos / mitigación
- **API caída o lenta:** reintentos con backoff.
- **Dato faltante para el día o serie desactualizada:**  
  - **Modo estricto:** fallar el DAG.  
  - **Modo degradado:** fallback al último valor disponible **con umbral de staleness** y flag `fx_is_fallback=true`.
- **Cambios en el formato de respuesta:** versionar el parser y validar esquema mínimo (campos esperados).
