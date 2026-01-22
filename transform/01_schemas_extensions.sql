-- transform/01_schemas_extensions.sql
-- Crear schemas y extensiones necesarias para importar desde S3.
-- Ejecutar dentro de la DB airbnb.

BEGIN;

-- Schemas por capas
CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS stg;
CREATE SCHEMA IF NOT EXISTS core;
CREATE SCHEMA IF NOT EXISTS gold;

-- Extensiones para integración con S3 (RDS PostgreSQL)
CREATE EXTENSION IF NOT EXISTS aws_commons;
CREATE EXTENSION IF NOT EXISTS aws_s3;

COMMIT;

-- Validación rápida
SELECT nspname AS schema_name
FROM pg_namespace
WHERE nspname IN ('raw','stg','core','gold')
ORDER BY 1;

SELECT extname
FROM pg_extension
WHERE extname IN ('aws_commons','aws_s3')
ORDER BY 1;