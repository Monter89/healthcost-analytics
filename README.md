# HealthCost Analytics — Inteligencia Clínica y Financiera

**TP Final — Bootcamp 5.0 Data & Cloud.** Pipeline ETL end-to-end en Python sobre registros clínicos electrónicos (Synthea EHR) almacenados en **AWS S3**, modelado dimensional en estrella sobre **PostgreSQL 16**, segmentación de pacientes con Machine Learning (*K-Means*) y tablero ejecutivo en **Metabase**, todo orquestado con **Docker Compose** en una instancia **AWS EC2**.

---

## Estructura del Repositorio

```text
healthcost-analytics/
├── docs/
│   └── informe_tecnico.pdf       # Informe ejecutivo y técnico del proyecto
├── etl/
│   ├── clean_pipeline.py         # Limpieza, estandarización e integridad referencial (PK/FK)
│   ├── load_postgres.py          # Construcción del modelo estrella y carga masiva (COPY)
│   ├── segment_patients.py       # Clustering K-Means (k=4) y actualización de dim_patients
│   └── verify_etl.py             # Reconciliación financiera 3-way (Raw -> Clean -> PostgreSQL)
├── sql/
│   └── schema.sql                # Definición DDL del modelo estrella, índices y vistas analíticas
├── dataset/
│   └── clean/                    # CSVs procesados (generados por el ETL / respaldados en S3)
├── raw_data/                     # [Ignorado en Git] 8 CSVs crudos descargados desde AWS S3
├── metabase-data/                # [Ignorado en Git] Base H2 persistente de Metabase en EC2
├── docker-compose.yml            # Orquestación de PostgreSQL 16, Metabase y pgAdmin (local)
├── .env.sample                   # Plantilla de variables de entorno (sin credenciales reales)
├── requirements.txt              # Dependencias de Python
└── README.md
```

---

## Informe Técnico del Proyecto

### a) Base de Datos Transaccional (Origen)

Se utilizó el dataset clínico **Synthea (Synthetic Patient Population Simulator)**, que modela la operación médica y administrativa de una red de salud en Massachusetts (EE. UU.). A partir de los registros crudos se seleccionaron e integraron las **8 tablas núcleo** del dominio asistencial y financiero:

- **`patients` (`1,171` registros):** padrón demográfico y geolocalización de los pacientes.
- **`encounters` (`53,346` registros):** visitas y episodios de atención clínica (`Wellness`, `Ambulatory`, `Outpatient`, `Urgent Care`, `Emergency`, `Inpatient`) con fechas de inicio/fin, costo base y monto cubierto.
- **`conditions` (`8,376` registros):** diagnósticos clínicos registrados en cada episodio.
- **`procedures` (`34,981` registros):** prácticas, estudios y procedimientos realizados con su costo asociado.
- **`medications` (`42,989` registros):** prescripciones farmacológicas emitidas por encuentro y su costo.
- **`organizations` (`1,119` registros):** hospitales, clínicas y centros de atención con coordenadas geográficas.
- **`providers` (`5,855` registros):** profesionales médicos vinculados a cada institución.
- **`payers` (`10` registros):** aseguradoras y coberturas médicas (`Medicare`, `Medicaid`, `Blue Cross Blue Shield`, `No Insurance`, etc.).

**Relaciones N:N y volumen:** El modelo transaccional supera los **140,000 registros clínicos** y presenta múltiples relaciones de muchos a muchos (**N:N**): un paciente cursa múltiples diagnósticos y recibe múltiples medicamentos a lo largo del tiempo (y una misma patología o fármaco se repite en cientos de pacientes), resueltas a nivel de evento mediante la tabla intermedia `encounters` (`encounter_id` + `patient_id`). Asimismo, un paciente se atiende en distintas instituciones y con distintos profesionales a lo largo de su historial.

---

### b) Criterios de Desnormalización y Modelo Analítico

Para responder preguntas de negocio sobre costos consolidados, gasto de bolsillo, riesgo poblacional y capacidad de la red sin sobrecargar las tablas operativas, se construyó un **Modelo Estrella (Star Schema)** en PostgreSQL 16:

- **Respeto de la granularidad (2 Tablas de Hechos):**
  - **`fact_encounters` (`53,346` filas):** granularidad a nivel de **visita clínica** (`encounter_id`). Almacena las claves foráneas a todas las dimensiones y las métricas de consulta: `total_claim_cost`, `payer_coverage`, `patient_out_of_pocket`, `duration_minutes` y `travel_distance_km` (calculada vía fórmula geodésica de Haversine entre domicilio del paciente y centro médico).
  - **`fact_clinical_items` (`86,346` filas):** granularidad a nivel de **ítem clínico** (`item_type`: diagnósticos, medicamentos y procedimientos) vinculado a `encounter_id`.
  - *Criterio:* No se mezclaron los costos de farmacia/procedimientos dentro de `fact_encounters` (ni se repitió el costo base de la visita dentro de `fact_clinical_items`) para evitar el efecto *fan-out* (duplicación de importes al sumar). Gracias a esta separación, la conciliación financiera entre consultas (**\$6.87M**), farmacia (**\$100.11M**) y procedimientos (**\$172.48M**) cierra exactamente en **\$279,457,727.77**.
- **Dimensiones Conformadas (5 Tablas):**
  - **`dim_patients`:** desnormaliza datos demográficos, condado (`county`) y el segmento de riesgo clínico generado mediante clustering **K-Means** en Python (`patient_segment`: *High-Cost / Complex Care*, *Chronic / Polymedicated*, *Episodic / Acute Care* y *Low-Risk / Preventive*).
  - **`dim_organizations`:** unifica los datos del centro médico, ciudad, coordenadas y una clasificación operativa derivada en el ETL (`facility_type`: *Hospital*, *Clinic / Primary Care*, *Urgent Care*, *Other Facility*).
  - **`dim_providers`:** reúne los atributos del profesional tratante y su institución.
  - **`dim_payers`:** consolida los planes de cobertura y aseguradoras.
  - **`dim_date`:** dimensión calendario precalculada (`year`, `quarter_name`, `month_name`, `day_name`, `is_weekend`) para evitar funciones de extracción de fecha en tiempo de consulta.
- **Por qué no una única tabla plana gigante:** Concentrar las 8 tablas en una sola tabla desnormalizada repetiría textos largos (nombres de hospitales, diagnósticos, aseguradoras y direcciones) decenas de miles de veces y mezclaría granularidades incompatibles. El modelo estrella mantiene las tablas de hechos angostas (claves + métricas numéricas) y permite filtrar todas las dimensiones de forma consistente.

---

### c) Criterios de Creación del Dashboard (Metabase)

El tablero se conectó directamente al **modelo analítico** y se estructuró en **3 pestañas temáticas (22 tarjetas en total)** que cuentan una historia de lo general a lo particular, vinculadas por **4 filtros globales sincronizados** (`Año`, `Condado`, `Aseguradora` y `Segmento`):

1. **Pestaña 1 — Operación y Finanzas (8 tarjetas):** responde *¿cuánto gastamos, cómo se financia y dónde ocurre?*
   - *KPIs (Número):* Gasto Total Consolidado (**\$279.46M**), Total de Visitas Clínicas (**53,346**), Distancia Promedio de Traslado (**7.37 km**) y Tasa de Gasto de Bolsillo (**51.8%**).
   - *Gráficos:* **Mapa de puntos** para ubicar geográficamente los centros según facturación; **Barras horizontales apiladas** para comparar cobertura vs. gasto de bolsillo por aseguradora; **Tabla matriz** de eficiencia por clase de atención; y **Gráfico combinado (barras + línea)** para analizar la evolución histórica anual de visitas y facturación.
2. **Pestaña 2 — Riesgo Clínico y Prácticas (8 tarjetas):** responde *¿quiénes generan el gasto y por qué patologías o tratamientos?*
   - *KPIs (Número):* Pacientes Únicos Atendidos (**1,171**), Diagnósticos Crónicos/Activos (**3,811**), Gasto en Farmacia (**\$100.1M**) y Gasto en Procedimientos (**\$172.5M**).
   - *Gráficos:* **Tabla de segmentación K-Means** (evidencia que el grupo *High-Cost / Complex Care*, apenas **116 pacientes**, promedia **155.3 visitas/paciente** y **60.5%** de gasto de bolsillo); **Barras horizontales** para el *Top 10 Diagnósticos* y el *Gasto en Farmacia por Categoría Terapéutica*; y **Tabla ejecutiva** con el *Top 10 Procedimientos por Impacto Económico*.
3. **Pestaña 3 — Red Prestacional e Historia Clínica (6 tarjetas):** responde *¿qué capacidad instalada responde a la demanda y cuál es su desempeño?*
   - *KPIs (Número):* Centros Médicos Activos (**1,103**), Duración Mediana de Atención (**27 min**) e Ítems Clínicos por Visita (**1.62**).
   - *Gráficos:* **Barras horizontales** de facturación por tipo de establecimiento y *Top 10 Centros Médicos* (elegidas para facilitar la lectura de nombres institucionales extensos), y **Tabla** con el ranking de profesionales por volumen de atención.

*Criterio estadístico aplicado:* En Synthea existen episodios ambulatorios e internaciones prolongadas que distorsionan el promedio aritmético de duración (`>31,000 min`). Se utilizó la **mediana (`PERCENTILE_CONT(0.5)`)** para reflejar tiempos operativos reales (**27 min** globales; **15 min** en atención ambulatoria/urgencias y **1,464 min / ~24.4 h** en internaciones).

---

### d) Herramientas, Servicios y Lenguajes Utilizados

| Herramienta / Servicio | Categoría | Uso en el proyecto |
| :--- | :--- | :--- |
| **Python (Pandas, NumPy, Scikit-learn, SQLAlchemy)** | Lenguaje, ETL y ML | Limpieza de los 8 CSVs crudos, ingeniería de atributos (distancias Haversine y categorías), carga masiva con `COPY`, clustering *K-Means* y reconciliación automatizada (`verify_etl.py`). |
| **PostgreSQL 16 & SQL** | Base de Datos | Motor relacional contenerizado en Docker para alojar el modelo estrella, vistas analíticas (`vw_patient_timeline`) y consultas parametrizadas de Metabase. |
| **Metabase** | Business Intelligence | Dashboard interactivo de 3 pestañas y 22 tarjetas con filtros globales, respaldado mediante volumen persistente (`./metabase-data`). |
| **pgAdmin 4** | Administración DB (Local) | Inspección de esquemas, validación de integridad referencial y pruebas SQL en entorno local *(no se levanta en EC2 para optimizar el consumo de RAM)*. |
| **Docker & Docker Compose** | Contenedores | Orquestación reproducible de `postgres-db` y `metabase` en una red interna aislada tanto en local como en AWS EC2. |
| **Git & GitHub** | Control de Versiones | Versionado del código ETL, DDL SQL, documentación y despliegue hacia EC2 manteniendo los datasets y credenciales fuera del repositorio. |
| **AWS S3** | Cloud Storage | Data Lake privado (*Block all public access*) que almacena los 8 CSVs crudos en `raw/` y respalda los datos procesados en `clean/`. |
| **AWS EC2 (`t3.small` — Amazon Linux 2023)** | Cloud Compute | Servidor virtual (2 vCPU, 2 GiB RAM, 15 GiB EBS `gp3`) donde se ejecuta el pipeline Python (`.venv`) y corren los contenedores Docker de PostgreSQL 16 y Metabase. |
| **AWS IAM (Instance Profile / Role)** | Seguridad Cloud | Rol adjunto a EC2 con política inline de mínimo privilegio (`s3:ListBucket`, `s3:GetObject`, `s3:PutObject` solo sobre el bucket del proyecto), evitando *Access Keys* estáticas en el servidor. |
| **AWS Security Groups** | Cloud Networking | Firewall *stateful* que expone únicamente el puerto `4000` (`0.0.0.0/0`) para Metabase y el puerto `22` (SSH restringido a `My IP`), manteniendo PostgreSQL (`5432`) inaccesible desde internet. |

---

### e) Diagrama de Arquitectura

```mermaid
flowchart LR
    subgraph Local["PC Local (Desarrollo y Admin)"]
        DEV["Código ETL + SQL + Docs"]
        CSV_L["Synthea CSVs (8 tablas)"]
        PS["PowerShell (SSH / SCP + .pem)"]
    end

    DEV -->|"git push"| GH["GitHub Repository"]

    subgraph AWS["AWS Cloud (us-east-1)"]
        S3[("AWS S3 — Data Lake Privado<br/>raw/ + clean/")]
        IAM["IAM Role (Instance Profile)<br/>Política Inline de Mínimo Privilegio"]

        subgraph SG_EC2["Security Group EC2 (TCP 4000: Anywhere | TCP 22: My IP | TCP 5432: Cerrado)"]
            subgraph EC2["Instancia EC2 t3.small (Amazon Linux 2023 | 15 GiB gp3)"]
                REPO_S["Repo Clonado + Entorno Python (.venv)<br/>ETL: clean -> load -> K-Means -> verify"]

                subgraph DOCKER["Docker Compose (Red Interna)"]
                    PG[("PostgreSQL 16<br/>postgres-db:5432<br/>Vol: postgres_data")]
                    MB["Metabase<br/>:4000 -> :3000<br/>Vol: ./metabase-data"]
                end
            end
        end

        IAM -.->|"Autenticación temporal sin claves"| EC2
        S3 -->|"aws s3 cp raw/ -> ./raw_data/"| REPO_S
        REPO_S -.->|"aws s3 cp ./dataset/clean/ -> clean/"| S3
        REPO_S -->|"COPY + SQLAlchemy (localhost:5432)"| PG
        MB <-->|"Red Docker interna (postgres-db:5432)"| PG
    end

    CSV_L -->|"Carga inicial raw/"| S3
    GH -->|"git clone / git pull"| REPO_S
    PS -->|"SSH :22 (My IP)"| EC2
    USERS(("Usuarios / Evaluadores")) -->|"http://IP-EC2:4000"| MB
```

---

### f) Links y Acceso (Despliegue Cloud)

- **URL Dashboard Metabase:** `http://32.201.57.117:4000/` *(acceder vía `http://`, sin SSL)*
- **Credenciales de acceso (Perfil Viewer):** provistas de forma privada en la entrega oficial del proyecto.
- **Repositorio GitHub:** `https://github.com/Monter89/healthcost-analytics`

---

## Guía de Despliegue en AWS (EC2 + S3)

> **Gestión de memoria en `t3.small` (2 GiB RAM):** Se levanta primero únicamente PostgreSQL para ejecutar el ETL y *K-Means*, y una vez finalizada la carga se inicia Metabase (sin levantar `pgadmin` en el servidor).

1. **Clonar el repositorio y configurar variables de entorno en EC2:**
   ```bash
   git clone [https://github.com/Monter89/healthcost-analytics.git](https://github.com/Monter89/healthcost-analytics.git)
   cd healthcost-analytics
   cp .env.sample .env
   nano .env
   ```
2. **Descargar los CSVs crudos desde S3** *(autenticado automáticamente mediante el IAM Role de la instancia)*:
   ```bash
   mkdir -p raw_data
   aws s3 cp s3://<TU-BUCKET-S3>/raw/ ./raw_data/ --recursive
   ```
3. **Levantar únicamente PostgreSQL 16:**
   ```bash
   docker compose up -d postgres-db
   ```
4. **Crear entorno virtual, instalar dependencias del pipeline y ejecutar ETL + ML + validación:**
   ```bash
   python3 -m venv .venv
   source .venv/bin/activate
   python -m pip install --upgrade pip
   pip install --no-cache-dir pandas numpy sqlalchemy psycopg2-binary python-dotenv scikit-learn

   python -m etl.clean_pipeline
   python -m etl.load_postgres
   python -m etl.segment_patients
   python -m etl.verify_etl
   deactivate
   ```
5. **Levantar Metabase** *(con persistencia en `./metabase-data`)*:
   ```bash
   docker compose up -d metabase
   ```

---

## Guía de Configuración Local (Docker)

1. Clonar el repositorio:
   ```bash
   git clone [https://github.com/Monter89/healthcost-analytics.git](https://github.com/Monter89/healthcost-analytics.git)
   cd healthcost-analytics
   ```
2. Crear y activar el entorno virtual:
   ```powershell
   python -m venv .venv
   .\.venv\Scripts\Activate.ps1
   ```
3. Instalar dependencias:
   ```bash
   pip install -r requirements.txt
   ```
4. Colocar los 8 CSVs crudos de Synthea dentro de la carpeta `raw_data/` (ignorada en `.gitignore`).
5. Crear el archivo de variables de entorno local y configurar contraseñas alfanuméricas seguras:
   ```bash
   cp .env.sample .env
   ```
6. Levantar los servicios locales y ejecutar el pipeline:
   ```bash
   docker compose up -d
   python -m etl.clean_pipeline
   python -m etl.load_postgres
   python -m etl.segment_patients
   python -m etl.verify_etl
   ```

### Accesos en entorno local
- **PostgreSQL:** `localhost:5432` (desde Python/SQLAlchemy) o `postgres-db:5432` (dentro de la red Docker).
- **pgAdmin 4:** `http://localhost:8080`
- **Metabase:** `http://localhost:4000`