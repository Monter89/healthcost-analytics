# Análisis del dashboard · HealthCost Analytics

Este documento describe cada tarjeta del dashboard de Metabase, los valores con que se controló y lo que muestra. Las consultas están en `metabase/consultas_dashboard.sql`.

## Definiciones

- **Datos:** dataset sintético Synthea (`synthea_sample_data_csv_apr2020`), población de Massachusetts, EE. UU.
- **Moneda:** dólares estadounidenses (USD), según la documentación de Synthea (Cost Data).
- **Histórico:** todo el dataset (1900 a abril de 2020). **Período comparable:** 2011-2019, años con volumen estable (alrededor de 3.000 encuentros por año; antes de 2011 hay unos 850 por año y 2020 llega solo hasta abril).
- **Costo (`full_cost`):** costo de la consulta + procedimientos + medicamentos de cada encuentro. Se calcula sin duplicar filas al unir tablas y se conciliaron los totales con la capa `public` (diferencia 0).
- **% cubierto:** parte del costo de consulta y medicamentos que pagan las aseguradoras. Los procedimientos no tienen cobertura registrada en el dataset.
- **Medicamentos:** el costo es acumulado (todas las dispensas) y se atribuye al encuentro en que empieza la receta.
- **Edad:** se calcula a la fecha del encuentro, por lo que un paciente puede aparecer en más de un tramo.

## Pestaña 1 · ¿Cuánto cuesta la atención y de qué se compone?

| Tarjeta | Gráfico | Período | Valor de control |
|---|---|---|---|
| Costo total | Número | Histórico | USD 279.457.727,77 |
| Encuentros | Número | Histórico | 53.346 |
| Pacientes | Número | Histórico | 1.171 |
| Costo por encuentro | Número | Histórico | USD 5.239 |
| % cubierto | Número | Histórico | 25,4 % |
| Composición del costo | Dona | Histórico | Procedimientos 61,72 %, medicamentos 35,82 %, consulta 2,46 % |
| Encuentros vs costo por tipo de atención | Barras agrupadas | 2011-2019 | Ver lectura |

Referencia del período 2011-2019: USD 159.547.862,03, 27.478 encuentros, 1.049 pacientes, USD 5.806 por encuentro y 36,7 % cubierto.

**Lectura.** Los procedimientos son casi dos tercios del costo y la consulta menos del 3 %. La atención ambulatoria concentra el 56,8 % del costo con el 39,1 % de los encuentros; los controles de salud son el 29,4 % de los encuentros y solo el 12,2 % del costo. Urgencia, internación y emergencia suman el 13,3 % de los encuentros y el 18,2 % del costo.

## Pestaña 2 · ¿Cómo evolucionan la actividad y el costo? (2011-2019)

| Tarjeta | Gráfico | Valor de control |
|---|---|---|
| Costo anual (millones de USD) | Barras | 17,4 / 17,8 / 18,3 / 19,1 / 18,1 / 19,6 / 18,5 / 16,2 / 14,6 |
| Encuentros por año | Línea | entre 2.890 y 3.178 por año |
| Costo por encuentro por año | Línea | ≈ 5,8k / 6,2k / 6,0k / 6,0k / 5,9k / 6,2k / 5,9k / 5,2k / 5,0k |
| Encuentros por día según el mes | Línea | entre 7,8 y 8,9 |
| Costo por paciente según edad | Barras | 85.330 / 138.298 / 83.312 / 209.887 (pacientes: 343 / 418 / 429 / 175) |
| Pacientes vs encuentros según uso | Barras agrupadas | ≈ 9 % de los pacientes tiene más de 50 encuentros y reúne ≈ 34 % de ellos |

**Lectura.** La actividad es estable, pero el costo anual baja de 19,6 M en 2016 a 14,6 M en 2019 (alrededor de −25 %). La baja combina menos encuentros (de 3.148 a 2.919) y, sobre todo, un menor costo por encuentro (de ≈ 6,2k a ≈ 5,0k). La caída se concentra en los procedimientos; con este dataset sintético no se puede determinar la causa. El costo de medicamentos de los últimos años está además subestimado, porque no incluye todas las dispensas posteriores. Por tramo de edad, quienes tienen 65 años o más cuestan por paciente unas 2,5 veces más que los de 0-17 y 40-64. Los encuentros por día varían poco entre meses (7,8 en enero y febrero, hasta 8,9 en diciembre).

## Pestaña 3 · ¿Dónde se concentra el costo clínico? (2011-2019)

| Tarjeta | Gráfico | Valor de control |
|---|---|---|
| Top 10 procedimientos por costo | Barras horizontales | Electrical cardioversion ≈ 24 M; Subcutaneous immunotherapy ≈ 19 M |
| Top 10 medicamentos por costo | Barras horizontales | Simvastatin 10 MG Oral Tablet USD 2.648.865 (755 encuentros) |
| Top 10 diagnósticos | Barras horizontales | Viral sinusitis 986; acute viral pharyngitis 488; acute bronchitis 459; normal pregnancy 405 |
| % del costo según decil de pacientes | Barras | 58,0 / 19,4 / 8,8 / 5,3 / 3,6 / 2,3 / 1,5 / 0,7 / 0,4 / 0,2 |
| Top 10 organizaciones por costo | Barras horizontales | Hallmark Health System USD 7.999.831,32 (1.214 encuentros, USD 6.590 por encuentro) |

**Lectura.** El costo está muy concentrado en pocos pacientes: el 10 % de mayor costo reúne el 58 % y el 20 % reúne el 77,4 %. En medicamentos encabezan tratamientos crónicos baratos (como la simvastatina) porque el costo es acumulado. Los diagnósticos más frecuentes son infecciones respiratorias agudas y los controles de embarazo normal. El costo entre organizaciones está repartido: la primera concentra alrededor del 5 % del total.

## Pestaña 4 · ¿Quién paga y dónde están los pacientes? (2011-2019)

| Tarjeta | Gráfico | Valor de control |
|---|---|---|
| % cubierto por aseguradora | Barras | Medicaid 69,6 %; Blue Cross Blue Shield 69,1 %; Cigna 15,7 %; Anthem 10,7 %; Humana 8 %; NO_INSURANCE 0 % |
| Monto no cubierto por aseguradora | Barras | NO_INSURANCE USD 4,5 M; UnitedHealthcare y Humana ≈ 2,0 M; Aetna 1,4 M |
| Costo según tipo de cobertura | Dona | Público 43,2 %; privado 40,2 %; sin seguro 16,6 % (USD 159.547.862,03) |
| Costo por paciente según condado | Barras horizontales | Hampshire USD 258.729 (34 pacientes); Berkshire 35,7k; Dukes 34,9k |
| Ciudades de residencia de los pacientes | Mapa de pines | 237 ciudades de Massachusetts |

**Lectura.** Las coberturas públicas (Medicaid, Medicare, Dual) cubren entre ≈ 49 % y 70 % del costo de consulta y medicamentos, mientras que los seguros privados cubren entre 8 y 16 %. El mayor monto sin cubrir es el de los encuentros sin seguro. Los encuentros con cobertura pública son el 34,8 % del total pero el 43,2 % del costo. En el costo por condado, los condados con pocos pacientes (Hampshire tiene 34) tienen promedios inestables y no permiten conclusiones.

## Segmentación de pacientes (bonus)

K-Means con k = 4 sobre nueve variables (cantidad de encuentros, costo total, diagnósticos, procedimientos y medicamentos en escala logarítmica, proporción de emergencias e internaciones, edad y años de actividad). La silueta es 0,29 y la inercia no muestra un codo claro, por lo que los segmentos describen un continuo y no grupos naturales.

| Segmento | Pacientes | % pacientes | % del costo | Costo medio | Encuentros | Fallecidos |
|---|---|---|---|---|---|---|
| Alto costo | 41 | 3,5 % | 8,3 % | 563.745 | 88,3 | 46,3 % |
| Moderado-alto costo | 234 | 20,0 % | 39,5 % | 471.640 | 59,2 | 9,8 % |
| Moderado | 404 | 34,5 % | 47,6 % | 329.065 | 69,8 | 24,8 % |
| Bajo costo / baja utilización | 492 | 42,0 % | 4,7 % | 26.500 | 15,6 | 5,9 % |

**Lectura.** El 42 % de los pacientes explica el 4,7 % del costo, y los dos segmentos intermedios (54,5 % de los pacientes) reúnen el 87,1 %. Los nombres son ordinales por costo medio y el costo es acumulado en toda la historia de cada paciente, por lo que parte de la diferencia refleja los años de historia en el dataset. El porcentaje de fallecidos es la proporción marcada como fallecida en el dataset, no una tasa de mortalidad.

## Limitaciones

- Los datos son sintéticos: los hallazgos describen este conjunto de datos y no permiten extrapolar a una población real.
- El análisis es descriptivo; no explica causas de los costos ni evalúa eficiencia de organizaciones.
- Las comparaciones entre pestañas respetan el período indicado en cada tarjeta (histórico o 2011-2019).

## Cómo se reconstruye

1. `docker compose up -d` y correr el notebook 01 y luego el 02.
2. En Metabase, sincronizar la base y crear cada tarjeta con su consulta de `metabase/consultas_dashboard.sql`.
3. Si se vuelve a correr el 01, el esquema `analytics` se recrea: hay que re-sincronizar Metabase y volver a correr el 02.