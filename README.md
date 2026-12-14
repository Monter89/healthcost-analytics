# HealthCost Analytics — Inteligencia Clínica y Financiera

**TP Final — Bootcamp 5.0 Data & Cloud.** Pipeline ETL end-to-end en Python sobre registros clínicos electrónicos (Synthea EHR), modelado dimensional en estrella sobre PostgreSQL 16 (AWS RDS), segmentación de pacientes con Machine Learning (*K-Means*) y tablero ejecutivo en Metabase desplegado con Docker en AWS EC2.

---

## Informe Técnico del Proyecto

### a) Base de Datos Transaccional (Origen)

Se utilizó el dataset clínico **Synthea (Synthetic Patient Population Simulator)**, que modela la operación médica y administrativa de una red de salud en Massachusetts (EE. UU.). A partir de los registros crudos se seleccionaron e integraron las **8 tablas núcleo** del dominio asistencial y financiero:

* **`patients` (`1,171` registros):** padrón demográfico y geolocalización de los pacientes.
* **`encounters` (`53,346` registros):** visitas y episodios de atención clínica (`Wellness`, `Ambulatory`, `Outpatient`, `Urgent Care`, `Emergency`, `Inpatient`) con fechas de inicio/fin, costo base y monto cubierto.
* **`conditions` (`~8,300` registros):** diagnósticos clínicos registrados en cada episodio.
* **`procedures` (`~34,900` registros):** prácticas, estudios y procedimientos realizados con su costo asociado.
* **`medications` (`~42,900` registros):** prescripciones farmacológicas emitidas por encuentro y su costo.
* **`organizations` (`1,103` registros):** hospitales, clínicas y centros de atención con coordenadas geográficas.
* **`providers`:** profesionales médicos vinculados a cada institución.
* **`payers`:** aseguradoras y coberturas médicas (`Medicare`, `Medicaid`, `Blue Cross Blue Shield`, `No Insurance`, etc.).

**Relaciones N:N y volumen:** El modelo transaccional supera los **140,000 registros clínicos** y presenta múltiples relaciones de muchos a muchos (**N:N**): un paciente cursa múltiples diagnósticos y recibe múltiples medicamentos a lo largo del tiempo (y una misma patología o fármaco se repite en cientos de pacientes), resueltas a nivel de evento mediante la tabla intermedia `encounters` (`encounter_id` + `patient_id`). Asimismo, un paciente se atiende en distintas instituciones y con distintos profesionales a lo largo de su historial.

---

### b) Criterios de Desnormalización y Modelo Analítico

Para responder preguntas de negocio sobre costos consolidados, gasto de bolsillo, riesgo poblacional y capacidad de la red sin sobrecargar las tablas operativas, se construyó un **Modelo Estrella (Star Schema)** en un esquema analítico separado (`analytics` / `dw`) respecto del esquema transaccional (`public`):

* **Respeto de la granularidad (2 Tablas de Hechos):**
  * **`fact_encounters` (`53,346` filas):** granularidad a nivel de **visita clínica** (`encounter_id`). Almacena las claves foráneas a todas las dimensiones y las métricas de consulta: `total_claim_cost`, `payer_coverage`, `patient_out_of_pocket`, `duration_minutes` y `travel_distance_km` (calculada vía fórmula geodésica de Haversine entre domicilio del paciente y centro médico).
  * **`fact_clinical_items` (`~86,100` filas):** granularidad a nivel de **ítem clínico** (`item_type`: diagnósticos, medicamentos y procedimientos) vinculado a `encounter_id`.
  * *Criterio:* No se mezclaron los costos de farmacia/procedimientos dentro de `fact_encounters` (ni se repitió el costo base de la visita dentro de `fact_clinical_items`) para evitar el efecto *fan-out* (duplicación de importes al sumar). Gracias a esta separación, la conciliación financiera entre consultas (**\$6.87M**), farmacia (**\$100.11M**) y procedimientos (**\$172.50M**) cierra exactamente en **\$279,457,727.77**.
* **Dimensiones Conformadas (5 Tablas):**
  * **`dim_patients`:** desnormaliza datos demográficos, condado (`county`) y el segmento de riesgo clínico generado mediante clustering **K-Means** en Python (`patient_segment`: *High-Cost/Complex Care*, *Chronic/Polymedicated*, *Episodic/Acute Care* y *Low-Risk/Preventive*).
  * **`dim_organizations`:** unifica los datos del centro médico, ciudad, coordenadas y una clasificación operativa derivada en el ETL (`facility_type`: *Hospital*, *Clinic / Primary Care*, *Urgent Care*, *Other Facility*).
  * **`dim_providers`:** reúne los atributos del profesional tratante y su institución.
  * **`dim_payers`:** consolida los planes de cobertura y aseguradoras.
  * **`dim_date`:** dimensión calendario precalculada (`year`, `quarter_name`, `month_name`, `day_name`, `is_weekend`) para evitar funciones de extracción de fecha en tiempo de consulta.
* **Por qué no una única tabla plana gigante:** Concentrar las 8 tablas en una sola tabla desnormalizada repetiría textos largos (nombres de hospitales, diagnósticos, aseguradoras y direcciones) decenas de miles de veces y mezclaría granularidades incompatibles. El modelo estrella mantiene las tablas de hechos angostas (claves + métricas numéricas) y permite filtrar todas las dimensiones de forma consistente.

---

### c) Criterios de Creación del Dashboard (Metabase)

El tablero se conectó directamente al **modelo analítico** y se estructuró en **3 pestañas temáticas (22 tarjetas en total)** que cuentan una historia de lo general a lo particular, vinculadas por **4 filtros globales sincronizados** (`Año`, `Condado`, `Aseguradora` y `Segmento`):

1. **Pestaña 1 — Operación y Finanzas (8 tarjetas):** responde *¿cuánto gastamos, cómo se financia y dónde ocurre?*
   * *KPIs (Número):* Gasto Total Consolidado (**\$279.46M**), Total de Visitas Clínicas (**53,346**), Distancia Promedio de Traslado (**7.37 km**) y Tasa de Gasto de Bolsillo (**51.8%**).
   * *Gráficos:* **Mapa de puntos** para ubicar geográficamente los centros según facturación; **Barras horizontales apiladas** para comparar cobertura vs. gasto de bolsillo por aseguradora; **Tabla matriz** de eficiencia por clase de atención; y **Gráfico combinado (barras + línea)** para analizar la evolución histórica anual de visitas y facturación.
2. **Pestaña 2 — Riesgo Clínico y Prácticas (8 tarjetas):** responde *¿quiénes generan el gasto y por qué patologías o tratamientos?*
   * *KPIs (Número):* Pacientes Únicos Atendidos (**1,171**), Diagnósticos Crónicos/Activos (**3,811**), Gasto en Farmacia (**\$100.1M**) y Gasto en Procedimientos (**\$172.5M**).
   * *Gráficos:* **Tabla de segmentación K-Means** (evidencia que el grupo *High-Cost/Complex Care*, apenas **116 pacientes**, promedia **155.3 visitas/paciente** y **60.5%** de gasto de bolsillo); **Barras horizontales** para el *Top 10 Diagnósticos* y el *Gasto en Farmacia por Categoría Terapéutica*; y **Tabla ejecutiva** con el *Top 10 Procedimientos por Impacto Económico*.
3. **Pestaña 3 — Red Prestacional e Historia Clínica (6 tarjetas):** responde *¿qué capacidad instalada responde a la demanda y cuál es su desempeño?*
   * *KPIs (Número):* Centros Médicos Activos (**1,103**), Duración Mediana de Atención (**27 min**) e Ítems Clínicos por Visita (**1.62**).
   * *Gráficos:* **Barras horizontales** de facturación por tipo de establecimiento y *Top 10 Centros Médicos* (elegidas para facilitar la lectura de nombres institucionales extensos), y **Tabla** con el ranking de profesionales por volumen de atención.

*Criterio estadístico aplicado:* En Synthea existen episodios ambulatorios e internaciones prolongadas que distorsionan el promedio aritmético de duración (`>31,000 min`). Se utilizó la **mediana (`PERCENTILE_CONT(0.5)`)** para reflejar tiempos operativos reales (**27 min** globales; **15 min** en atención ambulatoria/urgencias y **1,464 min / ~24.4 h** en internaciones).

---

### d) Herramientas, Servicios y Lenguajes Utilizados

| Herramienta / Servicio | Categoría | Uso en el proyecto |
| :--- | :--- | :--- |
| **Python (Pandas, Scikit-learn, SQLAlchemy)** | Lenguaje y ETL | Limpieza de los 8 CSVs crudos, ingeniería de atributos (distancias geodésicas y tipos de centro), clustering *K-Means* y carga hacia PostgreSQL. |
| **PostgreSQL 16 & SQL** | Base de Datos | Almacenamiento transaccional (`public`), construcción del modelo estrella (`analytics`), vistas analíticas y consultas parametrizadas con filtros de campo. |
| **pgAdmin 4** | Administración DB | Inspección de esquemas, validación de integridad referencial y pruebas de consultas SQL. |
| **Metabase** | Business Intelligence | Desarrollo del dashboard interactivo de 3 pestañas, configuración de filtros globales y visualizaciones ejecutivas. |
| **Docker & Docker Compose** | Contenedores | Empaquetado y orquestación reproducible de Metabase y pgAdmin tanto en entorno local como en la nube. |
| **Git & GitHub** | Control de Versiones | Versionado del código ETL, scripts SQL, `docker-compose.yml` y despliegue hacia el servidor EC2 (sin subir datasets al repo). |
| **AWS S3** | Cloud Storage | Data Lake privado (`raw/` y `clean/`) para resguardar los datasets originales y procesados fuera de Git. |
| **AWS RDS (PostgreSQL 16)** | Cloud Database | Instancia administrada de base de datos relacional/analítica accesible de forma segura desde EC2. |
| **AWS EC2 (Amazon Linux 2023)** | Cloud Compute | Servidor virtual en la nube donde corren los contenedores Docker de Metabase y pgAdmin. |
| **AWS Security Groups & IAM** | Cloud Networking & Seguridad | Reglas de firewall stateful para habilitar los puertos `22` (SSH), `4000` (Metabase) y `8080` (pgAdmin), y aislamiento del puerto `5432` de RDS. |

---

### e) Diagrama de Arquitectura

```mermaid
flowchart LR
    subgraph Local["PC Local (Equipo)"]
        CSV["Synthea CSVs (8 tablas)"] --> PY["Python / Pandas / Scikit-learn"]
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

---

### f) Links y Credenciales de Acceso (Despliegue Cloud)

* **URL Dashboard Metabase:** `http://<IP-PUBLICA-EC2>:4000` *(acceder vía `http://`, sin SSL)*
* **Usuario de prueba:** `<USUARIO-METABASE>`
* **Contraseña:** `<PASSWORD-METABASE>`
* **Repositorio GitHub:** `https://github.com/Monter89/healthcost-analytics`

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
4. Descargar/descomprimir los CSVs de Synthea dentro de la carpeta `raw_data/` (ignorada en `.gitignore`).
5. Crear el archivo de variables de entorno local y configurar contraseñas alfanuméricas seguras:
   ```bash
   cp .env.sample .env
   ```
6. Levantar los servicios locales con Docker Compose:
   ```bash
   docker compose up -d
   ```

### Accesos en entorno local
* **PostgreSQL:** `localhost:5432` (desde Jupyter/SQLAlchemy) o `postgres-db` (dentro de la red Docker).
* **pgAdmin 4:** `http://localhost:8080`
* **Metabase:** `http://localhost:4000`