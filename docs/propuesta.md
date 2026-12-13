# Propuesta — HealthCost Analytics

TP Final · Bootcamp Data & Cloud

## 1. Problema

Los datos clínicos y de facturación están dispersos en múltiples tablas operacionales
(pacientes, encuentros, prestaciones, medicamentos, pagadores) sin una vista analítica unificada.

### Preguntas de negocio

KPIs ejecutivos
- ¿Cuánto cuesta realmente atender? **Respondida** en `docs/analisis_dashboard.md` (pestaña 1): los procedimientos son el 61,72 % del `full_cost`, los medicamentos el 35,82 % y la consulta solo el 2,46 %.
- ¿Qué parte del costo se concentra en pocos pacientes? **Respondida** en `docs/analisis_dashboard.md` (pestaña 3): el 10 % de los pacientes de mayor costo reúne el 58 % del total.

Operación y tendencias
- ¿Cómo evolucionan los encuentros y el costo entre 2011 y 2019, el período parejo? **Respondida** en `docs/analisis_dashboard.md` (pestaña 2): la actividad se mantiene entre unos 2.890 y 3.178 encuentros por año y el costo baja de USD 19,6 M en 2016 a USD 14,6 M en 2019.
- ¿Qué tipo de encuentro (`encounter_class`) pesa más en costo que en cantidad? **Respondida** en `docs/analisis_dashboard.md` (pestaña 1): la atención ambulatoria es el 56,8 % del costo con el 39,1 % de los encuentros, al revés que los controles de salud.
- ¿Cuánto dura un encuentro, excluyendo los 178 de más de 30 días? **Parcial:** en el modelo `duration_minutes` queda en NULL para esos 178 casos, pero el dashboard no tiene una tarjeta de duración ni `docs/analisis_dashboard.md` trae ese valor.

Clínico y rankings
- ¿Qué procedimientos, medicamentos y motivos de encuentro generan más costo y no solo más frecuencia? **Respondida** en `docs/analisis_dashboard.md` (pestaña 3): hay top 10 por costo de procedimientos y medicamentos, y de diagnósticos frecuentes.

Cobertura y geografía
- ¿Qué pagadores cubren proporcionalmente más o menos, y cuánto queda sin cobertura registrada? **Respondida** en `docs/analisis_dashboard.md` (pestaña 4): las coberturas públicas cubren entre aproximadamente el 49 % y el 70 % del costo cubrible y las privadas entre el 8 % y el 16 %, con el mayor monto sin cubrir en los encuentros sin seguro.
- ¿Hay diferencias de costo por paciente entre ciudades? **Parcial** en `docs/analisis_dashboard.md` (pestaña 4): hay mapa de ciudades y costo por paciente por condado, pero los condados con pocos pacientes tienen promedios inestables y no permiten conclusiones.

Calidad del sistema
- 4.751 prestadores (81 %) no registran encuentros: ¿qué implica para la capacidad real? **Sin responder:** el dato consta en los controles, pero no hay una tarjeta ni un análisis de capacidad en `docs/analisis_dashboard.md`.
- Los 371 encuentros duplicados se conservan: ¿cuánto costo representan? **Sin responder:** los duplicados se registran en los controles de calidad del Notebook 01, pero su monto no se calculó por separado.

El detalle por tarjeta, con valores de control y lectura, está en `docs/analisis_dashboard.md`; el resumen se desarrolla en `docs/informe.md` (sección c).

## 2. Objetivo general

Construir un pipeline reproducible **Python/Pandas + PostgreSQL 16** que limpie y publique
el dataset clínico sintético **Synthea**, lo modele en estrella para análisis de costos y lo
exponga en **Metabase**, con despliegue contenerizado (**Docker**) y respaldo/cloud en **AWS**
(S3 + RDS + EC2).

### Objetivos específicos

1. ETL reproducible (Notebook 01) de 8 tablas núcleo, con reglas de limpieza y controles de calidad documentados.
2. Modelo en estrella en el esquema `analytics` (`fact_encounters` + `dim_patient`, `dim_provider`, `dim_organization`, `dim_payer`, `dim_date`).
3. Dashboard Metabase en 4 pestañas con filtros globales, y segmentación ML como bonus en el Notebook 02.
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
- Notebook 02: segmentación K-Means de pacientes por costo/utilización, persistida en `analytics.patient_segments`.

### Queda fuera
- Ingesta en tiempo real, orquestación (Airflow), HTTPS/dominio propio e IP elástica (documentados como trabajo futuro).
- Tablas secundarias listadas en §3 y variables clínicas sensibles no necesarias para el análisis de costos.

## 6. Riesgos y decisiones

| Riesgo / decisión | Qué pasó y criterio aplicado |
|---|---|
| CSVs grandes y heterogéneos (tipos/fechas `Z`) | ETL con coerción explícita de tipos, fechas UTC naive, `low_memory=False`. |
| Identificadores sensibles en `patients` (SSN, documentos) | Se descartan en el ETL; no llegan a la BD (ver `01_limpieza_etl.ipynb`). |
| ZIPs como enteros pierden ceros iniciales | ZIP tratado como texto con `zfill(5)`. |
| FK `public` rechaza huérfanos | Control de huérfanos en Notebook 01 antes de cargar `encounters` y tablas de eventos. |
| `total_claim_cost` es solo el costo base del encuentro (en las 53.346 filas coincide con ese costo) y no suma procedimientos ni medicación | Se calcula `full_cost` = consulta + procedimientos + medicamentos, agregando por encuentro antes del join. El costo total real conciliado es USD 279.457.727,77, con los procedimientos en el 61,72 %, los medicamentos en el 35,82 % y la consulta en el 2,46 %. |
| 178 encuentros con stop más de 30 días posterior a start | Se conservan en `public`; en `analytics`, `duration_minutes` queda en NULL, así que quedan fuera de los promedios de duración. |
| 371 encuentros duplicados por paciente, fecha, code y prestador | Se registran en el control de calidad y se conservan, porque tienen identificadores y registros hijos distintos. El monto que representan no se calculó por separado. |
| `medications.payer_coverage` viene por dispensa | La cobertura de medicamentos se calcula multiplicando por `dispenses`, y el porcentaje cubierto se mide solo sobre `coverable_cost` (consulta y medicamentos), porque el dataset no registra cobertura de procedimientos. Si ese supuesto por dispensa no valiera, el % cubierto cambiaría. |
| `payer_coverage > total_claim_cost` | Reporte de calidad; el dato fuente no se altera. |
| Credenciales en el repo | `.env` ignorado por Git; `.env.sample` con placeholders alfanuméricos. |

## 7. Criterios de aceptación

- [x] Notebook 01 corre de punta a punta y genera `clean_data/` + carga `public` sin error.
- [x] `sql/02_schema_analytics.sql` puebla `analytics` (conteo de `fact_encounters` = `public.encounters`).
- [x] Metabase conectado a PostgreSQL muestra las 4 pestañas (ver `docs/analisis_dashboard.md`).
- [x] `docker compose up -d` levanta los 3 servicios en local, y el dashboard sobrevive a un `docker compose down` sin `-v` seguido de `up -d`.
- [ ] Acceso en EC2 por `:4000`. `[completar: IP o dominio]`
- [x] (Bonus) Notebook 02 genera los segmentos y los persiste en `analytics.patient_segments`.

## 8. Cronograma tentativo

| Semana | Entregable |
|---|---|
| 1 | EDA + Notebook 01 (limpieza) + `01_schema_public.sql` |
| 2 | `02_schema_analytics.sql` (estrella) + carga validada |
| 3 | Metabase (4 pestañas) + Docker Compose |
| 4 | AWS (S3/RDS/EC2) + Notebook 02 (bonus) + informe final |
