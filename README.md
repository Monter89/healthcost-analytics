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