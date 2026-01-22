-- transform/00_create_database.sql
-- Crear la base de datos del proyecto (ejecutar 1 sola vez).
-- Importante:
-- - Ejecutarlo conectado a la DB "postgres" (o una DB admin), NO dentro de airbnb.
-- - No puede correr dentro de BEGIN/COMMIT.

-- Ver en qué DB estás parado:
SELECT current_database();

-- Crear DB si no existe (Postgres no tiene CREATE DATABASE IF NOT EXISTS nativo)
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'airbnb') THEN
    EXECUTE 'CREATE DATABASE airbnb';
  END IF;
END $$;

-- Confirmación:
SELECT datname
FROM pg_database
WHERE datname = 'airbnb';