# Informe técnico — HealthCost Analytics

TP Final · Bootcamp Data & Cloud — Equipo: `[completar nombres]`
Repositorio: https://github.com/Monter89/healthcost-analytics

> **Convención:** las cifras del dashboard y de la segmentación provienen de `docs/analisis_dashboard.md`, donde están los valores de control y la lectura de cada tarjeta. Los valores entre `[ ]` corresponden a datos que todavía no existen (nombres, enlaces, infraestructura, capturas) y se completan al cierre.

## Resumen ejecutivo

Se construyó un pipeline que toma 8 tablas clínicas sintéticas de Synthea (pacientes, encuentros, condiciones, procedimientos, medicamentos, prestadores, organizaciones y pagadores), las limpia con Python/Pandas, las publica en PostgreSQL 16, las remodela en estrella y las expone en Metabase en 4 pestañas. Como bonus, el Notebook 02 segmenta a los pacientes con K-Means y persiste el resultado en `analytics.patient_segments`.

El costo total conciliado entre `public` y `analytics` es USD 279.457.727,77 para 53.346 encuentros. La mayor parte no está en la consulta sino en los procedimientos y los medicamentos, y el gasto está muy concentrado en una parte de los pacientes.

## a) De qué trata la base

La base representa la actividad clínica y de cobertura de pacientes sintéticos de Massachusetts, generada con Synthea. Registra quién se atiende, con qué profesional y en qué organización, qué aseguradora cubre la atención y qué diagnósticos, procedimientos y medicamentos surgen de cada consulta. La tabla central es `encounters`, con 53.346 consultas de 1.171 pacientes.

Hay una relación N:N entre pacientes y profesionales, resuelta mediante `encounters`: existen 2.991 pares distintos, un paciente llega a atenderse con 6 profesionales y un profesional llega a atender a 70 pacientes.

Synthea es un generador de pacientes sintéticos; no contiene datos reales de salud. La copia local está en `raw_data/*.csv` y no se versiona. El respaldo en S3 queda como `[completar: verificar el respaldo en S3 raw/]`.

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

## b) Criterios del modelo

El criterio general fue separar dos capas: `public` conserva los CSV limpios con sus claves y relaciones, y `analytics` resuelve el costo por encuentro y las dimensiones para consultar. En `analytics`, cada encuentro es una fila, y los eventos clínicos se agregan antes de unirlos para no duplicar filas ni montos.

### Limpieza y carga — Notebook 01 (`notebooks/01_limpieza_etl.ipynb`)

Reglas aplicadas en el notebook:

1. **Renombre** a `snake_case` consistente con `sql/01_schema_public.sql` (`Id → organization_id`, `START → start_ts`, `TOTALCOST → total_cost`, etc.).
2. **Tipos:** fechas ISO con sufijo `Z` a `datetime` naive (UTC); costos con coerción numérica (`errors="coerce"`); ZIP como texto con `zfill(5)`; `code` como texto.
3. **Texto:** se quitan los dígitos pegados a nombres de pacientes y prestadores (no a organizaciones, donde los sufijos son legítimos). Donde Synthea reemplazó una coma por un doble espacio se restituye la coma. Se elimina el sufijo semántico final entre paréntesis de las descripciones y, para cada código, se unifica la descripción a la más frecuente. En `medications`, las 5 filas con stop anterior a start quedan con stop en NULL, y en `organizations.phone` se conserva solo el primer número cuando vienen dos. También se hace strip y los textos vacíos pasan a null.
4. **Privacidad:** se descartan `SSN`, `DRIVERS` y `PASSPORT` de `patients`; no ingresan a la base.
5. **Claves y duplicados:** las claves naturales no tienen duplicados. `conditions`, `procedures` y `medications`, que no traen clave propia, reciben un `id` surrogate en PostgreSQL. Los 371 encuentros duplicados por paciente, fecha, código y prestador se conservan porque tienen identificadores y registros hijos distintos; quedan registrados en los controles de calidad.
6. **Integridad:** antes de cargar se chequea que toda clave foránea tenga su fila padre (huérfanos de paciente, prestador, organización y pagador).
7. **Calidad:** además de costos negativos, `payer_coverage > total_claim_cost` y huérfanos, se registran como advertencia los stop anteriores a start en `medications` y `conditions`, los 178 encuentros de más de 30 días y los duplicados conservados. También se informa que en el 100 % de las filas `total_claim_cost` coincide con el costo base del encuentro.

La salida son los CSV limpios en `clean_data/` (no versionados) y la carga en `public` vía SQLAlchemy, en orden de las claves foráneas: organizations, payers, patients, providers, encounters y, al final, conditions, procedures y medications.

### Modelo `analytics`

El DDL y la población están en `sql/02_schema_analytics.sql` y se ejecutan después de la carga en `public`.

- `fact_encounters` (una fila por encuentro): `full_cost` es la suma del **costo de la consulta** (`total_claim_cost`, que en este dataset coincide con el costo base del encuentro), los **procedimientos** (`SUM(base_cost)` por encuentro) y los **medicamentos** (`SUM(total_cost)` por encuentro). Los dos últimos componentes se agregan por `encounter_id` antes del join, porque cada encuentro tiene muchas filas de procedimientos y de medicamentos.
- Columnas derivadas en `fact_encounters`: `coverable_cost`, que suma solo consulta y medicamentos (los procedimientos no tienen cobertura registrada en el dataset); `payer_coverage_total`, que suma la cobertura del encuentro y la de medicamentos multiplicando `payer_coverage` por `dispenses`; `patient_cost_base`, que es `total_claim_cost - payer_coverage` del encuentro; `duration_minutes`, en NULL cuando el encuentro supera los 30 días; `age_group`, el tramo de edad del paciente a la fecha del encuentro (0 a 17, 18 a 39, 40 a 64, 65 o más); y `encounter_class_name`, el tipo de encuentro traducido para el dashboard (por ejemplo, `emergency` como Emergencia e `inpatient` como Internación).
- `fact_clinical_detail`: una fila por ítem clínico del encuentro (diagnóstico con costo 0, procedimiento con `base_cost` y medicamento con `total_cost`), enlazada por `encounter_id`. Sirve para los rankings por descripción sin volver a unir tablas de eventos.
- Dimensiones: `dim_patient` (con `is_deceased` derivado de `deathdate`), `dim_provider`, `dim_organization`, `dim_payer` (con `payer_type` derivado del pagador: Público, Privado o Sin seguro) y `dim_date`, con la serie de fechas de 1900-01-01 a 2035-12-31 y la marca `periodo_parejo` para 2011-2019.
- `patient_segments`: la crea este esquema y la llena el Notebook 02 (ver la sección de segmentación). Queda vacía hasta que ese notebook corre.
- Vistas de apoyo: `vw_monthly_kpis` y `vw_cost_by_payer`.

### Conciliación entre `public` y `analytics`

Al cerrar el ETL se comparan los totales de `public` contra el modelo `analytics`. La diferencia tiene que dar 0, y dio 0 en los conceptos controlados:

| Concepto | Valor conciliado | Diferencia |
|---|---:|---:|
| Encuentros | 53.346 | 0 |
| Costo total (`full_cost`) | USD 279.457.727,77 | 0 |
| Filas de detalle clínico | 86.346 | 0 |

Que el costo del encuentro casi no esté en el propio encuentro es el hallazgo central del modelo: del total, los procedimientos son el 61,72 %, los medicamentos el 35,82 % y la consulta solo el 2,46 %. Usar `total_claim_cost` como costo del encuentro subestimaría el gasto por un factor cercano a cuarenta, porque ese campo es únicamente el costo base.

## c) Criterios del dashboard

El dashboard de Metabase consulta el esquema `analytics`. Las consultas de cada tarjeta están en `metabase/consultas_dashboard.sql`, y los valores de control junto con la lectura de cada tarjeta están en `docs/analisis_dashboard.md`; en esta sección solo se resume el criterio y lo que se lee, sin repetir esas tablas.

Criterios generales:

- **Dos períodos.** El *histórico* es todo el dataset (1900 a abril de 2020) y se usa para los totales. El *comparable* es 2011-2019, marcado con `periodo_parejo` en `dim_date`, y se usa para series, rankings y cobertura: antes de 2011 hay unos 850 encuentros por año y 2020 llega solo hasta abril, así que comparar años fuera de ese rango mezclaría volumen con comportamiento. En 2011-2019 el total es USD 159.547.862,03 en 27.478 encuentros.
- **Moneda.** Los costos están en dólares estadounidenses (USD), según la documentación de Cost Data de Synthea (https://github-wiki-see.page/m/synthetichealth/synthea/wiki/Cost-Data).
- **Costo y cobertura.** El costo es `full_cost`. El porcentaje cubierto se calcula sobre `coverable_cost` (consulta y medicamentos), porque el dataset no registra cobertura de procedimientos. El costo de medicamentos es acumulado (todas las dispensas) y se atribuye al encuentro en que empieza la receta.

### Pestaña 1 · ¿Cuánto cuesta la atención y de qué se compone?

Tarjetas: costo total, encuentros, pacientes, costo por encuentro y % cubierto; composición del costo; y encuentros vs. costo por tipo de atención. Los totales son históricos y el cruce por tipo trabaja en 2011-2019.

Lectura: los procedimientos concentran casi dos tercios del costo y la consulta menos del 3 %. El tipo de atención reparte distinto cantidad y costo: la ambulatoria concentra el 56,8 % del costo con el 39,1 % de los encuentros, mientras que los controles de salud son el 29,4 % de los encuentros y solo el 12,2 % del costo. Urgencia, internación y emergencia suman el 13,3 % de los encuentros y el 18,2 % del costo.

### Pestaña 2 · ¿Cómo evolucionan la actividad y el costo? (2011-2019)

Tarjetas: costo anual, encuentros por año y costo por encuentro por año; encuentros por día según el mes; costo por paciente según tramo de edad; y pacientes vs. encuentros según uso.

Lectura: la actividad se mantiene entre unos 2.890 y 3.178 encuentros por año, pero el costo anual baja de USD 19,6 M en 2016 a USD 14,6 M en 2019, alrededor de un 25 %. La baja combina menos encuentros y, sobre todo, un menor costo por encuentro, y se concentra en los procedimientos. Con datos sintéticos no se puede determinar la causa; además, el costo de medicamentos de los últimos años está subestimado porque no incluye todas las dispensas posteriores al corte. Por edad, quienes tienen 65 años o más cuestan por paciente unas 2,5 veces más que los tramos más jóvenes. Hay poca variación entre meses en los encuentros por día.

### Pestaña 3 · ¿Dónde se concentra el costo clínico? (2011-2019)

Tarjetas: top 10 de procedimientos, medicamentos y diagnósticos por costo o frecuencia; porcentaje del costo según decil de pacientes; y top 10 de organizaciones por costo.

Lectura: el costo está muy concentrado en pocos pacientes: el 10 % de mayor costo reúne el 58 % del total y el 20 %, el 77,4 %. En procedimientos encabezan Electrical cardioversion y Subcutaneous immunotherapy, con unos USD 24 M y USD 19 M. En medicamentos mandan tratamientos crónicos de bajo costo unitario, como la simvastatina, porque `total_cost` acumula todas las dispensas. Los diagnósticos más frecuentes son infecciones respiratorias agudas y controles de embarazo normal. Entre organizaciones el costo está repartido: la primera, Hallmark Health System, concentra alrededor del 5 % del total.

### Pestaña 4 · ¿Quién paga y dónde están los pacientes? (2011-2019)

Tarjetas: % cubierto por aseguradora, monto no cubierto por aseguradora y costo según tipo de cobertura; costo por paciente según condado; y mapa de ciudades de residencia.

Lectura: las coberturas públicas cubren entre aproximadamente el 49 % y el 70 % del costo cubrible (consulta y medicamentos), mientras que los seguros privados cubren entre el 8 % y el 16 %. El mayor monto sin cubrir corresponde a los encuentros sin seguro (USD 4,5 M en el período comparable). Los encuentros con cobertura pública son el 34,8 % del total pero explican el 43,2 % del costo. En el mapa se ven 237 ciudades de Massachusetts; en cambio, el costo por paciente por condado hay que leerlo con cuidado, porque condados con pocos pacientes, como Hampshire con 34, tienen promedios inestables.

**Persistencia de Metabase.** Se probó bajar los contenedores con `docker compose down` (sin `-v`) y levantarlos de nuevo con `docker compose up -d`: el dashboard se conservó.

Capturas: `[completar: pegar capturas de cada pestaña]`

## Segmentación de pacientes (bonus)

El Notebook 02 aplica K-Means sobre una matriz por paciente. Se segmentó a los 1.171 pacientes con K-Means (k=4) a partir de nueve variables: cantidad de encuentros, costo total y cantidad de diagnósticos, procedimientos y medicamentos, las cinco primeras en escala logarítmica; proporción de emergencias e internaciones; edad y años de actividad. La silueta es baja (0,29) y la inercia no muestra un codo claro, de modo que los segmentos resumen un continuo de utilización y no grupos naturalmente separados. Aun así, el costo está muy concentrado: el 42 % de los pacientes (segmento de bajo costo) explica el 4,7 % del gasto, mientras que los dos segmentos intermedios, con el 54,5 % de los pacientes, reúnen el 87,1 %. El segmento de mayor costo medio es el más pequeño (41 pacientes; 8,3 % del costo) y es el que mayor proporción de fallecidos registra (46 % de sus pacientes). Como el costo y los encuentros son acumulados en toda la historia de cada paciente, parte de la diferencia entre segmentos refleja los años de historia en el dataset y no solo el nivel de uso.

Los nombres de los segmentos se asignan por ranking de costo medio, así que son etiquetas ordinales. El resultado se persiste en `clean_data/patient_segments.csv` y en `analytics.patient_segments`. La tabla de control de la segmentación está en `docs/analisis_dashboard.md`.

## Limitaciones

- El dataset es sintético: los patrones y los costos no representan un sistema de salud real y no permiten extrapolar a una población real.
- El análisis es descriptivo: describe concentraciones y tendencias, pero no explica las causas del costo ni evalúa la eficiencia de organizaciones o prestadores.
- El costo baja en 2018 y 2019 sin que este dataset permita determinar la causa, y el costo de medicamentos de los años recientes está subestimado porque `total_cost` acumula las dispensas y no incluye las posteriores al corte.
- La edad en `age_group` es el tramo del paciente al momento del encuentro, no su edad actual; un mismo paciente puede aparecer en más de un tramo.
- Algunos condados tienen pocos pacientes (Hampshire, 34), por lo que su costo por paciente es inestable y no admite conclusiones.
- El porcentaje cubierto se calcula sobre consulta y medicamentos: el dataset no registra cobertura de procedimientos, así que no equivale a la parte que paga el paciente sobre el costo completo.

## d) Infraestructura y despliegue

En local, el proyecto corre con Docker Compose (PostgreSQL 16, pgAdmin y Metabase) y los datos quedan en volúmenes; la prueba de persistencia de Metabase se describe en la sección c. El esquema `public` se aplica automáticamente al crear la base desde cero, porque el compose lo monta en el directorio de inicialización de PostgreSQL.

`[completar: despliegue en AWS — EC2 con Docker Compose, RDS PostgreSQL 16, S3 privado y variables de entorno; accesos por IP o dominio]`

## e) Reproducción y acceso

Orden de ejecución: (1) completar `.env` desde `.env.sample`, (2) `docker compose up -d`, (3) Notebook 01, que carga `public` y ejecuta `sql/02_schema_analytics.sql`, (4) Notebook 02, (5) sincronizar la base en Metabase y crear las tarjetas con `metabase/consultas_dashboard.sql`. Si se vuelve a correr el Notebook 01, el esquema `analytics` se recrea y hay que repetir los pasos 4 y 5.

`[completar: enlaces de acceso a Metabase y pgAdmin]`

## f) Conclusiones

`[completar: cierre de 3-4 líneas una vez terminado el despliegue — qué se logró frente a lo propuesto y cuál es el siguiente paso]`
