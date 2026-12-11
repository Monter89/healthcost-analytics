-- Tablas para la pestania de prediccion (schema analytics)
-- Se corre despues de 02_analytics.sql

DROP TABLE IF EXISTS analytics.prediccion_2020, analytics.prueba_2019, analytics.regresion,
    analytics.motivos, analytics.pares, analytics.paciente_anio;

-- =========================================================
-- 1. Cuanto gasto cada paciente por anio y en que gasto mas
-- =========================================================

CREATE TABLE analytics.paciente_anio AS
WITH gasto AS (
    SELECT p.patient_id, a.anio, COALESCE(SUM(f.total_cost), 0) AS costo
    FROM public.patients p
    CROSS JOIN generate_series(2011, 2019) AS a (anio)
    LEFT JOIN analytics.fact_encounters f
           ON f.patient_id = p.patient_id AND EXTRACT(YEAR FROM f.date_key) = a.anio
    -- solo los que ya nacieron y siguen vivos al terminar el anio
    WHERE EXTRACT(YEAR FROM p.birth_date) <= a.anio
      AND (p.death_date IS NULL OR EXTRACT(YEAR FROM p.death_date) > a.anio)
    GROUP BY p.patient_id, a.anio
),
detalle AS (
    SELECT f.patient_id, EXTRACT(YEAR FROM f.date_key)::int AS anio,
           CASE
               WHEN d.description ILIKE '%fetal%' OR d.description ILIKE '%fundal%'
                 OR d.description ILIKE '%pregnancy%' OR d.description ILIKE '%childbirth%'
                 OR d.description ILIKE '%cesarean%'   THEN 'Embarazo'
               WHEN d.description ILIKE '%cardioversion%'  THEN 'Arritmia (cardioversión)'
               WHEN d.description ILIKE '%immunotherapy%'  THEN 'Alergia (inmunoterapia)'
               WHEN d.description ILIKE '%chemotherapy%' OR d.description ILIKE '%radiation%' THEN 'Cáncer (quimio y rayos)'
               WHEN d.description ILIKE '%behavioral therapy%' THEN 'Terapia psicológica'
               WHEN d.description ILIKE '%colonoscopy%' OR d.description ILIKE '%polypectomy%' THEN 'Colon (colonoscopía)'
               ELSE 'Otros'
           END AS motivo,
           d.cost
    FROM analytics.fact_clinical_detail d
    JOIN analytics.fact_encounters f ON f.encounter_id = d.encounter_id
    WHERE d.cost > 0
),
motivo AS (
    SELECT DISTINCT ON (patient_id, anio) patient_id, anio, motivo
    FROM detalle
    GROUP BY patient_id, anio, motivo
    ORDER BY patient_id, anio, SUM(cost) DESC
)
SELECT g.patient_id, g.anio, g.costo, COALESCE(m.motivo, 'Otros') AS motivo,
       -- 10% mas caro de ese anio
       ROW_NUMBER() OVER (PARTITION BY g.anio ORDER BY g.costo DESC, g.patient_id)
           <= FLOOR(COUNT(*) OVER (PARTITION BY g.anio) * 0.10) AS es_caro
FROM gasto g
LEFT JOIN motivo m ON m.patient_id = g.patient_id AND m.anio = g.anio;

-- =========================================================
-- 2. Cada paciente con lo que gasto al anio siguiente
-- =========================================================

CREATE TABLE analytics.pares AS
WITH siguiente AS (
    SELECT patient_id, EXTRACT(YEAR FROM date_key)::int AS anio, SUM(total_cost) AS costo
    FROM analytics.fact_encounters
    GROUP BY 1, 2
),
base AS (
    SELECT a.patient_id, a.anio, a.motivo, a.es_caro, a.costo, COALESCE(s.costo, 0) AS costo_sig
    FROM analytics.paciente_anio a
    LEFT JOIN siguiente s ON s.patient_id = a.patient_id AND s.anio = a.anio + 1
    WHERE a.anio <= 2018
)
SELECT *,
       ROW_NUMBER() OVER (PARTITION BY anio ORDER BY costo_sig DESC, patient_id)
           <= FLOOR(COUNT(*) OVER (PARTITION BY anio) * 0.10) AS es_caro_sig
FROM base;

-- =========================================================
-- 3. Regresion lineal: costo del anio siguiente = a + b * costo de este anio
-- Aprende con los anios hasta 2018 y se prueba con 2019
-- =========================================================

CREATE TABLE analytics.regresion AS
SELECT regr_intercept(costo_sig, costo) AS a,
       regr_slope(costo_sig, costo)     AS b,
       COUNT(*)                         AS casos
FROM analytics.pares
WHERE anio <= 2017;

CREATE TABLE analytics.prueba_2019 AS
SELECT p.patient_id, p.costo AS costo_2018, p.costo_sig AS costo_2019,
       (r.a + r.b * p.costo)::numeric(14,2) AS estimado_2019
FROM analytics.pares p, analytics.regresion r
WHERE p.anio = 2018;

-- =========================================================
-- 4. Segun el motivo, cuantas veces el paciente caro vuelve a ser caro
-- =========================================================

CREATE TABLE analytics.motivos AS
SELECT motivo, COUNT(*) AS casos,
       100.0 * AVG(es_caro_sig::int) AS repite,
       CASE WHEN AVG(es_caro_sig::int) >= 0.7 THEN 'Alta'
            WHEN AVG(es_caro_sig::int) >= 0.4 THEN 'Media'
            ELSE 'Baja' END AS alerta
FROM analytics.pares
WHERE es_caro
GROUP BY motivo;

-- =========================================================
-- 5. Prediccion 2020
-- =========================================================

CREATE TABLE analytics.prediccion_2020 AS
SELECT a.patient_id, d.patient_name, a.costo AS costo_2019, a.motivo, a.es_caro,
       m.repite, m.alerta,
       (r.a + r.b * a.costo)::numeric(14,2) AS estimado_2020,
       100.0 * ROW_NUMBER() OVER (ORDER BY a.costo DESC, a.patient_id) / COUNT(*) OVER () AS posicion
FROM analytics.paciente_anio a
CROSS JOIN analytics.regresion r
JOIN analytics.dim_patient d ON d.patient_id = a.patient_id
LEFT JOIN analytics.motivos m ON m.motivo = a.motivo
WHERE a.anio = 2019;
