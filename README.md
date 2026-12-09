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
5. Crear el archivo de variables de entorno local y configurar contraseñas reales (solo letras y números, sin símbolos):
   `cp .env.sample .env`
6. Con Docker Desktop abierto, levantar PostgreSQL, pgAdmin y Metabase:
   `docker compose up -d`

### Accesos locales (Docker)
- **PostgreSQL:** `localhost:5432` (desde el Notebook con SQLAlchemy) o host `postgres-db` (desde pgAdmin/Metabase).
- **pgAdmin:** `http://localhost:8080`
- **Metabase:** `http://localhost:4000`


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


## Stack y Arquitectura

### Stack Tecnológico
| Capa | Tecnologías | Rol en el proyecto |
| :--- | :--- | :--- |
| **ETL y Limpieza (Local)** | Python, Pandas, SQLAlchemy, Jupyter Notebook | Exploración, limpieza de los 8 CSVs de Synthea y carga inicial a PostgreSQL. |
| **Base de Datos y Modelado** | PostgreSQL 16, SQL, pgAdmin 4 | Almacenamiento transaccional (`public`) y modelo estrella analítico (`analytics`). |
| **BI / Visualización (Front)** | Metabase | Construcción de dashboards interactivos, KPIs y filtros globales. |
| **Contenedores y Versionado** | Docker, Docker Compose, Git, GitHub | Orquestación de servicios y trabajo colaborativo con control de versiones. |
| **Hosting y Cloud** | AWS S3, AWS RDS (PostgreSQL 16), AWS EC2, AWS IAM, Security Groups | Data Lake privado en S3 (`raw/` y `clean/`), base de datos administrada en RDS y despliegue de Metabase en EC2 con Docker. |

### Esquema de Arquitectura

```mermaid
flowchart LR
    subgraph Local["PC Local (Equipo)"]
        CSV["Synthea CSVs (8 tablas)"] --> PY["Python / Pandas (Jupyter)"]
        PY --> REPO_L["Repo Git Local (Código + SQL)"]
    end

    REPO_L -->|git push| GH["GitHub Repository"]

    subgraph AWS["AWS Cloud"]
        S3[("AWS S3 (Data Lake Privado)<br/>raw/ + clean/")]

        subgraph SG_RDS["Security Group RDS (Puerto 5432)"]
            RDS[("AWS RDS - PostgreSQL 16<br/>Esquemas: public + analytics")]
        end

        subgraph SG_EC2["Security Group EC2 (Puertos 22, 4000, 8080)"]
            subgraph EC2["Instancia EC2 (Amazon Linux 2023)"]
                GH -->|git pull| REPO_S["Repo en Servidor"]
                subgraph DOCKER["Docker Compose (BI / Admin)"]
                    MB["Metabase<br/>:4000 -> :3000"]
                    PGA["pgAdmin 4 (Opcional)<br/>:8080 -> :80"]
                end
            end
        end

        MB <-->|"TCP 5432 (Solo desde SG EC2)"| RDS
        PGA <-->|"TCP 5432 (Solo desde SG EC2)"| RDS
    end

    CSV -->|"Respaldo raw/"| S3
    PY -->|"Sube datos limpios clean/"| S3
    PY -->|"Carga ETL + SQL (IP Equipo)"| RDS
    USERS(("Usuarios / Navegador")) -->|"http://IP-EC2:4000"| MB
    DEV(("Equipo / Admin")) -->|"http://IP-EC2:8080"| PGA
```