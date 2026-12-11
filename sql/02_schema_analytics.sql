-- =====================================================================
-- HealthCost Analytics — 02_schema_analytics.sql
-- Esquema analítico `analytics`: modelo estrella para Metabase.
-- Ejecutar DESPUÉS de cargar `public` con el Notebook 01 (ETL).
-- Idempotente: puede re-ejecutarse (INSERT ... ON CONFLICT).
-- Para una recarga limpia: DROP SCHEMA analytics CASCADE; y re-ejecutar.
-- IMPORTANTE (DDL con CREATE TABLE IF NOT EXISTS): antes de ejecutar
-- este archivo correr DROP SCHEMA analytics CASCADE; de lo contrario
-- no se crean las columnas nuevas en una fact_encounters preexistente.
-- Nota: medications.total_cost es acumulado de todas las dispensas y
-- queda atribuido al encuentro donde empezó la receta.
-- =====================================================================

CREATE SCHEMA IF NOT EXISTS analytics;

-- ---------------------------------------------------------------------
-- Dimensiones
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS analytics.dim_date (
    date_id   DATE PRIMARY KEY,
    year      SMALLINT NOT NULL,
    month     SMALLINT NOT NULL,
    month_name TEXT NOT NULL,
    quarter   SMALLINT NOT NULL,
    day       SMALLINT NOT NULL,
    weekday   SMALLINT NOT NULL,  -- 0=domingo ... 6=sábado (EXTRACT DOW)
    is_weekend BOOLEAN NOT NULL
);

CREATE TABLE IF NOT EXISTS analytics.dim_patient (
    patient_id          TEXT PRIMARY KEY,
    birthdate           DATE,
    deathdate           DATE,
    is_deceased         BOOLEAN NOT NULL DEFAULT FALSE,
    prefix              TEXT,
    first_name          TEXT,
    last_name           TEXT,
    marital             TEXT,
    race                TEXT,
    ethnicity           TEXT,
    gender              TEXT,
    birthplace          TEXT,
    address             TEXT,
    city                TEXT,
    state               TEXT,
    county              TEXT,
    zip                 TEXT,
    lat                 NUMERIC,
    lon                 NUMERIC,
    healthcare_expenses NUMERIC(16,2),
    healthcare_coverage NUMERIC(16,2)
);

CREATE TABLE IF NOT EXISTS analytics.dim_provider (
    provider_id     TEXT PRIMARY KEY,
    organization_id TEXT,
    name            TEXT,
    gender          TEXT,
    speciality      TEXT,
    address         TEXT,
    city            TEXT,
    state           TEXT,
    zip             TEXT,
    lat             NUMERIC,
    lon             NUMERIC,
    utilization     INTEGER
);

CREATE TABLE IF NOT EXISTS analytics.dim_organization (
    organization_id TEXT PRIMARY KEY,
    name            TEXT,
    address         TEXT,
    city            TEXT,
    state           TEXT,
    zip             TEXT,
    lat             NUMERIC,
    lon             NUMERIC,
    phone           TEXT,
    revenue         NUMERIC(16,2),
    utilization     INTEGER
);

CREATE TABLE IF NOT EXISTS analytics.dim_payer (
    payer_id                TEXT PRIMARY KEY,
    name                    TEXT,
    address                 TEXT,
    city                    TEXT,
    state_headquartered     TEXT,
    zip                     TEXT,
    phone                   TEXT,
    amount_covered          NUMERIC(16,2),
    amount_uncovered        NUMERIC(16,2),
    revenue                 NUMERIC(16,2),
    covered_encounters      INTEGER,
    uncovered_encounters    INTEGER,
    covered_medications     INTEGER,
    uncovered_medications   INTEGER,
    covered_procedures      INTEGER,
    uncovered_procedures    INTEGER,
    covered_immunizations   INTEGER,
    uncovered_immunizations INTEGER,
    unique_customers        INTEGER,
    qols_avg                NUMERIC(10,4),
    member_months           INTEGER
);

-- ---------------------------------------------------------------------
-- Hechos: grano = 1 fila por encuentro (encounter)
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS analytics.fact_encounters (
    encounter_id        TEXT PRIMARY KEY,
    encounter_date_id   DATE REFERENCES analytics.dim_date (date_id),
    start_ts            TIMESTAMP,
    stop_ts             TIMESTAMP,
    duration_minutes    NUMERIC,          -- NULL si stop_ts - start_ts > 30 días (178 casos)
    patient_id          TEXT REFERENCES analytics.dim_patient (patient_id),
    provider_id         TEXT REFERENCES analytics.dim_provider (provider_id),
    organization_id     TEXT REFERENCES analytics.dim_organization (organization_id),
    payer_id            TEXT REFERENCES analytics.dim_payer (payer_id),
    encounter_class     TEXT,
    code                TEXT,
    description         TEXT,
    reason_code         TEXT,
    reason_description  TEXT,
    base_encounter_cost NUMERIC(16,2),
    total_claim_cost    NUMERIC(16,2),
    payer_coverage      NUMERIC(16,2),
    procedures_cost     NUMERIC(16,2),
    medications_cost    NUMERIC(16,2),
    full_cost           NUMERIC(16,2),  -- base_encounter_cost + procedures_cost + medications_cost
    payer_coverage_total NUMERIC(16,2), -- payer_coverage + SUM(medications.payer_coverage) por encuentro
    patient_cost_base   NUMERIC(16,2)  -- total_claim_cost - payer_coverage; basado solo en la base de la consulta; no hay cobertura de procedimientos en el dataset
);

-- Salida del Notebook 02 (ML - segmentación K-Means). Vacía hasta ejecutarlo.
CREATE TABLE IF NOT EXISTS analytics.patient_segments (
    patient_id    TEXT PRIMARY KEY REFERENCES analytics.dim_patient (patient_id),
    segment_id    INTEGER NOT NULL,
    segment_name  TEXT NOT NULL,
    total_claim_cost NUMERIC(16,2),
    encounter_count  INTEGER,
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- Población (requiere `public` ya cargado)
-- ---------------------------------------------------------------------
INSERT INTO analytics.dim_date
SELECT d::date,
       EXTRACT(YEAR FROM d)::smallint,
       EXTRACT(MONTH FROM d)::smallint,
       TO_CHAR(d, 'Month'),
       EXTRACT(QUARTER FROM d)::smallint,
       EXTRACT(DAY FROM d)::smallint,
       EXTRACT(DOW FROM d)::smallint,
       EXTRACT(DOW FROM d) IN (0, 6)
FROM generate_series(DATE '1900-01-01', DATE '2035-12-31', INTERVAL '1 day') AS d
ON CONFLICT (date_id) DO NOTHING;

INSERT INTO analytics.dim_patient
SELECT patient_id, birthdate, deathdate, (deathdate IS NOT NULL),
       prefix, first_name, last_name, marital, race, ethnicity, gender,
       birthplace, address, city, state, county, zip, lat, lon,
       healthcare_expenses, healthcare_coverage
FROM public.patients
ON CONFLICT (patient_id) DO NOTHING;

INSERT INTO analytics.dim_provider
SELECT provider_id, organization_id, name, gender, speciality, address,
       city, state, zip, lat, lon, utilization
FROM public.providers
ON CONFLICT (provider_id) DO NOTHING;

INSERT INTO analytics.dim_organization
SELECT organization_id, name, address, city, state, zip, lat, lon, phone,
       revenue, utilization
FROM public.organizations
ON CONFLICT (organization_id) DO NOTHING;

INSERT INTO analytics.dim_payer
SELECT payer_id, name, address, city, state_headquartered, zip, phone,
       amount_covered, amount_uncovered, revenue,
       covered_encounters, uncovered_encounters,
       covered_medications, uncovered_medications,
       covered_procedures, uncovered_procedures,
       covered_immunizations, uncovered_immunizations,
       unique_customers, qols_avg, member_months
FROM public.payers
ON CONFLICT (payer_id) DO NOTHING;

WITH proc_agg AS (
    -- Agregado por encounter_id ANTES de joinear: nunca sumar tras un JOIN directo a procedures.
    SELECT encounter_id,
           COALESCE(SUM(base_cost), 0) AS procedures_cost
    FROM public.procedures
    GROUP BY encounter_id
),
med_agg AS (
    -- Agregado por encounter_id ANTES de joinear: nunca sumar tras un JOIN directo a medications.
    SELECT encounter_id,
           COALESCE(SUM(total_cost), 0) AS medications_cost,
           COALESCE(SUM(payer_coverage), 0) AS medications_payer_coverage
    FROM public.medications
    GROUP BY encounter_id
)
INSERT INTO analytics.fact_encounters
SELECT e.encounter_id,
       e.start_ts::date,
       e.start_ts, e.stop_ts,
       -- duration_minutes: NULL cuando stop_ts - start_ts > 30 días (178 casos)
       CASE WHEN e.stop_ts - e.start_ts > INTERVAL '30 days' THEN NULL
            ELSE EXTRACT(EPOCH FROM (e.stop_ts - e.start_ts)) / 60.0 END,
       e.patient_id, e.provider_id, e.organization_id, e.payer_id,
       e.encounter_class, e.code, e.description,
       e.reason_code, e.reason_description,
       e.base_encounter_cost, e.total_claim_cost, e.payer_coverage,
       COALESCE(p.procedures_cost, 0),
       COALESCE(m.medications_cost, 0),
       COALESCE(e.base_encounter_cost, 0)
           + COALESCE(p.procedures_cost, 0)
           + COALESCE(m.medications_cost, 0),
       COALESCE(e.payer_coverage, 0) + COALESCE(m.medications_payer_coverage, 0),
       COALESCE(e.total_claim_cost, 0) - COALESCE(e.payer_coverage, 0)
FROM public.encounters e
LEFT JOIN proc_agg p ON p.encounter_id = e.encounter_id
LEFT JOIN med_agg m ON m.encounter_id = e.encounter_id
ON CONFLICT (encounter_id) DO NOTHING;

CREATE INDEX IF NOT EXISTS ix_fact_date     ON analytics.fact_encounters (encounter_date_id);
CREATE INDEX IF NOT EXISTS ix_fact_patient  ON analytics.fact_encounters (patient_id);
CREATE INDEX IF NOT EXISTS ix_fact_payer    ON analytics.fact_encounters (payer_id);
CREATE INDEX IF NOT EXISTS ix_fact_org      ON analytics.fact_encounters (organization_id);
CREATE INDEX IF NOT EXISTS ix_fact_provider ON analytics.fact_encounters (provider_id);

ANALYZE analytics.dim_patient;
ANALYZE analytics.fact_encounters;

-- ---------------------------------------------------------------------
-- Vistas de apoyo para Metabase (opcionales; equivalen a preguntas SQL)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW analytics.vw_monthly_kpis AS
SELECT d.year, d.month, d.month_name,
       COUNT(*)                              AS encounters,
       COUNT(DISTINCT f.patient_id)          AS patients,
       SUM(f.full_cost)                      AS full_cost,
       SUM(f.total_claim_cost)               AS base_cost,
       SUM(f.payer_coverage)                 AS payer_coverage,
       SUM(f.patient_cost_base)              AS patient_cost_base,
       AVG(f.full_cost)                      AS avg_ticket
FROM analytics.fact_encounters f
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
GROUP BY d.year, d.month, d.month_name;

CREATE OR REPLACE VIEW analytics.vw_cost_by_payer AS
SELECT p.name AS payer,
       COUNT(*)                  AS encounters,
       SUM(f.full_cost)          AS full_cost,
       SUM(f.total_claim_cost)   AS base_cost,
       SUM(f.payer_coverage)     AS payer_coverage,
       SUM(f.patient_cost_base)  AS patient_cost_base,
       AVG(f.full_cost)          AS avg_ticket
FROM analytics.fact_encounters f
JOIN analytics.dim_payer p ON p.payer_id = f.payer_id
GROUP BY p.name;
