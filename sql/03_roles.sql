-- =====================================================================
-- HealthCost Analytics — 03_roles.sql
-- Esquema de auditoría ETL (`etl`) y separación de roles (ETL vs BI).
--
-- Ejecutar DESPUÉS de 01_schema_public.sql y 02_schema_analytics.sql
-- (las tablas ya deben existir para que los GRANT apliquen de inmediato).
--
-- Passwords por variable de psql (NUNCA hardcodear en el archivo):
--   psql -v ON_ERROR_STOP=1 \
--        -v etl_password="$ETL_USER_PASSWORD" \
--        -v bi_password="$BI_USER_PASSWORD" \
--        -f sql/03_roles.sql
-- En PowerShell:  $env:ETL_USER_PASSWORD = "..."; psql -v etl_password=$env:ETL_USER_PASSWORD ...
-- Las variables deben estar definidas y no vacías antes de ejecutar.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Bloque 1: esquema de auditoría del ETL
-- `etl` concentra la trazabilidad de corridas y de calidad de datos,
-- separada de los datos de negocio (`public`) y del modelo (`analytics`).
-- ---------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS etl;

-- ---------------------------------------------------------------------
-- Bloque 2: etl.audit_log — una fila por tabla cargada en cada corrida.
-- `run_id` identifica la corrida completa (el ETL lo genera una vez y
-- lo reutiliza para las 8 tablas); `finished_at`/`error_message` quedan
-- NULL mientras la tabla está en curso o si terminó bien.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS etl.audit_log (
    run_id        UUID        NOT NULL DEFAULT gen_random_uuid(),
    table_name    TEXT        NOT NULL,
    rows_loaded   INTEGER,
    started_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at   TIMESTAMPTZ,
    status        TEXT        NOT NULL CHECK (status IN ('running', 'success', 'failed')),
    error_message TEXT,
    CONSTRAINT audit_log_pk PRIMARY KEY (run_id, table_name)
);

CREATE INDEX IF NOT EXISTS ix_audit_log_started_at ON etl.audit_log (started_at);

-- ---------------------------------------------------------------------
-- Bloque 3: etl.dq_results — una fila por chequeo de calidad ejecutado.
-- `value` guarda el resultado observado como texto (conteo, porcentaje
-- o detalle) para no obligar un tipo único: el criterio vive en el ETL.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS etl.dq_results (
    check_name  TEXT        NOT NULL,
    table_name  TEXT        NOT NULL,
    status      TEXT        NOT NULL CHECK (status IN ('pass', 'fail', 'warning')),
    value       TEXT,
    checked_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ix_dq_results_checked_at ON etl.dq_results (checked_at);
CREATE INDEX IF NOT EXISTS ix_dq_results_table_name ON etl.dq_results (table_name);

-- ---------------------------------------------------------------------
-- Bloque 4: roles de acceso (mínimo privilegio).
-- - etl_user: escribe datos (public/analytics) y auditoría (etl).
--   Sin CREATE en `etl` y sin TRUNCATE: las recargas se hacen con DELETE.
-- - bi_user: solo lectura (SELECT) sobre public y analytics.
--   Sin acceso a `etl`: Metabase no necesita la auditoría interna.
-- PostgreSQL no tiene CREATE ROLE IF NOT EXISTS: el SELECT ... \gexec
-- crea el rol solo si falta, y el ALTER posterior fija login/password
-- también en corridas repetidas. Requiere psql (variables :'...').
-- ---------------------------------------------------------------------
SELECT 'CREATE ROLE etl_user WITH LOGIN PASSWORD ' || quote_literal(:'etl_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'etl_user') \gexec
ALTER ROLE etl_user WITH LOGIN PASSWORD :'etl_password';

SELECT 'CREATE ROLE bi_user WITH LOGIN PASSWORD ' || quote_literal(:'bi_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bi_user') \gexec
ALTER ROLE bi_user WITH LOGIN PASSWORD :'bi_password';

-- ---------------------------------------------------------------------
-- Bloque 5: permisos sobre objetos existentes.
-- ---------------------------------------------------------------------
-- etl_user: uso + creación de tablas propias y DML en public/analytics;
-- en `etl` solo registra auditoría/DQ (INSERT/UPDATE/SELECT, sin DELETE).
GRANT USAGE, CREATE ON SCHEMA public, analytics TO etl_user;
GRANT USAGE ON SCHEMA etl TO etl_user;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public, analytics TO etl_user;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA etl TO etl_user;
GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA public, analytics TO etl_user;

-- bi_user: solo lectura en public y analytics (sin `etl`, sin escritura).
GRANT USAGE ON SCHEMA public, analytics TO bi_user;
GRANT SELECT ON ALL TABLES IN SCHEMA public, analytics TO bi_user;

-- ---------------------------------------------------------------------
-- Bloque 6: privilegios por defecto para objetos futuros.
-- Sin FOR ROLE, aplican a los objetos creados por el rol que ejecuta
-- este script (el owner/admin habitual del DDL). Si las tablas las crea
-- otro rol (p. ej. el superuser de Docker/RDS), replicar estas líneas
-- con FOR ROLE <rol_owner> para ese rol.
-- ---------------------------------------------------------------------
ALTER DEFAULT PRIVILEGES IN SCHEMA public, analytics
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO etl_user;
ALTER DEFAULT PRIVILEGES IN SCHEMA etl
    GRANT SELECT, INSERT, UPDATE ON TABLES TO etl_user;
ALTER DEFAULT PRIVILEGES IN SCHEMA public, analytics
    GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO etl_user;

ALTER DEFAULT PRIVILEGES IN SCHEMA public, analytics
    GRANT SELECT ON TABLES TO bi_user;

-- Lo que cree etl_user en el futuro también debe ser legible por bi_user.
ALTER DEFAULT PRIVILEGES FOR ROLE etl_user IN SCHEMA public, analytics
    GRANT SELECT ON TABLES TO bi_user;
