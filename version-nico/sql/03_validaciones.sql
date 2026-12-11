-- Controles del modelo estrella contra la base transaccional (2011 a 2019)
-- Todas las filas tienen que dar diferencia 0

WITH enc AS (
    SELECT * FROM public.encounters
    WHERE start_date >= '2011-01-01' AND start_date < '2020-01-01'
),
origen AS (
    SELECT
        (SELECT COUNT(*) FROM enc) AS consultas,
        (SELECT SUM(total_cost) FROM enc) AS costo_consultas,
        (SELECT SUM(p.cost) FROM public.procedures p JOIN enc USING (encounter_id)) AS costo_procedimientos,
        (SELECT SUM(m.total_cost) FROM public.medications m JOIN enc USING (encounter_id)) AS costo_medicamentos
),
modelo AS (
    SELECT COUNT(*) AS consultas,
           SUM(encounter_cost) AS costo_consultas,
           SUM(procedures_cost) AS costo_procedimientos,
           SUM(medications_cost) AS costo_medicamentos,
           SUM(total_cost) AS costo_total
    FROM analytics.fact_encounters
),
detalle AS (
    SELECT SUM(cost) FILTER (WHERE item_type = 'Procedimiento') AS procedimientos,
           SUM(cost) FILTER (WHERE item_type = 'Medicamento')   AS medicamentos
    FROM analytics.fact_clinical_detail
)
SELECT 'consultas' AS control, o.consultas::numeric AS origen, m.consultas::numeric AS modelo, o.consultas - m.consultas AS diferencia FROM origen o, modelo m
UNION ALL
SELECT 'costo consultas', o.costo_consultas, m.costo_consultas, o.costo_consultas - m.costo_consultas FROM origen o, modelo m
UNION ALL
SELECT 'costo procedimientos', o.costo_procedimientos, m.costo_procedimientos, o.costo_procedimientos - m.costo_procedimientos FROM origen o, modelo m
UNION ALL
SELECT 'costo medicamentos', o.costo_medicamentos, m.costo_medicamentos, o.costo_medicamentos - m.costo_medicamentos FROM origen o, modelo m
UNION ALL
SELECT 'detalle procedimientos', m.costo_procedimientos, d.procedimientos, m.costo_procedimientos - d.procedimientos FROM modelo m, detalle d
UNION ALL
SELECT 'detalle medicamentos', m.costo_medicamentos, d.medicamentos, m.costo_medicamentos - d.medicamentos FROM modelo m, detalle d;

-- Cuanto daria el costo si se juntan las tablas sin sumar antes por consulta
SELECT
    (SELECT SUM(total_cost) FROM analytics.fact_encounters) AS costo_correcto,
    SUM(e.total_cost + COALESCE(p.cost, 0) + COALESCE(m.total_cost, 0)) AS costo_duplicado
FROM public.encounters e
LEFT JOIN public.procedures p  ON p.encounter_id = e.encounter_id
LEFT JOIN public.medications m ON m.encounter_id = e.encounter_id
WHERE e.start_date >= '2011-01-01' AND e.start_date < '2020-01-01';
