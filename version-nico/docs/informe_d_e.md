# Informe - puntos d y e

## d. Herramientas, servicios y lenguajes

| Qué | Para qué |
|---|---|
| Synthea | generar el dataset clínico (csv) |
| Python, Pandas y SQLAlchemy | ETL: leer los csv, limpiarlos y cargarlos en Postgres |
| Jupyter Notebook (en VS Code) | correr el ETL paso a paso y revisar los datos |
| PostgreSQL 16 | base transaccional (schema `public`) y analítica (schema `analytics`) |
| SQL | crear las tablas, armar el modelo estrella, validar totales y hacer la regresión lineal |
| pgAdmin | administrar la base y probar consultas |
| Metabase | gráficos, filtros y dashboard de 5 pestañas |
| API de Metabase (con Python) | armar el dashboard con un script, para poder rehacerlo igual |
| Docker y Docker Compose | levantar Postgres, pgAdmin y Metabase en contenedores, en local y en el servidor |
| Git y GitHub | versionar el proyecto, trabajar en ramas y clonarlo en el servidor |
| AWS S3 | guardar los csv originales (`raw/`) y los limpios (`clean/`), fuera del repo |
| AWS RDS | la base PostgreSQL en la nube, con `public` y `analytics` |
| AWS EC2 (Linux) | servidor donde corren Metabase y pgAdmin con Docker |
| AWS IAM | permisos para acceder a S3 |
| Security Groups | abrir solo los puertos necesarios: 22 (SSH), 4000 (Metabase) y 8080 (pgAdmin) en la EC2, y 5432 en RDS solo desde la EC2 y el equipo |

Los datos no se suben a GitHub: el repo tiene solo el código y el SQL.

## e. Diagrama

![Diagrama del TP](diagrama.png)

```mermaid
flowchart LR
    CSV["Synthea<br/>8 csv"] --> ETL["Python + Pandas<br/>notebook ETL"]
    CSV -->|raw/| S3[("AWS S3")]
    ETL -->|clean/| S3
    ETL --> PUB

    subgraph RDS["AWS RDS - PostgreSQL"]
        PUB[("public<br/>transaccional")] -->|SQL| ANA[("analytics<br/>modelo estrella")]
    end

    subgraph EC2["AWS EC2 - Docker"]
        MB["Metabase"]
        PGA["pgAdmin"]
    end

    ANA --> MB
    PUB --- PGA
    GH["GitHub"] -->|git pull| EC2
    MB --> U(("Usuarios"))
```
