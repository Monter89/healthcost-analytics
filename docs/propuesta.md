# Propuesta — HealthCost Analytics

TP Final · Bootcamp Data & Cloud — Equipo: `[completar nombres]`

## 1. Problema

Los datos clínicos y de facturación están dispersos en múltiples tablas operacionales
(pacientes, encuentros, prestaciones, medicamentos, pagadores) sin una vista analítica
unificada. Esto impide responder preguntas ejecutivas básicas:

- ¿Cuánto cuesta atender, quién paga y cuánto queda a cargo del paciente?
- ¿Dónde y cómo se concentran los encuentros (tipo, sede, especialidad)?
- ¿Qué pagadores y organizaciones concentran el costo y la actividad?
- ¿Existen perfiles de pacientes de alto costo / alta utilización que ameriten gestión diferenciada?

## 2. Objetivo general

Construir un pipeline reproducible **Python/Pandas + PostgreSQL 16** que limpie y publique
el dataset clínico sintético **Synthea**, lo modele en estrella para análisis de costos y lo
exponga en **Metabase**, con despliegue contenerizado (**Docker**) y respaldo/cloud en **AWS**
(S3 + RDS + EC2).

### Objetivos específicos

1. ETL reproducible (Notebook 01) de 8 tablas núcleo, con reglas de limpieza y controles de calidad documentados.
2. Modelo en estrella en el esquema `analytics` (`fact_encounters` + `dim_patient`, `dim_provider`, `dim_organization`, `dim_payer`, `dim_date`).
3. Dashboard Metabase en 4 pestañas con filtros globales, + 1 pestaña bonus de segmentación ML.
4. Segmentación de pacientes (K-Means, Notebook 02) como valor adicional, con persistencia en `analytics.patient_segments`.
5. Despliegue en AWS EC2 con Docker Compose, BD administrada en RDS PostgreSQL 16 y Data Lake privado en S3.

## 3. Fuente de datos

**Synthea** (pacientes sintéticos, sin datos reales de salud). Se utilizan 8 tablas:

| Tabla | Grano | Uso en el proyecto |
|---|---|---|
| `organizations` | 1 fila por organización | Dimensión de sede |
| `providers` | 1 fila por prestador | Dimensión de prestador |
| `payers` | 1 fila por pagador | Dimensión de cobertura |
| `patients` | 1 fila por paciente | Dimensión de paciente |
| `encounters` | 1 fila por encuentro | **Hecho central** (costo, cobertura, tipo) |
| `conditions` | evento diagnóstico | Contexto clínico (conteos, Notebook 02) |
| `procedures` | evento/práctica | Contexto clínico y costo (Notebook 02) |
| `medications` | prescripción/dispensa | Contexto farmacológico y costo (Notebook 02) |

Quedan fuera (out of scope): `observations`, `supplies`, `devices`, `allergies`,
`imaging_studies`, `careplans`, `immunizations`, `payer_transitions` (alto volumen / sin foco ejecutivo en costo de encuentros).

> Volúmenes observados en la copia local: organizations ~1.119, providers ~5.855, payers 10,
> patients ~1.171, encounters ~53.346, conditions ~8.376, procedures ~34.981, medications ~42.989.
> (`[validar tras corrida del Notebook 01: clean_data/data_quality_report.csv]`)

## 4. Arquitectura propuesta

```mermaid
flowchart LR
    subgraph Local["PC local"]
        CSV["raw_data/*.csv<br/>(Synthea, 8 tablas)"] --> NB1["Notebook 01<br/>ETL Pandas"]
        NB1 --> CLEAN["clean_data/*.csv<br/>(no versionado)"]
        NB1 -->|"SQLAlchemy / psycopg2"| PG1[("PostgreSQL 16<br/>public")]
        PG1 -->|"sql/02_schema_analytics.sql"| PG2[("PostgreSQL 16<br/>analytics ★")]
        NB2["Notebook 02<br/>K-Means"] -->|"patient_segments"| PG2
        CLEAN --> NB2
    end
    subgraph AWS["AWS"]
        S3[("S3 privado<br/>raw/ + clean/")]
        RDS[("RDS PostgreSQL 16<br/>public + analytics")]
        EC2["EC2 + Docker Compose<br/>Metabase :4000 · pgAdmin :8080"]
        EC2 --> RDS
    end
    PG2 -.->|alternativa cloud| RDS
    CSV -.->|"respaldo"| S3
    CLEAN -.->|"respaldo"| S3
    USERS["Usuarios"] --> EC2
```

- **Rutas**: `raw_data/` (originales) → `clean_data/` (ETL) → PostgreSQL `public` → `analytics` (estrella) → Metabase.
- **Orden obligatorio**: `sql/01_schema_public.sql` → Notebook 01 → `sql/02_schema_analytics.sql` → Notebook 02 → dashboards.

## 5. Alcance

### Entra (MVP)
- Limpieza/estandarización con Pandas, carga con SQLAlchemy a PostgreSQL 16.
- Modelo estrella `analytics` e índices para consulta analítica.
- Dashboard Metabase: *KPIs Ejecutivos · Operación y Tendencias · Clínico y Rankings · Cobertura y Geografía*.
- Docker Compose local (PostgreSQL + pgAdmin + Metabase) y despliegue en EC2.
- Documentación: propuesta, informe, README, scripts SQL versionados.

### Bonus
- Notebook 02: segmentación K-Means de pacientes por costo/utilización; 5.ª pestaña en Metabase.

### Queda fuera
- Ingesta en tiempo real, orquestación (Airflow), HTTPS/dominio propio e IP elástica (documentados como trabajo futuro).
- Tablas secundarias listadas en §3 y variables clínicas sensibles no necesarias para el análisis de costos.

## 6. Riesgos y decisiones

| Riesgo / decisión | Mitigación |
|---|---|
| CSVs grandes y heterogéneos (tipos/fechas `Z`) | ETL con coerción explícita de tipos, fechas UTC naive, `low_memory=False` |
| Identificadores sensibles en `patients` (SSN, documentos) | Se descartan en el ETL; no llegan a la BD (ver `01_limpieza_etl.ipynb`) |
| ZIPs como enteros pierden ceros iniciales | ZIP tratado como texto con `zfill(5)` |
| FK `public` rechaza huérfanos | Control de huérfanos en Notebook 01 antes de cargar `encounters` y tablas de eventos |
| Costos inconsistentes (`payer_coverage > total_claim_cost`) | Reporte de calidad; `patient_cost` acotado solo como cálculo, sin alterar el dato fuente |
| Credenciales en el repo | `.env` ignorado por Git; `.env.sample` con placeholders alfanuméricos |

## 7. Criterios de aceptación

- [ ] Notebook 01 corre de punta a punta y genera `clean_data/` + carga `public` sin error.
- [ ] `sql/02_schema_analytics.sql` puebla `analytics` (conteo de `fact_encounters` = `public.encounters`).
- [ ] Metabase conectado a PostgreSQL muestra las 4 pestañas con filtros globales funcionando.
- [ ] `docker compose up -d` levanta los 3 servicios en local; en EC2 se accede por `:4000`.
- [ ] (Bonus) Notebook 02 genera segmentos y los persiste en `analytics.patient_segments`.

## 8. Cronograma tentativo

| Semana | Entregable |
|---|---|
| 1 | EDA + Notebook 01 (limpieza) + `01_schema_public.sql` |
| 2 | `02_schema_analytics.sql` (estrella) + carga validada |
| 3 | Metabase (4 pestañas) + Docker Compose |
| 4 | AWS (S3/RDS/EC2) + Notebook 02 (bonus) + informe final |
