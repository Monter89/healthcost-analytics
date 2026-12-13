-- CONSULTAS DASHBOARD (HealthCost Analytics)
-- Requisito: haber corrido el notebook 01 (carga el esquema analytics).
-- El esquema analytics se recrea por completo en cada corrida del 01. 
--Si se recarga después de armar el dashboard, hay que re-sincronizar la base en Metabase y verificar que las preguntas sigan funcionando. 
--Las preguntas en SQL nativo no dependen de los identificadores internos.
-- Los valores de control corresponden al dataset synthea_sample_data_csv_apr2020.



-- Pestaña 1: Cuánto cuesta la atención y de qué se compone?
-- Los indicadores "histórico" cubren todo el dataset (1900-abril 2020). 
-- Los de 2011-2019 usan el período con volumen comparable. 
--El % cubierto se calcula sobre consulta y medicamentos: los procedimientos no tienen cobertura registrada.

-- 1. Costo total (histórico)
SELECT SUM(full_cost) AS costo_total
FROM analytics.fact_encounters;

-- 2. Encuentros (histórico)
SELECT COUNT(*) AS encuentros 
FROM analytics.fact_encounters;

-- 3. Pacientes (histórico)
SELECT COUNT(DISTINCT patient_id) AS pacientes 
FROM analytics.fact_encounters;

-- 4. Costo promedio por encuentro (histórico)
SELECT ROUND(AVG(full_cost), 0) AS costo_prom_encuentro 
FROM analytics.fact_encounters;

-- 5. % de consulta y medicamentos cubierto (histórico)
SELECT ROUND(100 * SUM(payer_coverage_total) / SUM(coverable_cost), 1) AS pct_cubierto
FROM analytics.fact_encounters;


-- 6. KPIs 2011-2019

SELECT SUM(f.full_cost) AS costo,
       COUNT(*) AS encuentros,
       COUNT(DISTINCT f.patient_id) AS pacientes,
       ROUND(AVG(f.full_cost), 0) AS costo_prom_encuentro,
       ROUND(100 * SUM(f.payer_coverage_total) / SUM(f.coverable_cost), 1) AS pct_cubierto
FROM analytics.fact_encounters f
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo;


-- 7. Composición del costo (histórico)

SELECT 'Consulta' AS componente, SUM(base_encounter_cost) AS costo FROM analytics.fact_encounters
UNION ALL
SELECT 'Procedimientos', SUM(procedures_cost) FROM analytics.fact_encounters
UNION ALL
SELECT 'Medicamentos', SUM(medications_cost) FROM analytics.fact_encounters;

-- 8. Encuentros vs costo por tipo de atención (2011-2019)

SELECT f.encounter_class_name AS tipo,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_encuentros,
       ROUND(100.0 * SUM(f.full_cost) / SUM(SUM(f.full_cost)) OVER (), 1) AS pct_costo
FROM analytics.fact_encounters f
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY pct_costo DESC;


-- Pestaña 2: Cómo evolucionan la actividad y el costo?
-- Entre 2011 y 2019 la actividad es estable (alrededor de 3.000 encuentros por año), pero el costo por encuentro baja en 2018-2019. 
--La caída del costo desde 2016 se concentra en los procedimientos; con este dataset no se puede determinar la causa. 
-- El costo de medicamentos de los últimos años está subestimado: se atribuye al encuentro en que empieza la receta y no incluye todas las dispensas posteriores.

--9. Costo anual en millones (2011-2019)

SELECT d.year AS anio,
       ROUND(SUM(f.full_cost) / 1000000, 1) AS costo_millones
FROM analytics.fact_encounters f
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY 1;


-- 9b. Costo anual por componente (2011-2019), verificación
SELECT d.year AS anio,
       ROUND(SUM(f.base_encounter_cost) / 1000000, 1) AS consulta,
       ROUND(SUM(f.procedures_cost) / 1000000, 1) AS procedimientos,
       ROUND(SUM(f.medications_cost) / 1000000, 1) AS medicamentos
FROM analytics.fact_encounters f
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY 1;

--10. Encuentros por año (2011-2019) 

SELECT d.year AS anio,
       COUNT(*) AS encuentros
FROM analytics.fact_encounters f
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY 1;

-- 11. Costo promedio por encuentro por año

SELECT d.year AS anio,
       ROUND(AVG(f.full_cost), 0) AS costo_prom_encuentro
FROM analytics.fact_encounters f
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY 1;

--12. Encuentros por día según el mes (promedio 2011-2019)

WITH dias AS (
  SELECT month, COUNT(*) AS dias
  FROM analytics.dim_date
  WHERE periodo_parejo
  GROUP BY month
)
SELECT d.month AS mes,
       ROUND(COUNT(*)::numeric / x.dias, 1) AS encuentros_por_dia
FROM analytics.fact_encounters f
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
JOIN dias x ON x.month = d.month
WHERE d.periodo_parejo
GROUP BY d.month, x.dias
ORDER BY 1;

-- 13. Costo por paciente según tramo de edad (2011-2019)

SELECT f.age_group AS edad,
       COUNT(DISTINCT f.patient_id) AS pacientes,
       COUNT(*) AS encuentros,
       SUM(f.full_cost) AS costo,
       ROUND(SUM(f.full_cost) / COUNT(DISTINCT f.patient_id)) AS costo_por_paciente
FROM analytics.fact_encounters f
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY 1;


-- Pestaña 3: ¿Dónde se concentra el costo clínico?

-- Los costos de medicamentos se atribuyen al encuentro en que empiezan. Los diagnósticos
-- no tienen costo, por eso se ordenan por frecuencia.

-- 14. Top 10 procedimientos por costo (2011-2019)
SELECT c.description AS procedimiento,
       COUNT(*) AS registros,
       COUNT(DISTINCT c.encounter_id) AS encuentros,
       SUM(c.cost) AS costo
FROM analytics.fact_clinical_detail c
JOIN analytics.fact_encounters f ON f.encounter_id = c.encounter_id
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE c.item_type = 'Procedimiento' AND d.periodo_parejo
GROUP BY 1
ORDER BY costo DESC
LIMIT 10;

-- 15. Top 10 medicamentos por costo (2011-2019)
SELECT CASE WHEN LENGTH(c.description) > 38
            THEN LEFT(c.description, 35) || '...'
            ELSE c.description END AS medicamento,
       SUM(c.cost) AS costo,
       COUNT(*) AS registros,
       COUNT(DISTINCT c.encounter_id) AS encuentros,
       c.description AS nombre_completo
FROM analytics.fact_clinical_detail c
JOIN analytics.fact_encounters f ON f.encounter_id = c.encounter_id
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE c.item_type = 'Medicamento' AND d.periodo_parejo
GROUP BY c.description
ORDER BY costo DESC
LIMIT 10;

-- 16. Top 10 diagnósticos por frecuencia (2011-2019)
SELECT c.description AS diagnostico,
       COUNT(DISTINCT c.encounter_id) AS encuentros
FROM analytics.fact_clinical_detail c
JOIN analytics.fact_encounters f ON f.encounter_id = c.encounter_id
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE c.item_type = 'Diagnostico' AND d.periodo_parejo
GROUP BY 1
ORDER BY encuentros DESC
LIMIT 10;

-- 17. Concentración del costo por decil de pacientes (2011-2019) Control: decil 1 ≈ 57-58 %
-- El decil 1 es el 10 % de pacientes con mayor costo acumulado.
WITH por_paciente AS (
  SELECT f.patient_id, SUM(f.full_cost) AS costo
  FROM analytics.fact_encounters f
  JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
  WHERE d.periodo_parejo
  GROUP BY 1
), deciles AS (
  SELECT costo, NTILE(10) OVER (ORDER BY costo DESC) AS decil
  FROM por_paciente
)
SELECT decil,
       ROUND(SUM(costo)) AS costo,
       ROUND(100 * SUM(costo) / SUM(SUM(costo)) OVER (), 1) AS pct_del_total
FROM deciles
GROUP BY decil
ORDER BY decil;

-- 18. Top 10 organizaciones por costo (2011-2019)
SELECT o.name AS organizacion,
       COUNT(*) AS encuentros,
       SUM(f.full_cost) AS costo,
       ROUND(AVG(f.full_cost)) AS costo_prom_encuentro
FROM analytics.fact_encounters f
JOIN analytics.dim_organization o ON o.organization_id = f.organization_id
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY costo DESC
LIMIT 10;

-- 19. Pacientes vs encuentros según uso (2011-2019)
-- Los cortes son una suposición: ajustarlos si la distribución queda en una sola barra.
WITH x AS (
  SELECT f.patient_id, COUNT(*) AS n
  FROM analytics.fact_encounters f
  JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
  WHERE d.periodo_parejo
  GROUP BY 1
)
SELECT CASE WHEN n <= 10 THEN '1 a 10'
            WHEN n <= 20 THEN '11 a 20'
            WHEN n <= 30 THEN '21 a 30'
            WHEN n <= 50 THEN '31 a 50'
            ELSE 'más de 50' END AS encuentros_por_paciente,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_pacientes,
       ROUND(100.0 * SUM(n) / SUM(SUM(n)) OVER (), 1) AS pct_encuentros
FROM x
GROUP BY 1
ORDER BY MIN(n);


-- Pestaña 4: ¿Quién paga y dónde están los pacientes?
-- La cobertura se calcula sobre consulta y medicamentos: los procedimientos no tienen
-- cobertura registrada en el dataset.

-- 20. % cubierto por aseguradora (2011-2019)
-- Referencia sobre todo el histórico: Medicaid y BCBS ≈ 70 %, Dual ≈ 49 %, privados 8-16 %, NO_INSURANCE 0 %.
-- En el período puede variar unos puntos: anotar lo que dé.
SELECT p.name AS aseguradora,
       p.payer_type AS tipo,
       ROUND(100 * SUM(f.payer_coverage_total) / NULLIF(SUM(f.coverable_cost), 0), 1) AS pct_cubierto,
       ROUND(SUM(f.coverable_cost - f.payer_coverage_total)) AS monto_no_cubierto
FROM analytics.fact_encounters f
JOIN analytics.dim_payer p ON p.payer_id = f.payer_id
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1, 2
ORDER BY pct_cubierto DESC;


-- 20b. Monto no cubierto por aseguradora (2011-2019)
SELECT p.name AS aseguradora,
       ROUND(SUM(f.coverable_cost - f.payer_coverage_total)) AS monto_no_cubierto
FROM analytics.fact_encounters f
JOIN analytics.dim_payer p ON p.payer_id = f.payer_id
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY monto_no_cubierto DESC;


-- 21. Costo según tipo de cobertura (2011-2019)
SELECT p.payer_type AS tipo,
       COUNT(*) AS encuentros,
       SUM(f.full_cost) AS costo
FROM analytics.fact_encounters f
JOIN analytics.dim_payer p ON p.payer_id = f.payer_id
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY costo DESC;


-- 22. Costo por paciente según condado (2011-2019)
       COUNT(DISTINCT pa.patient_id) AS pacientes,
       COUNT(*) AS encuentros,
       SUM(f.full_cost) AS costo,
       ROUND(SUM(f.full_cost) / COUNT(DISTINCT pa.patient_id)) AS costo_por_paciente
FROM analytics.fact_encounters f
JOIN analytics.dim_patient pa ON pa.patient_id = f.patient_id
JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
WHERE d.periodo_parejo
GROUP BY 1
ORDER BY costo_por_paciente DESC;

-- 23. Pacientes por ciudad (2011-2019)
SELECT INITCAP(pa.city) AS ciudad,
       AVG(pa.lat) AS lat,
       AVG(pa.lon) AS lon,
       COUNT(*) AS pacientes,
       SUM(c.costo) AS costo
FROM analytics.dim_patient pa
JOIN (
  SELECT f.patient_id, SUM(f.full_cost) AS costo
  FROM analytics.fact_encounters f
  JOIN analytics.dim_date d ON d.date_id = f.encounter_date_id
  WHERE d.periodo_parejo
  GROUP BY 1
) c ON c.patient_id = pa.patient_id
GROUP BY 1;



-- Las consultas 24 y 25 además requieren haber corrido el notebook 02 (carga analytics.patient_segments).

-- 24. Pacientes vs costo por segmento (histórico)
SELECT segment_name AS segmento,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_pacientes,
       ROUND(100.0 * SUM(costo_total) / SUM(SUM(costo_total)) OVER (), 1) AS pct_costo
FROM analytics.patient_segments
GROUP BY 1
ORDER BY pct_costo DESC;

-- 25. Detalle por segmento (histórico)
SELECT s.segment_name AS segmento,
       COUNT(*) AS pacientes,
       ROUND(AVG(s.costo_total)) AS costo_medio,
       ROUND(AVG(s.encounter_count), 1) AS encuentros_medio,
       ROUND(100.0 * AVG(p.is_deceased::int), 1) AS pct_fallecidos
FROM analytics.patient_segments s
JOIN analytics.dim_patient p ON p.patient_id = s.patient_id
GROUP BY 1
ORDER BY costo_medio DESC;