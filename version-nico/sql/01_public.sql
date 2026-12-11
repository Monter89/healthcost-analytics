-- Base transaccional (schema public) con claves primarias y foraneas
-- Lo corre el notebook 01_etl.ipynb antes de cargar los datos

DROP TABLE IF EXISTS medications, procedures, conditions, encounters,
    medication_types, procedure_types, condition_types,
    providers, patients, payers, organizations CASCADE;

CREATE TABLE organizations (
    organization_id VARCHAR(36) PRIMARY KEY,
    name            VARCHAR(100) NOT NULL,
    city            VARCHAR(50),
    state           VARCHAR(2),
    zip             VARCHAR(10),
    lat             NUMERIC(9,6),
    lon             NUMERIC(9,6)
);

CREATE TABLE payers (
    payer_id VARCHAR(36) PRIMARY KEY,
    name     VARCHAR(50) NOT NULL
);

CREATE TABLE patients (
    patient_id VARCHAR(36) PRIMARY KEY,
    first_name VARCHAR(50) NOT NULL,
    last_name  VARCHAR(50) NOT NULL,
    birth_date DATE NOT NULL,
    death_date DATE,
    gender     CHAR(1) NOT NULL,
    race       VARCHAR(20),
    ethnicity  VARCHAR(20),
    marital    CHAR(1),
    city       VARCHAR(50),
    county     VARCHAR(50),
    lat        NUMERIC(9,6),
    lon        NUMERIC(9,6)
);

CREATE TABLE providers (
    provider_id     VARCHAR(36) PRIMARY KEY,
    organization_id VARCHAR(36) NOT NULL REFERENCES organizations (organization_id),
    name            VARCHAR(60) NOT NULL,
    gender          CHAR(1),
    speciality      VARCHAR(60)
);

CREATE TABLE encounters (
    encounter_id    VARCHAR(36) PRIMARY KEY,
    patient_id      VARCHAR(36) NOT NULL REFERENCES patients (patient_id),
    provider_id     VARCHAR(36) NOT NULL REFERENCES providers (provider_id),
    organization_id VARCHAR(36) NOT NULL REFERENCES organizations (organization_id),
    payer_id        VARCHAR(36) NOT NULL REFERENCES payers (payer_id),
    start_date      TIMESTAMP NOT NULL,
    stop_date       TIMESTAMP NOT NULL,
    encounter_class VARCHAR(20) NOT NULL,
    description     VARCHAR(120),
    total_cost      NUMERIC(12,2) NOT NULL,
    payer_coverage  NUMERIC(12,2) NOT NULL
);

-- Catalogos: en los csv el codigo y la descripcion se repiten en cada fila
CREATE TABLE condition_types (
    code        VARCHAR(20) PRIMARY KEY,
    description VARCHAR(120) NOT NULL
);

CREATE TABLE procedure_types (
    code        VARCHAR(20) PRIMARY KEY,
    description VARCHAR(120) NOT NULL
);

CREATE TABLE medication_types (
    code        VARCHAR(20) PRIMARY KEY,
    description VARCHAR(120) NOT NULL
);

-- Relacion N:N entre consultas y diagnosticos:
-- una consulta puede tener varios diagnosticos y un diagnostico aparece en muchas consultas
CREATE TABLE conditions (
    encounter_id VARCHAR(36) NOT NULL REFERENCES encounters (encounter_id),
    code         VARCHAR(20) NOT NULL REFERENCES condition_types (code),
    start_date   DATE NOT NULL,
    stop_date    DATE,
    PRIMARY KEY (encounter_id, code)
);

-- Tambien son N:N, pero el mismo codigo puede repetirse en una consulta, por eso llevan id propio
CREATE TABLE procedures (
    procedure_id SERIAL PRIMARY KEY,
    encounter_id VARCHAR(36) NOT NULL REFERENCES encounters (encounter_id),
    code         VARCHAR(20) NOT NULL REFERENCES procedure_types (code),
    date         TIMESTAMP NOT NULL,
    cost         NUMERIC(12,2) NOT NULL
);

CREATE TABLE medications (
    medication_id  SERIAL PRIMARY KEY,
    encounter_id   VARCHAR(36) NOT NULL REFERENCES encounters (encounter_id),
    code           VARCHAR(20) NOT NULL REFERENCES medication_types (code),
    start_date     TIMESTAMP NOT NULL,
    stop_date      TIMESTAMP,
    base_cost      NUMERIC(12,2) NOT NULL,
    payer_coverage NUMERIC(12,2) NOT NULL,
    dispenses      INTEGER NOT NULL,
    total_cost     NUMERIC(14,2) NOT NULL
);

CREATE INDEX idx_encounters_patient ON encounters (patient_id);
CREATE INDEX idx_encounters_start ON encounters (start_date);
CREATE INDEX idx_procedures_encounter ON procedures (encounter_id);
CREATE INDEX idx_medications_encounter ON medications (encounter_id);
