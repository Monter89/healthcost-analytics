# HealthCost Analytics

TP Final - Bootcamp 5.0 Data & Cloud. Pipeline ETL con Python/Pandas sobre el dataset clínico Synthea (EHR), modelo estrella en PostgreSQL, dashboards en Metabase y despliegue con Docker en AWS EC2.

## Configuración local (para el equipo)

1. Clonar el repositorio:
   `git clone https://github.com/Monter89/healthcost-analytics.git`
2. Crear y activar el entorno virtual:
   `python -m venv .venv`
   `.\.venv\Scripts\Activate.ps1`
3. Instalar dependencias:
   `pip install -r requirements.txt`
4. Descomprimir los CSVs de Synthea dentro de la carpeta `raw_data/`.


## Alcance del MVP

### Qué ENTRA (In Scope)
- **ETL y limpieza:** Selección y estandarización con Python (Pandas + SQLAlchemy) de las 8 tablas núcleo de Synthea (`patients`, `encounters`, `conditions`, `procedures`, `medications`, `providers`, `organizations` y `payers`).
- **Modelo analítico:** Carga en PostgreSQL (`public`) y construcción del modelo estrella en un esquema aparte (`analytics`) con `fact_encounters` y dimensiones (`dim_patient`, `dim_provider`, `dim_organization`, `dim_payer`, `dim_date`).
- **Dashboard en Metabase:** 4 pestañas (*KPIs Ejecutivos*, *Operación y Tendencias*, *Clínico y Rankings*, *Cobertura y Geografía*) con filtros globales.
- **Despliegue en la nube:** Servicios contenerizados con Docker Compose en AWS EC2 y apertura de puertos (`4000` y `8080`) en Security Group.
- **Documentación:** Informe técnico, diagrama de arquitectura y credenciales de acceso.

### Qué QUEDA AFUERA (Out of Scope)
- Tablas secundarias o de alto volumen sin foco ejecutivo (`observations.csv`, `supplies.csv`, `devices`, `allergies`, `imaging_studies`, `careplans`, `immunizations`, `payer_transitions`).
- Dominio personalizado, HTTPS (SSL/TLS) y Elastic IP fija en AWS.
- Ingesta en tiempo real / orquestación automatizada (Airflow).

### Bonus / Fase 2 (Post-MVP)
- **Machine Learning aplicado (en Notebook):** Entrenamiento de un modelo de segmentación de pacientes (*K-Means*) o predicción de costos de consulta (*Regresión*) sobre los datos limpios, guardando los resultados en una tabla adicional del esquema `analytics` para visualizarlos en una 5.ª pestaña de Metabase.