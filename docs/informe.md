# Informe técnico — HealthCost Analytics

TP Final · Bootcamp Data & Cloud — Equipo: `[completar nombres]`
Repositorio: https://github.com/Monter89/healthcost-analytics

> **Convención:** los valores entre `[ ]` se completan tras las corridas finales
> (Notebook 01/02 y despliegue AWS). No estimar resultados sin evidencia del run.

## 1. Resumen ejecutivo

Se construyó un pipeline end-to-end que toma 8 tablas clínicas sintéticas de **Synthea**
(pacientes, encuentros, condiciones, procedimientos, medicamentos, prestadores,
organizaciones y pagadores), las limpia con **Python/Pandas**, las publica en
**PostgreSQL 16**, las remodela en estrella (`fact_encounters` + 5 dimensiones) y las
expone en **Metabase** (4 pestañas ejecutivas/operativas + 1 pestaña bonus de ML).
La infraestructura corre con **Docker Compose** en local y está diseñada para desplegarse en **AWS**
(EC2 para BI, RDS PostgreSQL 16 como BD administrada y S3 privado como Data Lake
`raw/` + `clean/`).

Resultados principales: `[completar con 3-5 KPIs reales tras Notebook 01: full_cost,
costo paciente, top pagadores, tendencia mensual]`. Segmentación ML (bonus):
`[completar: k elegido, silueta, nombre/tamaño de segmentos]`.

## 2. Fuente de datos

La base representa la actividad clínica y de cobertura de pacientes sintéticos de Massachusetts, generada con Synthea. Registra quién se atiende, con qué profesional y en qué organización, qué aseguradora cubre la atención y qué diagnósticos, procedimientos y medicamentos surgen de cada consulta. La tabla central es encounters, con 53.346 consultas de 1.171 pacientes.

Hay una relación N:N entre pacientes y profesionales, resuelta mediante encounters: existen 2.991 pares distintos, un paciente llega a atenderse con 6 profesionales y un profesional llega a atender a 70 pacientes.

Synthea (generador de pacientes sintéticos; no contiene PHI real). Copia local en
`raw_data/*.csv` — **no versionada** (ver `.gitignore`); respaldo cloud en S3 `raw/`.

| Tabla | Filas | Clave / relaciones |
|---|---|---|
| `organizations` | 1.119 | `organization_id` |
| `providers` | 5.855 | `provider_id`; FK `organization_id` |
| `payers` | 10 | `payer_id` |
| `patients` | 1.171 | `patient_id` |
| `encounters` | 53.346 | `encounter_id`; FK a `patient_id`, `organization_id`, `provider_id`, `payer_id` |
| `conditions` | 8.376 | `id` surrogate; FK a `patient_id`, `encounter_id` |
| `procedures` | 34.981 | `id` surrogate; FK a `patient_id`, `encounter_id` |
| `medications` | 42.989 | `id` surrogate; FK a `patient_id`, `payer_id`, `encounter_id` |

## 3. ETL y limpieza — Notebook 01 (`notebooks/01_limpieza_etl.ipynb`)

Reglas aplicadas y justificadas en el notebook:

1. **Renombre** a `snake_case` inglés consistente con `sql/01_schema_public.sql`
   (`Id → organization_id`, `START → start_ts`, `TOTALCOST → total_cost`, etc.).
2. **Tipos**: fechas ISO con sufijo `Z` → `datetime` naive (UTC); costos/base_cost con
   coerción numérica (`errors="coerce"`); ZIP como texto `zfill(5)`; `code` como texto.
3. **Texto**: se quitan los dígitos pegados a nombres de pacientes y prestadores (no a
   organizaciones, donde los sufijos son legítimos). Donde Synthea reemplazó una coma
   por un doble espacio se restituye la coma. Se elimina el sufijo semántico final
   entre paréntesis de las descripciones y, para cada code, se unifica la descripción
   a la más frecuente. En medications, las 5 filas con stop anterior a start quedan
   con stop en NULL, y en organizations.phone se conserva solo el primer número
   cuando vienen dos. También se hace strip y los textos vacíos pasan a null.
4. **Privacidad**: se descartan `SSN`, `DRIVERS`, `PASSPORT` de `patients` (no ingresan a BD).
5. **Claves/duplicados**: PKs sin duplicar; eventos sin PK (`conditions/procedures/medications`)
   reciben surrogate `id IDENTITY` en PostgreSQL.
6. **Integridad**: chequeo de FKs (huérfanos paciente/proveedor/organización/pagador) antes de cargar.
7. **Calidad**: además de costos negativos, payer_coverage > total_claim_cost y huérfanos,
   se registran como advertencia los stop < start en medications y conditions, los 178
   encuentros de más de 30 días y los 371 duplicados (que se conservan). También se
   informa el porcentaje de filas donde total_claim_cost coincide con el costo base (100 %).

Salida: `clean_data/<tabla>.csv` (8 archivos, no versionados) y carga a `public`
vía SQLAlchemy (`to_sql`, orden: organizations → payers → patients → providers →
encounters → conditions/procedures/medications, por las FK).

## 4. Modelo de datos

### 4.1 `public` (transaccional/limpieza)
DDL: `sql/01_schema_public.sql`. 8 tablas espejo de los CSV limpios, con FK e índices
por paciente/fecha/pagador/organización. Se auto-aplica al levantar Docker
(montado en `/docker-entrypoint-initdb.d`).

### 4.2 `analytics` (estrella)
DDL + población: `sql/02_schema_analytics.sql` — se ejecuta **después** del ETL.

- `fact_encounters` (una fila por encuentro): total_claim_cost, procedures_cost,
  medications_cost, full_cost (costo base + procedimientos + medicación, agregados
  por encuentro antes del join para no duplicar filas), payer_coverage_total,
  patient_cost_base y duration_minutes (NULL cuando la duración supera 30 días),
  más las claves a las cinco dimensiones.
- `dim_date`: serie 1900-01-01 a 2035-12-31 (`year/month/quarter/weekday/is_weekend`).
- `dim_patient` (+ `is_deceased` derivado de `deathdate`), `dim_provider`,
  `dim_organization`, `dim_payer`.
- `patient_segments`: salida del ML (vacía hasta correr el Notebook 02).
- Vistas de apoyo: `vw_monthly_kpis`, `vw_cost_by_payer`.

Validación: `count(fact_encounters) = count(public.encounters)`: 53.346 en ambas tablas, coinciden.

La relación N:N entre pacientes y prestadores, organizaciones y pagadores se resuelve
en encounters, que funciona como tabla puente: un paciente se atiende con hasta 6
prestadores y un prestador atiende hasta 70 pacientes. Cada encuentro lleva las
cuatro claves foráneas.

### 4.3 Primeros hallazgos

El costo de un encuentro casi no está en el encuentro mismo. Sumando el costo base, los procedimientos y la medicación, el total es de 279.457.727,77. De ese total, 172.482.994,41 corresponden a procedimientos (61,7 %), 100.106.420,41 a medicación (35,8 %) y apenas 6.868.312,95 al costo base del encuentro (2,5 %). Como total_claim_cost coincide con el costo base, usarlo como costo del encuentro subestima el gasto real unas cuarenta veces.

Entre 2011 y 2017 la actividad es estable: entre 2.890 y 3.178 encuentros por año, con un ticket promedio de entre 5.800 y 6.200. En 2018 el costo baja a 16,2 M (ticket de 5.243) y en 2019 a 14,6 M (ticket de 5.014), principalmente por procedimientos. No se observa una estacionalidad marcada: los encuentros van de 1.979 en febrero a 2.470 en diciembre, sumando 2011–2019.

## 5. BI — Metabase

Conexión a PostgreSQL (`analytics` preferentemente; host `postgres-db` dentro de Docker
local / endpoint RDS en EC2). Cuatro pestañas con filtros globales
(período, organización, pagador, tipo de encuentro, especialidad):

1. **KPIs Ejecutivos**: costo total, cobertura pagador, costo paciente (patient_cost_base, solo el costo base del encuentro), ticket promedio, encuentros y pacientes únicos.
2. **Operación y Tendencias**: serie mensual, mix por `encounter_class`, duración promedio, fin de semana.
3. **Clínico y Rankings**: motivos de encuentro (`reason_description`), providers/organizations top, condiciones frecuentes.
4. **Cobertura y Geografía**: costo por pagador y % cubierto, mapas por ciudad/estado (`lat/lon`).

(Bonus) **Segmentación**: pacientes por segmento ML con costo/utilización por perfil.

Capturas: `[pegar screenshots de cada pestaña]`

## 6. Machine Learning (bonus) — Notebook 02

Segmentación **K-Means** sobre features por paciente agregados desde
`encounters/conditions/procedures/medications` (conteos, costo total/promedio,
cobertura, gasto a cargo del paciente, diversidad de prestadores, antigüedad,
distintas condiciones/medicamentos, edad). Pipeline: imputación 0 → `StandardScaler`
→ K-Means (k=4, `random_state=42`) → silueta → nombres de segmento por ranking de
costo/utilización. Persistencia: `clean_data/patient_segments.csv` +
`analytics.patient_segments`.
[pendiente: revisar el notebook 02 para usar full_cost e imputar con 0 antes de completar los resultados]

Resultados: `[completar: silueta, sizes, costo medio y perfil por segmento + limitaciones]`.

## 7. Infraestructura y despliegue

| Capa | Local | AWS (diseñado) |
|---|---|---|
| Contenedores | `docker compose up -d` (Postgres 16, pgAdmin `:8080`, Metabase `:4000`) | EC2 (Amazon Linux 2023) + Docker Compose; SG: 22, 4000, 8080 |
| BD | Volumen `postgres_data` | RDS PostgreSQL 16 (`public` + `analytics`); SG RDS: 5432 solo desde SG EC2 / IP del equipo para el ETL |
| Data Lake | `raw_data/` + `clean_data/` (no versionados) | S3 privado: `raw/` (originales) y `clean/` (salida ETL) |
| Secretos | `.env` (ignorado por Git) | Variables de entorno en EC2; IAM rol/instance profile, sin claves en el repo |

Acceso final: Metabase `http://[IP-EC2]:4000` · pgAdmin `http://[IP-EC2]:8080`.

## 8. Cómo reproducir

Ver `README.md` § *Ejecución*: (1) `.env` desde `.env.sample`, (2) `docker compose up -d`,
(3) Notebook 01 (carga `public` + ejecuta `02_schema_analytics.sql`),
(4) Notebook 02 (bonus), (5) conectar Metabase a `analytics`.

## 9. Limitaciones y trabajo futuro

- Dataset sintético: patrones y costos **no representan** un sistema de salud real.
- Sin orquestación (Airflow), sin ingesta incremental ni real-time; ETL batch por notebook.
- Sin HTTPS/dominio/IP elástica en la EC2 del MVP; Metabase con BD de aplicación interna en volumen.
- KPIs de `payers` (`qols_avg`, `member_months`, montos cubiertos) son agregados precalculados de Synthea: no se recalculan desde `encounters`.
- total_claim_cost coincide con el costo base en todos los encuentros; el costo real se obtiene con full_cost.
- medications.total_cost es acumulado de todas las dispensas y se atribuye al encuentro donde empezó la receta.
- La cantidad de encuentros es pareja entre 2011 y 2019, aunque el costo baja en 2018 y 2019: antes hay unos 850 encuentros por año y 2020 llega solo hasta abril. Para comparar años conviene filtrar ese rango.
- 4.751 prestadores (81 %) no tienen encuentros registrados.
- Los montos precalculados de prestadores, organizaciones y pagadores no coinciden con el detalle, por eso no se usan para KPIs.
- El dataset no trae cobertura de procedimientos, así que full_cost - payer_coverage_total no equivale a lo que paga el paciente.
- Se asume que medications.payer_coverage es por dispensa y se multiplica por dispenses.
- Futuro: dbt/Airflow, tests de calidad (Great Expectations / SQL asserts), particionado por fecha en `fact_encounters`, modelo supervisado de costo futuro.

## 10. Conclusiones

`[completar: 3-4 líneas — qué se logró vs. propuesta, mayor aprendizaje técnico (p. ej.
modelado estrella / FKs / fechas Synthea) y siguiente paso]`.
