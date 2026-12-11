-- Modelo estrella en el schema analytics
-- Hechos: fact_encounters (una fila por consulta)
-- Solo 2011 a 2019, que son los anios completos del dataset

DROP SCHEMA IF EXISTS analytics CASCADE;
CREATE SCHEMA analytics;

-- =========================================================
-- Dimensiones
-- =========================================================

CREATE TABLE analytics.dim_date AS
SELECT
    d::date                          AS date_key,
    EXTRACT(YEAR FROM d)::int        AS year,
    EXTRACT(YEAR FROM d)::text       AS year_name,  -- como texto para el filtro de Metabase
    EXTRACT(QUARTER FROM d)::int     AS quarter,
    EXTRACT(MONTH FROM d)::int       AS month,
    (ARRAY['Ene','Feb','Mar','Abr','May','Jun',
           'Jul','Ago','Sep','Oct','Nov','Dic'])[EXTRACT(MONTH FROM d)::int] AS month_name,
    EXTRACT(DAY FROM d)::int         AS day
FROM generate_series('2011-01-01'::date, '2019-12-31'::date, '1 day') AS d;

CREATE TABLE analytics.dim_patient AS
SELECT
    patient_id,
    first_name || ' ' || last_name                           AS patient_name,
    CASE gender WHEN 'F' THEN 'Femenino' ELSE 'Masculino' END AS gender,
    birth_date,
    race,
    ethnicity,
    city,
    county,
    lat,
    lon
FROM public.patients;

CREATE TABLE analytics.dim_provider AS
SELECT provider_id, name AS provider_name, speciality
FROM public.providers;

CREATE TABLE analytics.dim_organization AS
SELECT organization_id, name AS organization_name, city, lat, lon
FROM public.organizations;

CREATE TABLE analytics.dim_payer AS
SELECT
    payer_id,
    CASE name WHEN 'NO_INSURANCE' THEN 'Sin seguro' ELSE name END AS payer_name,
    CASE
        WHEN name IN ('Medicare', 'Medicaid', 'Dual Eligible') THEN 'Público'
        WHEN name = 'NO_INSURANCE' THEN 'Sin seguro'
        ELSE 'Privado'
    END AS payer_type
FROM public.payers;

-- =========================================================
-- Hechos: una fila por consulta
-- =========================================================

-- procedures, medications y conditions tienen varias filas por consulta.
-- Primero se suman por consulta y despues se juntan, si no los costos se duplican.
CREATE TABLE analytics.fact_encounters AS
WITH proc AS (
    SELECT encounter_id, COUNT(*) AS cantidad, SUM(cost) AS costo
    FROM public.procedures
    GROUP BY encounter_id
),
med AS (
    SELECT encounter_id,
           COUNT(*)                        AS cantidad,
           SUM(total_cost)                 AS costo,
           SUM(payer_coverage * dispenses) AS cubierto  -- la cobertura viene por entrega
    FROM public.medications
    GROUP BY encounter_id
),
diag AS (
    SELECT encounter_id, COUNT(*) AS cantidad
    FROM public.conditions
    GROUP BY encounter_id
)
SELECT
    e.encounter_id,
    e.start_date::date AS date_key,
    e.patient_id,
    e.provider_id,
    e.organization_id,
    e.payer_id,
    CASE e.encounter_class
        WHEN 'wellness'   THEN 'Control de salud'
        WHEN 'ambulatory' THEN 'Ambulatoria'
        WHEN 'outpatient' THEN 'Consultorio externo'
        WHEN 'urgentcare' THEN 'Urgencia'
        WHEN 'emergency'  THEN 'Emergencia'
        WHEN 'inpatient'  THEN 'Internación'
    END AS encounter_class,
    CASE
        WHEN EXTRACT(YEAR FROM AGE(e.start_date, p.birth_date)) < 18 THEN '0 a 17'
        WHEN EXTRACT(YEAR FROM AGE(e.start_date, p.birth_date)) < 40 THEN '18 a 39'
        WHEN EXTRACT(YEAR FROM AGE(e.start_date, p.birth_date)) < 65 THEN '40 a 64'
        ELSE '65 o más'
    END AS age_group,
    COALESCE(diag.cantidad, 0) AS conditions_count,
    COALESCE(proc.cantidad, 0) AS procedures_count,
    COALESCE(med.cantidad, 0)  AS medications_count,
    e.total_cost               AS encounter_cost,
    COALESCE(proc.costo, 0)    AS procedures_cost,
    COALESCE(med.costo, 0)     AS medications_cost,
    e.total_cost + COALESCE(proc.costo, 0) + COALESCE(med.costo, 0) AS total_cost,
    -- el dataset no informa cobertura de procedimientos, por eso la cobertura
    -- se compara contra consulta + medicamentos
    e.total_cost + COALESCE(med.costo, 0)                           AS coverable_cost,
    (e.payer_coverage + COALESCE(med.cubierto, 0))::numeric(14,2)   AS covered_cost
FROM public.encounters e
JOIN public.patients p ON p.patient_id = e.patient_id
LEFT JOIN proc ON proc.encounter_id = e.encounter_id
LEFT JOIN med  ON med.encounter_id  = e.encounter_id
LEFT JOIN diag ON diag.encounter_id = e.encounter_id
WHERE e.start_date >= '2011-01-01' AND e.start_date < '2020-01-01';

-- =========================================================
-- Detalle clinico, para los rankings
-- Una fila por diagnostico, procedimiento o medicamento de cada consulta
-- =========================================================

CREATE TABLE analytics.fact_clinical_detail AS
SELECT c.encounter_id, 'Diagnostico' AS item_type, t.description, 0::numeric AS cost
FROM public.conditions c
JOIN public.condition_types t ON t.code = c.code
JOIN analytics.fact_encounters f ON f.encounter_id = c.encounter_id
UNION ALL
SELECT p.encounter_id, 'Procedimiento', t.description, p.cost
FROM public.procedures p
JOIN public.procedure_types t ON t.code = p.code
JOIN analytics.fact_encounters f ON f.encounter_id = p.encounter_id
UNION ALL
SELECT m.encounter_id, 'Medicamento', t.description, m.total_cost
FROM public.medications m
JOIN public.medication_types t ON t.code = m.code
JOIN analytics.fact_encounters f ON f.encounter_id = m.encounter_id;

-- =========================================================
-- Claves (Metabase las usa para detectar las relaciones)
-- =========================================================

ALTER TABLE analytics.dim_date         ADD PRIMARY KEY (date_key);
ALTER TABLE analytics.dim_patient      ADD PRIMARY KEY (patient_id);
ALTER TABLE analytics.dim_provider     ADD PRIMARY KEY (provider_id);
ALTER TABLE analytics.dim_organization ADD PRIMARY KEY (organization_id);
ALTER TABLE analytics.dim_payer        ADD PRIMARY KEY (payer_id);

ALTER TABLE analytics.fact_encounters
    ADD PRIMARY KEY (encounter_id),
    ADD FOREIGN KEY (date_key)        REFERENCES analytics.dim_date (date_key),
    ADD FOREIGN KEY (patient_id)      REFERENCES analytics.dim_patient (patient_id),
    ADD FOREIGN KEY (provider_id)     REFERENCES analytics.dim_provider (provider_id),
    ADD FOREIGN KEY (organization_id) REFERENCES analytics.dim_organization (organization_id),
    ADD FOREIGN KEY (payer_id)        REFERENCES analytics.dim_payer (payer_id);

ALTER TABLE analytics.fact_clinical_detail
    ADD FOREIGN KEY (encounter_id) REFERENCES analytics.fact_encounters (encounter_id);

CREATE INDEX idx_detail_encounter ON analytics.fact_clinical_detail (encounter_id);
