# Scripts SQL y roles

Los tres scripts de `sql/` se aplican en este orden.

## 01_schema_public.sql
Crea las 8 tablas del esquema `public` con sus claves primarias y foráneas e índices. Las tablas de datos se cargan desde el notebook 01. El compose lo monta en `docker-entrypoint-initdb.d`, así que al crear la base desde cero ya queda armado. Los índices por `encounter_id` evitan que el borrado de recarga recorra la tabla entera por cada encuentro.

## 02_schema_analytics.sql
Arma el modelo estrella en el esquema `analytics`: `fact_encounters` (una fila por encuentro) y las dimensiones fecha, paciente, proveedor, organización y pagador, más dos vistas de apoyo para Metabase. Lo ejecuta el notebook 01 después de cargar `public`. Si se cambia este archivo, antes hay que correr `DROP SCHEMA analytics CASCADE;`, porque `CREATE TABLE IF NOT EXISTS` no agrega columnas a una tabla ya creada.

El costo a usar en los análisis es `full_cost`. En este dataset `total_claim_cost` es igual al costo base del encuentro y no suma procedimientos ni medicación.

## 03_roles.sql (opcional)
No hace falta para que el proyecto funcione. Agrega dos cosas:
- El esquema `etl`, con una tabla de auditoría de cargas (`audit_log`) y otra con los resultados de los chequeos de calidad (`dq_results`).
- Dos roles con mínimo privilegio: `etl_user`, que escribe en `public`, `analytics` y `etl`, y `bi_user`, que solo lee `public` y `analytics`. La idea es que Metabase se conecte con `bi_user` y no con el usuario administrador.

Se ejecuta con `psql`, pasando las contraseñas por variable (nunca escritas en el archivo):

    psql -v ON_ERROR_STOP=1 -v etl_password="$ETL_USER_PASSWORD" -v bi_password="$BI_USER_PASSWORD" -f sql/03_roles.sql

Si no se corre, el notebook avisa que no pudo iniciar la auditoría y sigue sin ella.