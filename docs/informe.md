# Informe técnico — HealthCost Analytics

TP Final · Bootcamp Data & Cloud — Equipo: `[completar nombres]`
Repositorio: HealthCost Analytics. `[pegar link de GitHub]`

> **Convención:** los valores entre `[ ]` se completan tras las corridas finales
> (Notebook 01/02 y despliegue AWS). No estimar resultados sin evidencia del run.

## 1. Resumen ejecutivo

Se construyó un pipeline end-to-end que toma 8 tablas clínicas sintéticas de **Synthea**
(pacientes, encuentros, condiciones, procedimientos, medicamentos, prestadores,
organizaciones y pagadores), las limpia con **Python/Pandas**, las publica en
**PostgreSQL 16**, las remodela en estrella (`fact_encounters` + 5 dimensiones) y las
expone en **Metabase** (4 pestañas ejecutivas/operativas + 1 pestaña bonus de ML).
La infraestructura corre con **Docker Compose** en local y está desplegada en **AWS**
(EC2 para BI, RDS PostgreSQL 16 como BD administrada y S3 privado como Data Lake
`raw/` + `clean/`).

Resultados principales: `[completar con 3-5 KPIs reales tras Notebook 01: total_claim_cost,
costo paciente, top pagadores, tendencia mensual]`. Segmentación ML (bonus):
`[completar: k elegido, silueta, nombre/tamaño de segmentos]`.

## 2. Fuente de datos

Synthea (generador de pacientes sintéticos; no contiene PHI real). Copia local en
`raw_data/*.csv` — **no versionada** (ver `.gitignore`); respaldo cloud en S3 `raw/`.

| Tabla | Filas (copia local) | Clave / relaciones |
|---|---|---|
| `organizations` | ~1.119 | PK `Id` |
| `providers` | ~5.855 | FK → `organizations.Id` |
| `payers` | 10 | PK `Id` |
| `patients` | ~1.171 | PK `Id` |
| `encounters` | ~53.346 | FK → patients, organizations, providers, payers |
| `conditions` | ~8.376 | FK → patients, encounters (sin PK propia) |
| `procedures` | ~34.981 | FK → patients, encounters |
| `medications` | ~42.989 | FK → patients, payers, encounters |

## 3. ETL y limpieza — Notebook 01 (`notebooks/01_limpieza_etl.ipynb`)

Reglas aplicadas y justificadas en el notebook:

1. **Renombre** a `snake_case` inglés consistente con `sql/01_schema_public.sql`
   (`Id → organization_id`, `START → start_ts`, `TOTALCOST → total_cost`, etc.).
2. **Tipos**: fechas ISO con sufijo `Z` → `datetime` naive (UTC); costos/base_cost con
   coerción numérica (`errors="coerce"`); ZIP como texto `zfill(5)`; `code` como texto.
3. **Texto**: `strip` en strings; nulos de texto vacío → `NaN/null` (ej. `reason_*` en encuentros `wellness`).
4. **Privacidad**: se descartan `SSN`, `DRIVERS`, `PASSPORT` de `patients` (no ingresan a BD).
5. **Claves/duplicados**: PKs sin duplicar; eventos sin PK (`conditions/procedures/medications`)
   reciben surrogate `id IDENTITY` en PostgreSQL.
6. **Integridad**: chequeo de FKs (huérfanos paciente/proveedor/organización/pagador) antes de cargar.
7. **Calidad**: costos negativos, `stop < start`, `payer_coverage > total_claim_cost`,
   nulos por tabla → `clean_data/data_quality_report.csv`.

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

- `fact_encounters` (grano: 1 por encuentro): `total_claim_cost`, `payer_coverage`,
  `patient_cost = total - payer_coverage`, `duration_minutes`, FKs a las 5 dimensiones.
- `dim_date`: serie 1900-01-01 a 2035-12-31 (`year/month/quarter/weekday/is_weekend`).
- `dim_patient` (+ `is_deceased` derivado de `deathdate`), `dim_provider`,
  `dim_organization`, `dim_payer`.
- `patient_segments`: salida del ML (vacía hasta correr el Notebook 02).
- Vistas de apoyo: `vw_monthly_kpis`, `vw_cost_by_payer`.

Validación: `count(fact_encounters) = count(public.encounters)` →
`[completar: ok / diferencia]`.

## 5. BI — Metabase

Conexión a PostgreSQL (`analytics` preferentemente; host `postgres-db` dentro de Docker
local / endpoint RDS en EC2). Cuatro pestañas con filtros globales
(período, organización, pagador, tipo de encuentro, especialidad):

1. **KPIs Ejecutivos**: costo total, cobertura pagador, costo paciente, ticket promedio, encuentros y pacientes únicos.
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

Resultados: `[completar: silueta, sizes, costo medio y perfil por segmento + limitaciones]`.

## 7. Infraestructura y despliegue

| Capa | Local | AWS |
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
- Futuro: dbt/Airflow, tests de calidad (Great Expectations / SQL asserts), particionado por fecha en `fact_encounters`, modelo supervisado de costo futuro.

## 10. Conclusiones

`[completar: 3-4 líneas — qué se logró vs. propuesta, mayor aprendizaje técnico (p. ej.
modelado estrella / FKs / fechas Synthea) y siguiente paso]`.
