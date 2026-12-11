# Propuesta — HealthCost Analytics

TP Final · Bootcamp Data & Cloud — Equipo: `[completar nombres]`

## 1. Problema

Los datos clínicos y de facturación están dispersos en múltiples tablas operacionales
(pacientes, encuentros, prestaciones, medicamentos, pagadores) sin una vista analítica unificada.

### Preguntas de negocio

KPIs ejecutivos
- ¿Cuánto cuesta realmente atender? total_claim_cost no incluye procedimientos ni medicación, por eso el costo se calcula como full_cost. Se responde con fact_encounters (full_cost, procedures_cost, medications_cost).
- ¿Qué parte del costo se concentra en pocos pacientes? Se responde agrupando full_cost por paciente.

Operación y tendencias
- ¿Cómo evolucionan los encuentros y el costo entre 2011 y 2019, el período parejo? Se responde con fact_encounters y dim_date.
- ¿Qué tipo de encuentro (encounter_class) pesa más en costo que en cantidad? Se responde comparando su porcentaje de encuentros con su porcentaje de costo.
- ¿Cuánto dura un encuentro, excluyendo los 178 de más de 30 días? Se responde con duration_minutes, que queda en NULL para esos casos.

Clínico y rankings
- ¿Qué procedimientos, medicamentos y motivos de encuentro generan más costo y no solo más frecuencia? Se agrega por encounter_id antes de cruzar tablas, porque conditions, procedures y medications tienen varias filas por encuentro.

Cobertura y geografía
- ¿Qué pagadores cubren proporcionalmente más o menos, y cuánto queda sin cobertura registrada? Se responde con payer_coverage_total y full_cost por pagador.
- ¿Hay diferencias de costo por paciente entre ciudades? Se responde con las ubicaciones de public.patients.

Calidad del sistema
- 4.751 prestadores (81 %) no registran encuentros: ¿qué implica para la capacidad real?
- Los 371 encuentros duplicados se conservan: ¿cuánto costo representan?

Las respuestas y los números van en docs/informe.md.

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

> Volúmenes verificados tras la carga: organizations 1.119, providers 5.855, payers 10,
> patients 1.171, encounters 53.346, conditions 8.376, procedures 34.981, medications 42.989.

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
- El Notebook 01 aplica sql/01_schema_public.sql, carga public y después ejecuta sql/02_schema_analytics.sql. El Notebook 02 va al final. Al crear la base desde cero, Docker también aplica el 01 por initdb.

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
| En el dataset total_claim_cost es igual al costo base del encuentro en las 53.346 filas (no suma procedimientos ni medicación) | Se calcula full_cost = base + procedimientos + medicación, agregando por encuentro antes del join. Costo total real: 279.457.727,77. |
| 178 encuentros con stop más de 30 días posterior a start | Se conservan en public; en analytics la duración queda en NULL. |
| 371 encuentros duplicados por paciente, fecha, code y prestador | Se registran en el control de calidad y se conservan: tienen ids y registros hijos distintos. |
| `payer_coverage > total_claim_cost` | Reporte de calidad; el dato fuente no se altera. |
| Credenciales en el repo | `.env` ignorado por Git; `.env.sample` con placeholders alfanuméricos |

## 7. Criterios de aceptación

- [x] Notebook 01 corre de punta a punta y genera `clean_data/` + carga `public` sin error.
- [x] `sql/02_schema_analytics.sql` puebla `analytics` (conteo de `fact_encounters` = `public.encounters`).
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
