# Proyecto Integrador — Airbnb DW (AWS)

Arquitectura: **S3 (raw landing)** → **RDS PostgreSQL (DW por capas: raw/stg/core/gold)** → **consumo (notebook/dashboard)**.  
Orquestación: **Airflow en EC2 (Avance 4)**. CI: **GitHub Actions**.

---

## Estructura del repo

```text
docs/
  avance_1_arquitectura.md
  diagrama_arquitectura.md
  decisiones.md

extract/            # Avance 2: extracción (Python + Docker)
transform/          # Avance 3: transformaciones SQL por capas en PostgreSQL
orchestration/      # Avance 4: Airflow (docker-compose para EC2 + DAGs)
.github/workflows/  # CI/CD
notebooks/          # Dashboard final (Jupyter)
README.md
```

---

## Avance 2 — Extractor FX (USD/ARS oficial) → S3 (raw)

Fuente: API de Series de Tiempo de datos.gob.ar, serie `168.1_T_CAMBIOR_D_0_0_26` (BNA vendedor).  
Decisión técnica: `docs/decisiones.md` (ADR-001).

### Salida en S3 (raw)

El extractor guarda 3 objetos por fecha:

- `s3://<bucket>/raw/fx/snapshot_date=YYYY-MM-DD/fx_usd_ars.json`
- `s3://<bucket>/raw/fx/snapshot_date=YYYY-MM-DD/fx_usd_ars_daily.csv`
- `s3://<bucket>/raw/fx/snapshot_date=YYYY-MM-DD/_meta.json`

### Configuración (local)

**IMPORTANTE:** `.env.local` no se versiona (está cubierto por `.gitignore` con `.env.*`).

Archivo `extract/fx/.env.local` recomendado:

```env
AWS_REGION=sa-east-1
S3_BUCKET=ab-nyc-raw-av-2026
S3_PREFIX=raw/fx
SERIES_ID=168.1_T_CAMBIOR_D_0_0_26

# Robustez / fallback (ver ADR-001)
LOOKBACK_DAYS=7
ALLOW_FALLBACK=true
MAX_FALLBACK_AGE_DAYS=7
```

> `SNAPSHOT_DATE` se pasa por parámetro al ejecutar (para evitar editar el archivo cada vez).

### Requisitos

- Docker Desktop (Linux containers)
- AWS CLI instalado y configurado (debe funcionar: `aws sts get-caller-identity`)
- Credenciales en `C:\Users\<tu_usuario>\.aws\` (se montan read-only al contenedor)

### Ejecutar (Windows / PowerShell)

Desde `extract/fx`:

```powershell
docker build -t airbnb-fx-extractor:0.1 .

docker run --rm --env-file "$PWD\.env.local" -e SNAPSHOT_DATE=2025-12-04 `
  -v "${env:USERPROFILE}\.aws:/root/.aws:ro" `
  airbnb-fx-extractor:0.1
```

### Validación en S3

```powershell
aws s3 ls s3://ab-nyc-raw-av-2026/raw/fx/snapshot_date=2025-12-04/
```

Ejemplo esperado:

```text
raw/fx/snapshot_date=2025-12-04/_meta.json
raw/fx/snapshot_date=2025-12-04/fx_usd_ars.json
raw/fx/snapshot_date=2025-12-04/fx_usd_ars_daily.csv
```

### Nota sobre datos “stale”

Al momento de implementación, la serie puede no tener valores posteriores a `2025-12-04`.  
En ese caso, si pedís una fecha futura, el extractor usa **fallback controlado** (si está habilitado) o falla en **modo estricto** (si `ALLOW_FALLBACK=false`).  
Ver detalle en `docs/decisiones.md` (ADR-001).

---

## Avance 3 — Transformaciones en PostgreSQL (raw/stg/core/gold)

Todo lo que sea **SQL y trabajo en la base (DBeaver)** se realiza en Avance 3:
- creación de schemas `raw/stg/core/gold`
- casteos/limpieza `raw → stg`
- modelado `core` y `gold`
- carga/normalización de FX en PostgreSQL (si aplica) y join por fecha en `gold`

---

## Avance 4 — Orquestación con Airflow en EC2 (estado y limitaciones)

> **Importante:** El Avance 4 quedó **parcialmente implementado** por problemas de conectividad/recursos en la instancia EC2 que impidieron finalizar la configuración (providers + conexiones).  
> Aun así, se deja documentado lo logrado y los incidentes que bloquearon la finalización.

### Objetivo del Avance 4
- Levantar Airflow en una EC2 (Docker Compose).
- Publicar Airflow Web UI (puerto 8080).
- Crear DAGs para orquestar:
  - extracción a S3 (`extract_listings_to_s3`, `extract_fx_to_s3`)
  - carga a RDS (`load_listings_to_rds`, `load_fx_to_rds`)
  - ejecución por capas (`run_stg`, `run_core`, `run_gold`)
- Configurar conexiones en Airflow (AWS + Postgres) y variables/secretos.

### Lo logrado (evidencia funcional)
1) **Airflow levantado con Docker Compose** en EC2 (Amazon Linux 2023).  
   Contenedores base funcionando (Airflow + Postgres + Redis).

2) **Airflow Web UI accesible** desde el navegador:  
   `http://<IP_PUBLICA_EC2>:8080`  
   (se verificó acceso y carga correcta del Home de Airflow).

3) **DAG discovery funcionando**: se creó un DAG “hola_mundo” y luego apareció en UI tras refrescar.  
   Esto valida que el volumen `~/airflow/dags` estaba correctamente montado en los contenedores.

4) **DAG del pipeline (estructura)**: se creó un DAG `airbnb_pipeline_diario` con tareas placeholder (EmptyOperator) con la secuencia esperada:
   - start → (extract_listings_to_s3, extract_fx_to_s3)  
   - → (load_listings_to_rds, load_fx_to_rds)  
   - → run_stg → run_core → run_gold → end

> Nota: este DAG fue **estructural** (placeholders) a la espera de completar providers/conexiones y reemplazar operadores por implementaciones reales.

### Incidentes / problemas que bloquearon la finalización

#### 1) Conexiones de Airflow sin “Tipo de Conexión” (providers faltantes)
Al intentar crear una conexión (Admin → Conexiones → Agregar), el desplegable **“Tipo de Conexión”** aparecía vacío, con el mensaje de que faltaba instalar paquetes de proveedores.

**Causa probable:** la imagen base de Airflow levantada por Docker Compose no incluía los providers requeridos (mínimo: `apache-airflow-providers-postgres` y `apache-airflow-providers-amazon`).

#### 2) Error instalando providers dentro del contenedor (permiso)
Se intentó instalar providers ejecutando pip dentro del contenedor:

```bash
docker compose exec airflow-apiserver pip install apache-airflow-providers-postgres apache-airflow-providers-amazon
```

Resultado:

```text
bash: /root/bin/pip: Permission denied
```

**Interpretación:** el usuario dentro del contenedor (o el path de pip) no permitía ejecución/escritura en ese entorno.  
La alternativa correcta era:
- ejecutar `pip` como root dentro del contenedor, o
- construir una imagen custom de Airflow con `requirements.txt` (recomendado).

#### 3) Inestabilidad severa de SSH: “Connection timed out during banner exchange”
En paralelo a las pruebas con Docker/Airflow, se volvió **intermitente e inestable** el acceso por SSH desde Windows (PowerShell), al punto de no poder pegar ni tipear en sesiones existentes, y no poder abrir nuevas sesiones.

Síntoma principal:

```text
Connection timed out during banner exchange
Connection to <IP> port 22 timed out
```

Se validó que el puerto 22 estaba abierto y alcanzable desde el cliente:

```powershell
Test-NetConnection <IP> -Port 22
# TcpTestSucceeded : True
```

**Interpretación:** la red/SG estaba OK; el problema era que el servidor aceptaba el TCP pero **no respondía el banner SSH**, típico cuando:
- la instancia se queda sin RAM (OOM), o
- CPU al 100% y `sshd` no responde a tiempo, o
- el sistema está degradado por I/O / presión de memoria.

Esto impidió ejecutar acciones críticas para continuar (instalar providers, editar compose, agregar swap, revisar logs).

#### 4) Alternativas de acceso (EC2 Instance Connect / SSM Session Manager) no disponibles
- **EC2 Instance Connect (browser)** devolvía error al conectar.
- Se intentó habilitar **SSM Session Manager** creando/asignando un rol IAM con `AmazonSSMManagedInstanceCore`, pero la instancia **no aparecía** como target en Session Manager.

**Posibles causas:**
- SSM Agent ausente/desactualizado en la AMI o servicio no corriendo.
- Falta de salida a internet / endpoints de VPC para SSM.
- Falta de tiempo de registro tras asignar el rol.

Resultado: sin “plan B” de consola remota, no se pudo recuperar control cuando SSH se degradó.

#### 5) Cambio de IP pública tras Detener/Iniciar
Al detener/iniciar la instancia, la IP pública cambió (comportamiento esperado sin Elastic IP).  
Esto agregó fricción operativa durante troubleshooting.

### Conclusión del Avance 4
- Se logró **levantar Airflow** y validar **UI + DAG discovery**.
- No se pudo completar la parte clave de Avance 4 (providers + conexiones + operadores reales) por pérdida de acceso estable a la instancia (SSH) y falta de alternativa (SSM/Instance Connect).

---

## Cómo completar Avance 4 (plan recomendado para una próxima iteración)

### A) Estabilizar la instancia (swap + recursos)
1) Crear swap (2GB o 4GB) para evitar OOM con Docker/Airflow.
2) Si persiste la inestabilidad, subir tipo de instancia (ej.: t3.small/t3.medium) según límites del plan.

### B) Instalar providers correctamente (sin pip manual dentro del contenedor)
Recomendado: **imagen custom**.

1) En `orchestration/` crear `requirements.txt`:
```text
apache-airflow-providers-postgres
apache-airflow-providers-amazon
```

2) Crear `Dockerfile` para extender la imagen:
```dockerfile
FROM apache/airflow:3.1.6
USER root
RUN apt-get update && apt-get install -y build-essential && rm -rf /var/lib/apt/lists/*
USER airflow
COPY requirements.txt /requirements.txt
RUN python -m pip install --no-cache-dir -r /requirements.txt
```

3) En `docker-compose.yml`, usar `build:` en vez de `image:` para los servicios Airflow.

### C) Conexiones en Airflow
Crear en UI (o vía env/variables):
- **Postgres**: host/port/db/user/pass (RDS)
- **AWS**: access key/secret o IAM role (ideal)

### D) Implementar operadores reales del DAG
- `S3Hook / S3ToRedshift` no aplica; usar `S3Hook` + PythonOperator/BashOperator para ejecuciones.
- `PostgresOperator` / `SQLExecuteQueryOperator` para correr SQL por capas (stg/core/gold).
- Alternativa: ejecutar scripts `psql` dentro de un contenedor utilitario.

---

## Nota de costos / buenas prácticas
- **Detener la EC2 cuando no se usa** reduce costo de compute (pero se sigue cobrando EBS).  
- Para evitar cambios de IP y facilitar acceso, usar **Elastic IP** (opcional).

