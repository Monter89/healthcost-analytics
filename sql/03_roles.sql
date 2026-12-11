-- Roles y auditoría ETL (esquema etl).
--Estado: todavía no se aplicó en el proyecto. Si se aplica, no definir ETL_USER en .env: 
-- la carga con ese usuario falla porque no es dueño de las tablas. 
-- Si se recrea analytics, hay que volver a ejecutar el script.



-- Ejecutar después de 01_schema_public.sql y 02_schema_analytics.sql, así los GRANT aplican enseguida:
--   psql -v ON_ERROR_STOP=1 \
--        -v etl_password="$ETL_USER_PASSWORD" \
--        -v bi_password="$BI_USER_PASSWORD" \
--        -f sql/03_roles.sql
-- En PowerShell:  $env:ETL_USER_PASSWORD = "..."; psql -v etl_password=$env:ETL_USER_PASSWORD ...
-- Las variables deben estar definidas y no vacías antes de ejecutar.
-- Las passwords nunca van hardcodeadas.



CREATE SCHEMA IF NOT EXISTS etl;

-- run_id lo genera el ETL y lo reutiliza en las 8 tablas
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

-- value va como texto a propósito: guarda conteos o porcentajes
CREATE TABLE IF NOT EXISTS etl.dq_results (
    check_name  TEXT        NOT NULL,
    table_name  TEXT        NOT NULL,
    status      TEXT        NOT NULL CHECK (status IN ('pass', 'fail', 'warning')),
    value       TEXT,
    checked_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ix_dq_results_checked_at ON etl.dq_results (checked_at);
CREATE INDEX IF NOT EXISTS ix_dq_results_table_name ON etl.dq_results (table_name);

-- Postgres no tiene CREATE ROLE IF NOT EXISTS, por eso el SELECT ... \gexec
SELECT 'CREATE ROLE etl_user WITH LOGIN PASSWORD ' || quote_literal(:'etl_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'etl_user') \gexec
ALTER ROLE etl_user WITH LOGIN PASSWORD :'etl_password';

SELECT 'CREATE ROLE bi_user WITH LOGIN PASSWORD ' || quote_literal(:'bi_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bi_user') \gexec
ALTER ROLE bi_user WITH LOGIN PASSWORD :'bi_password';

GRANT USAGE, CREATE ON SCHEMA public, analytics TO etl_user;
GRANT USAGE ON SCHEMA etl TO etl_user;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public, analytics TO etl_user;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA etl TO etl_user;
GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA public, analytics TO etl_user;

-- bi_user: solo lectura en public y analytics (sin `etl`, sin escritura).
GRANT USAGE ON SCHEMA public, analytics TO bi_user;
GRANT SELECT ON ALL TABLES IN SCHEMA public, analytics TO bi_user;

-- FOR ROLE hace falta si las tablas las creó otro rol, no el de este script.
ALTER DEFAULT PRIVILEGES IN SCHEMA public, analytics
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO etl_user;
ALTER DEFAULT PRIVILEGES IN SCHEMA etl
    GRANT SELECT, INSERT, UPDATE ON TABLES TO etl_user;
ALTER DEFAULT PRIVILEGES IN SCHEMA public, analytics
    GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO etl_user;

ALTER DEFAULT PRIVILEGES IN SCHEMA public, analytics
    GRANT SELECT ON TABLES TO bi_user;

ALTER DEFAULT PRIVILEGES FOR ROLE etl_user IN SCHEMA public, analytics
    GRANT SELECT ON TABLES TO bi_user;
