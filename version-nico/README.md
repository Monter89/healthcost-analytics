# Versión de Nico (partes 1 y 2)

Mi versión del ETL, el modelo estrella y el dashboard, para comparar con las de ustedes y elegir una.

## Qué hay

| Carpeta | Qué tiene |
|---|---|
| `notebooks/01_etl.ipynb` | lee los csv de Synthea, los limpia y los carga en `public` |
| `sql/01_public.sql` | tablas de `public` (lo corre el notebook) |
| `sql/02_analytics.sql` | modelo estrella en el schema `analytics` |
| `sql/03_validaciones.sql` | controles de que los totales cierran |
| `sql/04_prediccion.sql` | regresión lineal y alerta para 2020 |
| `metabase/crear_dashboard.py` | arma el dashboard de 5 pestañas con la API de Metabase |
| `docs/informe_a_b_c.md` | puntos a, b y c del informe |
| `docs/informe_d_e.md` | puntos d y e del informe (herramientas y diagrama) |

## Cómo correrlo

Todo se corre desde esta carpeta.

1. Copiar `.env.sample` a `.env` y completar las contraseñas. Si el 5432 está ocupado, cambiar `POSTGRES_PORT`.
2. Bajar la muestra de Synthea (abril 2020) y dejar los csv en `raw_data/`:
   https://synthetichealth.github.io/synthea-sample-data/downloads/synthea_sample_data_csv_apr2020.zip
3. `docker compose up -d`
4. Correr el notebook `notebooks/01_etl.ipynb`.
5. Correr `sql/02_analytics.sql`, `sql/03_validaciones.sql` y `sql/04_prediccion.sql`.
6. `python metabase/crear_dashboard.py`

El `.env` y `raw_data/` no se suben.
