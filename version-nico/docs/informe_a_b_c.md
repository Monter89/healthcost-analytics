# Informe - puntos a, b y c

## a. De qué se trata la base

Usamos Synthea, un generador de historias clínicas simuladas. No son pacientes reales. Bajamos la muestra de 1.000 pacientes de Massachusetts (abril 2020):
https://synthetichealth.github.io/synthea-sample-data/downloads/synthea_sample_data_csv_apr2020.zip

De los 16 csv usamos 8, que cargamos en el schema `public`:

| Tabla | Filas | Qué guarda |
|---|---|---|
| patients | 1.171 | pacientes |
| encounters | 53.346 | consultas |
| conditions | 8.376 | diagnósticos de cada consulta |
| procedures | 34.981 | procedimientos de cada consulta |
| medications | 42.989 | medicamentos recetados |
| providers | 5.855 | médicos |
| organizations | 1.119 | centros de salud |
| payers | 10 | aseguradoras |

En los csv el código y el nombre de cada diagnóstico se repiten en todas las filas. Los separamos en `condition_types`, `procedure_types` y `medication_types`.

**Relación N:N:** una consulta puede tener varios diagnósticos (hasta 7) y un mismo diagnóstico aparece en muchas consultas (hasta 1.248). La tabla intermedia es `conditions`, con clave primaria compuesta (`encounter_id`, `code`). Con `procedures` y `medications` pasa lo mismo.

## b. Criterios de desnormalización

Las preguntas que queremos responder son: ¿cuánto cuesta la atención?, ¿en qué se gasta?, ¿cómo cambia con los años?, ¿qué diagnósticos y tratamientos pesan más? y ¿cuánto cubren los seguros?

- **Hechos:** `fact_encounters`, una fila por consulta.
- **Dimensiones:** `dim_patient`, `dim_provider`, `dim_organization`, `dim_payer` y `dim_date`.
- **Detalle:** `fact_clinical_detail`, una fila por diagnóstico, procedimiento o medicamento. La usamos solo para los rankings.

Decisiones:

- **El costo es consulta + procedimientos + medicamentos.** El costo de la consulta sola vale casi siempre 129,16, así que no dice nada.
- **Sumamos por consulta antes de juntar.** Cada consulta tiene varios procedimientos y medicamentos. Si se hace el JOIN directo, los costos se repiten y el total da 226 millones en vez de 159,5.
- **Usamos 2011 a 2019.** Antes de 2011 los datos están incompletos y 2020 llega hasta abril.
- **La cobertura se calcula sobre consulta + medicamentos**, porque el dataset no dice cuánto cubrió el seguro de cada procedimiento. En medicamentos la tomamos por entrega.
- **No cargamos datos personales** que no se usan (SSN, pasaporte, licencia, dirección).

## c. Criterios del dashboard

Cinco pestañas, de lo general a lo particular. Las primeras cuatro tienen filtros de año, tipo de consulta, aseguradora y género. La última tiene un simulador.

| Pestaña | Gráficos | Por qué |
|---|---|---|
| KPIs Ejecutivos | Números | un solo valor que se lee rápido |
| | Dona de en qué se va el costo | son 3 partes de un total |
| | Barras del costo por grupos de pacientes | ver si el gasto está concentrado |
| Operación y Tendencias | Líneas por año | ver cómo evoluciona |
| | Barras por mes y por edad | comparar grupos |
| Clínico y Rankings | Barras horizontales, top 10 | ordenar de mayor a menor y leer nombres largos |
| Cobertura y Geografía | Barras apiladas | ver lo cubierto y lo que no |
| | Mapa | ver dónde viven los pacientes |
| Predicción y Decisión | Dispersión con la recta | ver lo que estima la regresión contra lo que pasó |
| | Tabla con alerta | ver a qué pacientes seguir de cerca |
| | Números del simulador | probar cuánto se ahorraría |

Lo que muestra:

- El 84% del costo son procedimientos.
- El 10% de los pacientes más caros junta el 58% del costo.
- El costo bajó 25% entre 2016 y 2019.
- Medicaid, Blue Cross y Medicare cubren entre 66% y 70%. El resto de los seguros privados cubre menos del 16%, porque no cubre medicamentos.

Los importes son simulados, por eso algunos no son realistas.
