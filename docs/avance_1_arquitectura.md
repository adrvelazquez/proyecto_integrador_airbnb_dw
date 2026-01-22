# Avance #1 — Diseño de Arquitectura (Proyecto Integrador)
**Dominio:** Airbnb (dataset listings) + tipo de cambio oficial USD/ARS (histórico).  
**Frecuencia:** diaria (batch).  
S3 (raw) → RDS PostgreSQL (DW) → Airflow en EC2 (orquestación).

---

## 1. Objetivo del pipeline
Diseñar e implementar un pipeline **ELT** escalable con un **Data Warehouse por capas** para responder preguntas de negocio sobre alojamientos tipo Airbnb, incorporando conversión de moneda USD→ARS usando tipo de cambio **oficial histórico**.

El resultado final será un **data mart (GOLD)** optimizado para analítica y un dashboard (Notebook/Jupyter) con KPIs y visualizaciones.

---

## 2. Preguntas de negocio (dashboard final)
1) ¿Cuál es el **precio promedio** de los alojamientos por **barrio** y **distrito**?  
2) ¿Qué **tipo de habitación** es el más ofrecido y cuál genera mayor **revenue estimado**?  
3) ¿Cuáles son los **anfitriones** con más propiedades listadas y cómo varían sus precios?  
4) ¿Existen diferencias en la **disponibilidad anual** entre barrios o tipos de alojamiento?  
5) ¿Cómo evoluciona el número de reseñas por mes en los diferentes distritos de la ciudad? *(ver nota técnica)*  
6) ¿Qué barrios tienen la mayor **concentración** de alojamientos activos?  
7) ¿Cómo se distribuyen los precios y qué **outliers** existen?  
8) ¿Qué relación hay entre la **disponibilidad anual** y la **cantidad de reseñas** como proxy de ocupación?

**Nota técnica (importante):** el dataset trae `number_of_reviews` (acumulado), `reviews_per_month` (promedio) y `last_review` (última fecha). Eso no permite reconstruir una serie histórica real de reseñas por mes. Como workaround:
- usar `sum(reviews_per_month)` por mes/distrito como “intensidad promedio”, o
- contar listings cuya `last_review` cae en un mes (aproximación).
Si se requiere “evolución real”, habría que sumar un dataset de reviews con timestamps (fuente extra).

---

## 3. Fuentes de datos
### 3.1 CSV (listings)
Archivo: `AB_NYC.csv` (listings).  
Columnas (16):  
`id, name, host_id, host_name, neighbourhood_group, neighbourhood, latitude, longitude, room_type, price, minimum_nights, number_of_reviews, last_review, reviews_per_month, calculated_host_listings_count, availability_365`

Volumen actual: ~48.9k filas.

**Crecimiento (si snapshot diario):**
- ~49k filas/día → ~1.5M/mes → ~18M/año.  
En RDS (especialmente micro/free) esto se considera **alto** si se sostiene por mucho tiempo.
**Mitigación recomendada:** particionar por `snapshot_date`, aplicar retención (p. ej. conservar N meses), o hacer backfills acotados.

### 3.2 API tipo de cambio (FX) — Decisión Opción A
API oficial de series históricas (USD/ARS BNA vendedor).  
Se consume de forma **diaria** para la fecha del snapshot y permite backfill por rango.

---

## 4. Arquitectura de alto nivel (ELT por capas)
### 4.1 Componentes (stack)
- **Python**: extracción (CSV + FX), validaciones básicas, generación de archivos raw.
- **Docker**: empaquetar el extractor (reproducible) y facilitar despliegue en EC2.
- **AWS S3**: almacenamiento de datos en crudo (landing/raw files).
- **AWS RDS PostgreSQL**: base administrada donde vive el Data Warehouse por capas (schemas RAW/STG/CORE/GOLD).
- **AWS EC2**: servidor donde corre **Airflow** (típicamente con Docker Compose).
- **Airflow**: orquestación diaria (DAG).
- **GitHub Actions**: CI/CD (lint, tests básicos, build, checks).

**Restricción de costos:** orientado a Free Tier / créditos, evitando servicios caros innecesarios (por ejemplo MWAA o Aurora si no aplica).

---

## 5. Capas del Data Warehouse (qué se guarda en cada una)
> En este enfoque, **S3 guarda los archivos crudos** y PostgreSQL contiene las capas **RAW/STG/CORE/GOLD** como schemas.

### 5.1 RAW (landing en S3 + schema raw en Postgres)
**Objetivo:** guardar lo crudo, trazable, re-procesable.
- **S3 (landing):** archivos tal cual (CSV/JSON), organizados por fecha (`snapshot_date`).
- **Postgres (schema `raw`):** tablas crudas cargadas desde S3.

Metadata técnica recomendada (en tablas raw):
- `snapshot_date` (DATE)
- `ingest_ts` (TIMESTAMP)
- `source_name` (TEXT)
- `file_name` (TEXT)
- `row_hash` (TEXT) para idempotencia/dedup (opcional pero recomendado)

### 5.2 STG (schema `stg`)
**Objetivo:** tipado, normalización y validaciones base.
- Cast de tipos (price numérico, fechas, etc.)
- Normalización de strings (trim, upper/lower si aplica)
- Reglas mínimas:
  - `price > 0` (o flag `is_valid_price`)
  - `availability_365 between 0 and 365`
  - `minimum_nights >= 1`
  - `id`, `host_id` no nulos

### 5.3 CORE (schema `core`)
**Objetivo:** modelo consistente, claves, integridad y entidades.
- Dimensiones base: host, listing, geo, room_type.
- Hecho principal: snapshot diario del listing con métricas relevantes.

### 5.4 GOLD (schema `gold`)
**Objetivo:** modelo orientado al consumo analítico y las preguntas.
- Modelo estrella (dimensiones + fact).
- Métricas derivadas: revenue estimado, precios en ARS, flags de outliers.

---

## 6. Modelo de datos propuesto (PostgreSQL)
> Se implementa por schemas: `raw`, `stg`, `core`, `gold`.

### 6.1 RAW (schema `raw`)
- `raw.airbnb_listings_raw`
- `raw.fx_usd_ars_raw` (respuesta cruda o tabla cruda normalizada)

### 6.2 STG (schema `stg`)
- `stg.airbnb_listings_stg`
- `stg.fx_usd_ars_stg`

### 6.3 CORE (schema `core`)
**Dimensiones**
- `core.dim_host`
  - `host_id` (NK), `host_name`, `calculated_host_listings_count`
- `core.dim_geo`
  - `neighbourhood_group` (distrito), `neighbourhood` (barrio)
- `core.dim_room_type`
- `core.dim_listing`
  - `listing_id` (NK), `name`, `latitude`, `longitude`, FK a geo/host/room_type (según diseño)

**Hechos**
- `core.fact_listing_snapshot_daily`
  - PK recomendada: `(snapshot_date, listing_id)`
  - `snapshot_date`
  - `listing_id`, `host_id`, `geo_id` (o neighbourhood + group), `room_type_id`
  - `price_usd`
  - `availability_365`
  - `minimum_nights`
  - `number_of_reviews`, `reviews_per_month`, `last_review`

**FX**
- `core.fx_usd_ars_daily`
  - `rate_date` (DATE, único)
  - `usd_ars_bna_sell` (NUMERIC(18,6))
  - `source`, `series_id`, `ingest_ts`

### 6.4 GOLD (schema `gold`)
**Dimensiones**
- `gold.dim_date`
- `gold.dim_district` (neighbourhood_group)
- `gold.dim_neighborhood` (barrio, FK district)
- `gold.dim_room_type`
- `gold.dim_host`
- `gold.dim_listing`

**Hechos**
- `gold.fact_listing_snapshot_daily`
  - `snapshot_date`
  - keys a dims
  - `price_usd`
  - `usd_ars_bna_sell`
  - `price_ars = price_usd * usd_ars_bna_sell`
  - Proxy ocupación:
    - `booked_nights_est = 365 - availability_365`
    - `revenue_est_usd = price_usd * booked_nights_est`
    - `revenue_est_ars = revenue_est_usd * usd_ars_bna_sell`
  - `number_of_reviews`, `reviews_per_month`
  - Flags:
    - `is_price_outlier` (por ejemplo P95/P99 por barrio o global)

---

## 7. Orquestación (Airflow en EC2)
**DAG diario** (idempotente) — tareas típicas:
1) `extract_listings_csv_to_s3_raw`
2) `extract_fx_for_ds_to_s3_raw` (solo para la fecha del DAG)
3) `load_s3_raw_to_postgres_raw`
4) `transform_raw_to_stg`
5) `transform_stg_to_core`
6) `transform_core_to_gold`
7) `dq_checks` + alertas/logs

**Idempotencia:**
- Se versiona por `snapshot_date`.
- En CORE/GOLD se usa `UPSERT/MERGE` equivalente (en Postgres: `INSERT ... ON CONFLICT ... DO UPDATE`) por PK `(snapshot_date, listing_id)`.
- En FX: `ON CONFLICT (rate_date) DO UPDATE`.

---

## 8. Calidad de datos (mínimo viable)
**RAW**
- archivo existe en S3, filas > 0, `snapshot_date` y `ingest_ts` presentes.

**STG**
- `id`, `host_id` no nulos
- `price` numérico, `price > 0` (o flag)
- `availability_365` en rango [0..365]
- `minimum_nights >= 1`

**CORE/GOLD**
- unicidad:
  - `core.fact_listing_snapshot_daily`: `(snapshot_date, listing_id)` único
  - `core.fx_usd_ars_daily`: `rate_date` único
- integridad referencial (FKs coherentes: listing→host/geo/room_type)

---

## 9. Seguridad / privacidad (nota)
Aunque no hay emails ni teléfonos, `host_name` es un **dato personal** (nombre). Para un proyecto educativo suele estar OK, pero:
- evitar publicar RAW completo en lugares públicos si no hace falta
- opcional: en GOLD, mostrar rankings por `host_id` y ocultar `host_name` si te lo piden.

---

## 10. Estructura de repo

    docs/
      avance_1_arquitectura.md
      diagrama_arquitectura.md
      decisiones.md

    extract/            # Avance #2: extractor (Python + Docker)
    transform/          # Avance #3: SQL por capas (Postgres)
    orchestration/      # Avance #4: Airflow (docker-compose para EC2)
    .github/workflows/  # CI/CD
    notebooks/          # Dashboard final (Jupyter)
    README.md

---

## 11. Criterio de “Avance #1 terminado”
- Documento explica: fuentes, frecuencia, capas, herramientas, idempotencia y calidad.
- Diagrama end-to-end completo (S3 → RDS Postgres → Airflow en EC2).
- Diseño de tablas GOLD alineado a las preguntas.

---

## Descripción del flujo end-to-end (según diagrama)

El pipeline implementa una arquitectura ELT por capas para el caso Airbnb, desde la ingesta de datos hasta el consumo analítico, siguiendo el patrón “modo profe” en AWS.

### 1) Fuentes de datos
Se integran dos fuentes:
- Un archivo **CSV** con los listings de Airbnb (`AB_NYC.csv`).
- Una **API de tipo de cambio oficial USD/ARS** (serie histórica), utilizada para convertir métricas monetarias a ARS.

### 2) Extracción (Python en Docker)
La extracción se ejecuta mediante un **contenedor Docker** que encapsula un script en Python. Este proceso:
- Lee el CSV y consulta la API de FX.
- Genera archivos “raw” incorporando metadatos de ingesta, especialmente `snapshot_date`, para trazabilidad e idempotencia.

### 3) Landing en S3 (RAW files)
Los archivos “raw” se guardan en **S3** como almacenamiento escalable en la nube, organizado por `snapshot_date` (por ejemplo, prefijos por fecha).

### 4) Carga a RDS PostgreSQL (schema RAW)
Airflow orquesta la carga desde S3 hacia **RDS PostgreSQL** en el schema `raw`, preservando los datos cercanos a la fuente y agregando metadata técnica.

### 5) Transformaciones ELT en PostgreSQL (STG → CORE → GOLD)
Las transformaciones se ejecutan mediante SQL, estructuradas por schemas:
- **stg:** limpieza, tipado y validaciones mínimas.
- **core:** modelo integrado y consistente (dimensiones/hechos).
- **gold:** data mart listo para consumo analítico, con métricas derivadas y conversiones USD→ARS.

### 6) Consumo analítico (Notebook / Dashboard)
El análisis y visualización se alimenta desde **gold**, garantizando consumo de datos consolidados y optimizados para métricas.

### 7) Orquestación (Airflow en EC2) y CI/CD (GitHub Actions)
- **Airflow en EC2** programa y ejecuta el DAG diario (extracción, carga y transformaciones), con reintentos y monitoreo.
- **GitHub Actions** ejecuta chequeos automáticos (lint/tests/build) para mantener la calidad del repo.