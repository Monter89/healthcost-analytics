-- =============================================================================
-- HealthCost Analytics - Esquema Estrella Híbrido (PostgreSQL)
-- 5 Dimensiones Conformadas + 2 Tablas de Hechos + 1 Vista Cronológica
-- =============================================================================

DROP VIEW IF EXISTS vw_patient_timeline CASCADE;
DROP TABLE IF EXISTS fact_clinical_items CASCADE;
DROP TABLE IF EXISTS fact_encounters CASCADE;
DROP TABLE IF EXISTS dim_date CASCADE;
DROP TABLE IF EXISTS dim_providers CASCADE;
DROP TABLE IF EXISTS dim_organizations CASCADE;
DROP TABLE IF EXISTS dim_payers CASCADE;
DROP TABLE IF EXISTS dim_patients CASCADE;

-- -----------------------------------------------------------------------------
-- 1. DIMENSIONES CONFORMADAS (dim_*)
-- -----------------------------------------------------------------------------

CREATE TABLE dim_patients (
    patient_id              VARCHAR(36) PRIMARY KEY,
    birthdate               DATE NOT NULL,
    deathdate               DATE,
    ssn                     VARCHAR(20),
    drivers                 VARCHAR(20),
    passport                VARCHAR(20),
    prefix                  VARCHAR(15),
    first_name              VARCHAR(50),
    last_name               VARCHAR(50),
    suffix                  VARCHAR(15),
    maiden                  VARCHAR(50),
    marital                 VARCHAR(20),
    race                    VARCHAR(30),
    ethnicity               VARCHAR(30),
    gender                  VARCHAR(5),
    birthplace              VARCHAR(100),
    address                 VARCHAR(100),
    city                    VARCHAR(60),
    state                   VARCHAR(20),
    county                  VARCHAR(50),
    zip                     VARCHAR(20),
    lat                     NUMERIC(10, 6),
    lon                     NUMERIC(10, 6),
    healthcare_expenses     NUMERIC(14, 2),
    healthcare_coverage     NUMERIC(14, 2),
    full_name               VARCHAR(100),
    patient_status          VARCHAR(20),
    age                     INTEGER,
    age_group               VARCHAR(30),
    coverage_ratio_pct      NUMERIC(6, 2),
    patient_segment         VARCHAR(60) NOT NULL DEFAULT 'Unassigned'
);

CREATE TABLE dim_payers (
    payer_id                    VARCHAR(36) PRIMARY KEY,
    name                        VARCHAR(100) NOT NULL CHECK (name <> 'NO_INSURANCE'),
    address                     VARCHAR(100),
    city                        VARCHAR(60),
    state_headquartered         VARCHAR(30),
    zip                         VARCHAR(20),
    phone                       VARCHAR(30),
    amount_covered              NUMERIC(14, 2),
    amount_uncovered            NUMERIC(14, 2),
    revenue                     NUMERIC(14, 2),
    covered_encounters          INTEGER,
    uncovered_encounters        INTEGER,
    covered_medications         INTEGER,
    uncovered_medications       INTEGER,
    covered_procedures          INTEGER,
    uncovered_procedures        INTEGER,
    covered_immunizations       INTEGER,
    uncovered_immunizations     INTEGER,
    unique_customers            INTEGER,
    qols_avg                    NUMERIC(8, 4),
    member_months               INTEGER,
    payer_type                  VARCHAR(30),
    encounter_coverage_rate_pct NUMERIC(6, 2)
);

CREATE TABLE dim_organizations (
    organization_id     VARCHAR(36) PRIMARY KEY,
    name                VARCHAR(150) NOT NULL,
    address             VARCHAR(120),
    city                VARCHAR(60),
    state               VARCHAR(10),
    zip                 VARCHAR(20),
    lat                 NUMERIC(10, 6),
    lon                 NUMERIC(10, 6),
    phone               VARCHAR(40),
    revenue             NUMERIC(14, 2),
    utilization         INTEGER,
    facility_type       VARCHAR(40),
    revenue_per_visit   NUMERIC(12, 2)
);

CREATE TABLE dim_providers (
    provider_id         VARCHAR(36) PRIMARY KEY,
    organization_id     VARCHAR(36) NOT NULL REFERENCES dim_organizations(organization_id),
    name                VARCHAR(100) NOT NULL,
    gender              VARCHAR(5),
    speciality          VARCHAR(100),
    address             VARCHAR(120),
    city                VARCHAR(60),
    state               VARCHAR(10),
    zip                 VARCHAR(20),
    lat                 NUMERIC(10, 6),
    lon                 NUMERIC(10, 6),
    utilization         INTEGER,
    speciality_group    VARCHAR(50)
);

CREATE TABLE dim_date (
    date_id             INTEGER PRIMARY KEY,
    full_date           DATE NOT NULL UNIQUE,
    year                INTEGER NOT NULL,
    quarter             INTEGER NOT NULL,
    quarter_name        VARCHAR(2) NOT NULL,
    month_num           INTEGER NOT NULL,
    month_name          VARCHAR(15) NOT NULL,
    month_short         VARCHAR(3) NOT NULL,
    day_of_month        INTEGER NOT NULL,
    day_of_week         INTEGER NOT NULL,
    day_name            VARCHAR(15) NOT NULL,
    is_weekend          BOOLEAN NOT NULL
);

-- -----------------------------------------------------------------------------
-- 2. TABLAS DE HECHOS (fact_*)
-- -----------------------------------------------------------------------------

CREATE TABLE fact_encounters (
    encounter_id            VARCHAR(36) PRIMARY KEY,
    patient_id              VARCHAR(36) NOT NULL REFERENCES dim_patients(patient_id),
    organization_id         VARCHAR(36) NOT NULL REFERENCES dim_organizations(organization_id),
    provider_id             VARCHAR(36) NOT NULL REFERENCES dim_providers(provider_id),
    payer_id                VARCHAR(36) NOT NULL REFERENCES dim_payers(payer_id),
    date_id                 INTEGER NOT NULL REFERENCES dim_date(date_id),
    start_at                TIMESTAMP NOT NULL,
    stop_at                 TIMESTAMP NOT NULL,
    encounter_year          INTEGER NOT NULL,
    encounter_class         VARCHAR(30) NOT NULL,
    code                    VARCHAR(30),
    description             VARCHAR(150),
    reason_code             VARCHAR(30),
    reason_description      VARCHAR(150),
    base_encounter_cost     NUMERIC(12, 2),
    total_claim_cost        NUMERIC(12, 2),
    payer_coverage          NUMERIC(12, 2),
    patient_out_of_pocket   NUMERIC(12, 2),
    claim_coverage_rate_pct NUMERIC(6, 2),
    duration_minutes        NUMERIC(12, 1),
    duration_category       VARCHAR(25),
    travel_distance_km      NUMERIC(8, 2),
    conditions_count        INTEGER NOT NULL DEFAULT 0,
    medications_count       INTEGER NOT NULL DEFAULT 0,
    procedures_count        INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE fact_clinical_items (
    item_id                 BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    item_type               VARCHAR(20) NOT NULL CHECK (item_type IN ('Condition', 'Medication', 'Procedure')),
    patient_id              VARCHAR(36) NOT NULL REFERENCES dim_patients(patient_id),
    encounter_id            VARCHAR(36) NOT NULL REFERENCES fact_encounters(encounter_id),
    organization_id         VARCHAR(36) NOT NULL REFERENCES dim_organizations(organization_id),
    provider_id             VARCHAR(36) NOT NULL REFERENCES dim_providers(provider_id),
    payer_id                VARCHAR(36) NOT NULL REFERENCES dim_payers(payer_id),
    date_id                 INTEGER NOT NULL REFERENCES dim_date(date_id),
    start_at                TIMESTAMP NOT NULL,
    stop_at                 TIMESTAMP,
    item_year               INTEGER NOT NULL,
    code                    VARCHAR(30),
    description             VARCHAR(200) NOT NULL,
    category                VARCHAR(60) NOT NULL,
    reason_code             VARCHAR(30),
    reason_description      VARCHAR(150),
    status                  VARCHAR(30) NOT NULL,
    cost_tier               VARCHAR(30),
    duration_days           NUMERIC(10, 1),
    quantity                INTEGER NOT NULL DEFAULT 1,
    base_cost               NUMERIC(12, 2),
    total_cost              NUMERIC(12, 2),
    payer_coverage          NUMERIC(12, 2),
    patient_out_of_pocket   NUMERIC(12, 2),
    coverage_rate_pct       NUMERIC(6, 2)
);

-- -----------------------------------------------------------------------------
-- 3. ÍNDICES PARA JOINS Y FILTROS EN METABASE
-- -----------------------------------------------------------------------------

CREATE INDEX idx_dim_patients_county        ON dim_patients(county);
CREATE INDEX idx_dim_patients_city          ON dim_patients(city);
CREATE INDEX idx_dim_patients_age_group     ON dim_patients(age_group);
CREATE INDEX idx_dim_patients_segment       ON dim_patients(patient_segment);

CREATE INDEX idx_dim_payers_name            ON dim_payers(name);
CREATE INDEX idx_dim_payers_type            ON dim_payers(payer_type);

CREATE INDEX idx_dim_organizations_city     ON dim_organizations(city);
CREATE INDEX idx_dim_organizations_type     ON dim_organizations(facility_type);

CREATE INDEX idx_dim_providers_org          ON dim_providers(organization_id);
CREATE INDEX idx_dim_providers_spec_group   ON dim_providers(speciality_group);

CREATE INDEX idx_dim_date_year              ON dim_date(year);
CREATE INDEX idx_dim_date_year_month        ON dim_date(year, month_num);

CREATE INDEX idx_fact_enc_patient           ON fact_encounters(patient_id);
CREATE INDEX idx_fact_enc_org               ON fact_encounters(organization_id);
CREATE INDEX idx_fact_enc_provider          ON fact_encounters(provider_id);
CREATE INDEX idx_fact_enc_payer             ON fact_encounters(payer_id);
CREATE INDEX idx_fact_enc_date              ON fact_encounters(date_id);
CREATE INDEX idx_fact_enc_year              ON fact_encounters(encounter_year);
CREATE INDEX idx_fact_enc_class             ON fact_encounters(encounter_class);

CREATE INDEX idx_fact_items_type            ON fact_clinical_items(item_type);
CREATE INDEX idx_fact_items_patient         ON fact_clinical_items(patient_id);
CREATE INDEX idx_fact_items_encounter       ON fact_clinical_items(encounter_id);
CREATE INDEX idx_fact_items_org             ON fact_clinical_items(organization_id);
CREATE INDEX idx_fact_items_provider        ON fact_clinical_items(provider_id);
CREATE INDEX idx_fact_items_payer           ON fact_clinical_items(payer_id);
CREATE INDEX idx_fact_items_date            ON fact_clinical_items(date_id);
CREATE INDEX idx_fact_items_category        ON fact_clinical_items(category);
CREATE INDEX idx_fact_items_year            ON fact_clinical_items(item_year);

-- -----------------------------------------------------------------------------
-- 4. VISTA ANALÍTICA: HISTORIA CLÍNICA CRONOLÓGICA UNIFICADA POR PACIENTE
-- -----------------------------------------------------------------------------

CREATE VIEW vw_patient_timeline AS
SELECT
    e.patient_id,
    p.full_name                 AS patient_name,
    e.encounter_id,
    'Encounter'::VARCHAR(20)    AS event_type,
    e.encounter_class           AS category,
    e.description,
    e.reason_description,
    e.start_at,
    e.stop_at,
    e.encounter_year            AS event_year,
    d.quarter_name,
    d.month_name,
    d.day_name,
    d.is_weekend,
    e.total_claim_cost          AS total_cost,
    e.patient_out_of_pocket,
    o.name                      AS organization_name,
    pr.name                     AS provider_name,
    pay.name                    AS payer_name
FROM fact_encounters e
JOIN dim_patients p         ON e.patient_id = p.patient_id
JOIN dim_organizations o    ON e.organization_id = o.organization_id
JOIN dim_providers pr       ON e.provider_id = pr.provider_id
JOIN dim_payers pay         ON e.payer_id = pay.payer_id
JOIN dim_date d             ON e.date_id = d.date_id

UNION ALL

SELECT
    ci.patient_id,
    p.full_name                 AS patient_name,
    ci.encounter_id,
    ci.item_type                AS event_type,
    ci.category,
    ci.description,
    ci.reason_description,
    ci.start_at,
    ci.stop_at,
    ci.item_year                AS event_year,
    d.quarter_name,
    d.month_name,
    d.day_name,
    d.is_weekend,
    ci.total_cost,
    ci.patient_out_of_pocket,
    o.name                      AS organization_name,
    pr.name                     AS provider_name,
    pay.name                    AS payer_name
FROM fact_clinical_items ci
JOIN dim_patients p         ON ci.patient_id = p.patient_id
JOIN dim_organizations o    ON ci.organization_id = o.organization_id
JOIN dim_providers pr       ON ci.provider_id = pr.provider_id
JOIN dim_payers pay         ON ci.payer_id = pay.payer_id
JOIN dim_date d             ON ci.date_id = d.date_id;