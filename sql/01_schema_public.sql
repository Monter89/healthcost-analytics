-- Esquema public, salida del ETL (Notebook 01).
-- Ejecutar antes de cargar los CSV. En Docker lo aplica el initdb.

CREATE TABLE IF NOT EXISTS public.organizations (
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

CREATE TABLE IF NOT EXISTS public.payers (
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

CREATE TABLE IF NOT EXISTS public.patients (
    patient_id            TEXT PRIMARY KEY,
    birthdate             DATE,
    deathdate             DATE,
    prefix                TEXT,
    first_name            TEXT,
    last_name             TEXT,
    marital               TEXT,
    race                  TEXT,
    ethnicity             TEXT,
    gender                TEXT,
    birthplace            TEXT,
    address               TEXT,
    city                  TEXT,
    state                 TEXT,
    county                TEXT,
    zip                   TEXT,
    lat                   NUMERIC,
    lon                   NUMERIC,
    healthcare_expenses   NUMERIC(16,2),
    healthcare_coverage   NUMERIC(16,2)
);
-- Nota: SSN, DRIVERS y PASSPORT se descartan en el ETL (no ingresan a la BD).

CREATE TABLE IF NOT EXISTS public.providers (
    provider_id     TEXT PRIMARY KEY,
    organization_id TEXT REFERENCES public.organizations (organization_id),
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

CREATE TABLE IF NOT EXISTS public.encounters (
    encounter_id        TEXT PRIMARY KEY,
    start_ts            TIMESTAMP,
    stop_ts             TIMESTAMP,
    patient_id          TEXT REFERENCES public.patients (patient_id),
    organization_id     TEXT REFERENCES public.organizations (organization_id),
    provider_id         TEXT REFERENCES public.providers (provider_id),
    payer_id            TEXT REFERENCES public.payers (payer_id),
    encounter_class     TEXT,
    code                TEXT,
    description         TEXT,
    base_encounter_cost NUMERIC(16,2),
    total_claim_cost    NUMERIC(16,2),
    payer_coverage      NUMERIC(16,2),
    reason_code         TEXT,
    reason_description  TEXT
);

CREATE TABLE IF NOT EXISTS public.conditions (
    id               BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    start_ts         TIMESTAMP,
    stop_ts          TIMESTAMP,
    patient_id       TEXT REFERENCES public.patients (patient_id),
    encounter_id     TEXT REFERENCES public.encounters (encounter_id),
    code             TEXT,
    description      TEXT
);

CREATE TABLE IF NOT EXISTS public.procedures (
    id                BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    procedure_ts      TIMESTAMP,
    patient_id        TEXT REFERENCES public.patients (patient_id),
    encounter_id      TEXT REFERENCES public.encounters (encounter_id),
    code              TEXT,
    description       TEXT,
    base_cost         NUMERIC(16,2),
    reason_code       TEXT,
    reason_description TEXT
);

CREATE TABLE IF NOT EXISTS public.medications (
    id                BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    start_ts          TIMESTAMP,
    stop_ts           TIMESTAMP,
    patient_id        TEXT REFERENCES public.patients (patient_id),
    payer_id          TEXT REFERENCES public.payers (payer_id),
    encounter_id      TEXT REFERENCES public.encounters (encounter_id),
    code              TEXT,
    description       TEXT,
    base_cost         NUMERIC(16,2),
    payer_coverage    NUMERIC(16,2),
    dispenses         INTEGER,
    total_cost        NUMERIC(16,2),
    reason_code       TEXT,
    reason_description TEXT
);

CREATE INDEX IF NOT EXISTS ix_encounters_patient  ON public.encounters (patient_id);
CREATE INDEX IF NOT EXISTS ix_encounters_start    ON public.encounters (start_ts);
CREATE INDEX IF NOT EXISTS ix_encounters_payer    ON public.encounters (payer_id);
CREATE INDEX IF NOT EXISTS ix_encounters_org      ON public.encounters (organization_id);
CREATE INDEX IF NOT EXISTS ix_conditions_patient  ON public.conditions (patient_id);
CREATE INDEX IF NOT EXISTS ix_procedures_patient  ON public.procedures (patient_id);
CREATE INDEX IF NOT EXISTS ix_medications_patient ON public.medications (patient_id);
CREATE INDEX IF NOT EXISTS ix_providers_org       ON public.providers (organization_id);
-- evita que el DELETE de recarga recorra toda la tabla por cada encounter
CREATE INDEX IF NOT EXISTS ix_conditions_encounter  ON public.conditions (encounter_id);
CREATE INDEX IF NOT EXISTS ix_procedures_encounter  ON public.procedures (encounter_id);
CREATE INDEX IF NOT EXISTS ix_medications_encounter ON public.medications (encounter_id);
