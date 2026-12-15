import io
import os
from pathlib import Path
import numpy as np
import pandas as pd
from dotenv import load_dotenv
from sqlalchemy import create_engine, text


BASE_DIR = Path(__file__).resolve().parent.parent
CLEAN_DIR = BASE_DIR / "dataset" / "clean"
SCHEMA_FILE = BASE_DIR / "sql" / "schema.sql"

STRING_DTYPES = {
    "zip": "string",
    "code": "string",
    "reasoncode": "string",
    "phone": "string",
    "ssn": "string",
    "drivers": "string",
    "passport": "string",
}

MESES_ES = {
    1: "Enero", 2: "Febrero", 3: "Marzo", 4: "Abril",
    5: "Mayo", 6: "Junio", 7: "Julio", 8: "Agosto",
    9: "Septiembre", 10: "Octubre", 11: "Noviembre", 12: "Diciembre",
}

MESES_CORTOS_ES = {
    1: "Ene", 2: "Feb", 3: "Mar", 4: "Abr",
    5: "May", 6: "Jun", 7: "Jul", 8: "Ago",
    9: "Sep", 10: "Oct", 11: "Nov", 12: "Dic",
}

DIAS_ES = {
    1: "Lunes", 2: "Martes", 3: "Miércoles", 4: "Jueves",
    5: "Viernes", 6: "Sábado", 7: "Domingo",
}


def get_db_engine():
    """Construye el engine de SQLAlchemy a partir de las variables definidas en .env."""
    load_dotenv(BASE_DIR / ".env")

    user = os.getenv("POSTGRES_USER", "synthea_admin")
    password = os.getenv("POSTGRES_PASSWORD")
    db_name = os.getenv("POSTGRES_DB", "synthea")
    host = os.getenv("POSTGRES_HOST", "localhost")
    port = os.getenv("POSTGRES_PORT", "5432")

    if not password:
        raise ValueError("POSTGRES_PASSWORD no está definida en el archivo .env")

    url = f"postgresql+psycopg2://{user}:{password}@{host}:{port}/{db_name}"
    return create_engine(url)


def _haversine_km(lat1: pd.Series, lon1: pd.Series, lat2: pd.Series, lon2: pd.Series) -> pd.Series:
    """Calcula la distancia geodésica en kilómetros entre paciente y centro médico."""
    earth_radius_km = 6371.0
    phi1 = np.radians(lat1.astype(float))
    phi2 = np.radians(lat2.astype(float))
    dphi = np.radians(lat2.astype(float) - lat1.astype(float))
    dlambda = np.radians(lon2.astype(float) - lon1.astype(float))

    a = np.sin(dphi / 2.0) ** 2 + np.cos(phi1) * np.cos(phi2) * np.sin(dlambda / 2.0) ** 2
    return (2.0 * earth_radius_km * np.arcsin(np.sqrt(a))).round(2)


def _copy_dataframe(raw_conn, df: pd.DataFrame, table_name: str) -> None:
    """Inserta un DataFrame en PostgreSQL usando COPY FROM STDIN (formato CSV)."""
    buffer = io.StringIO()
    df.to_csv(buffer, index=False, header=False, na_rep="\\N")
    buffer.seek(0)

    cols = ", ".join(df.columns)
    copy_sql = f"COPY {table_name} ({cols}) FROM STDIN WITH (FORMAT CSV, NULL '\\N')"

    with raw_conn.cursor() as cur:
        cur.copy_expert(copy_sql, buffer)


def _build_dim_date(min_date: pd.Timestamp, max_date: pd.Timestamp) -> pd.DataFrame:
    """Construye la dimensión calendario conformada cubriendo años completos."""
    start_date = f"{min_date.year}-01-01"
    end_date = f"{max_date.year}-12-31"
    dates = pd.date_range(start=start_date, end=end_date, freq="D")
    dow_iso = dates.dayofweek + 1  # 1 = Lunes, 7 = Domingo

    return pd.DataFrame({
        "date_id": dates.strftime("%Y%m%d").astype(int),
        "full_date": dates.strftime("%Y-%m-%d"),
        "year": dates.year.astype(int),
        "quarter": dates.quarter.astype(int),
        "quarter_name": "Q" + dates.quarter.astype(str),
        "month_num": dates.month.astype(int),
        "month_name": dates.month.map(MESES_ES),
        "month_short": dates.month.map(MESES_CORTOS_ES),
        "day_of_month": dates.day.astype(int),
        "day_of_week": dow_iso.astype(int),
        "day_name": pd.Series(dow_iso).map(DIAS_ES).values,
        "is_weekend": (dow_iso >= 6),
    })


def build_star_schema_frames(clean_dir: Path = CLEAN_DIR) -> dict[str, pd.DataFrame]:
    """Prepara las 5 dimensiones (incluida dim_date) y las 2 tablas de hechos."""
    patients_raw = pd.read_csv(clean_dir / "patients.csv", dtype=STRING_DTYPES)
    payers_raw = pd.read_csv(clean_dir / "payers.csv", dtype=STRING_DTYPES)
    orgs_raw = pd.read_csv(clean_dir / "organizations.csv", dtype=STRING_DTYPES)
    providers_raw = pd.read_csv(clean_dir / "providers.csv", dtype=STRING_DTYPES)
    encounters_raw = pd.read_csv(clean_dir / "encounters.csv", dtype=STRING_DTYPES)
    conditions_raw = pd.read_csv(clean_dir / "conditions.csv", dtype=STRING_DTYPES)
    medications_raw = pd.read_csv(clean_dir / "medications.csv", dtype=STRING_DTYPES)
    procedures_raw = pd.read_csv(clean_dir / "procedures.csv", dtype=STRING_DTYPES)

    # 1. dim_patients (homologamos state='MA' para cruzar con organizations y providers)
    dim_patients = patients_raw.rename(columns={
        "id": "patient_id",
        "first": "first_name",
        "last": "last_name",
    }).copy()
    dim_patients["state"] = dim_patients["state"].replace({"Massachusetts": "MA"})
    dim_patients["patient_segment"] = "Unassigned"

    # 2. dim_payers
    dim_payers = payers_raw.rename(columns={"id": "payer_id"}).copy()

    # 3. dim_organizations (homologamos city a Title Case para cruzar con dim_patients)
    dim_organizations = orgs_raw.rename(columns={"id": "organization_id"}).copy()
    dim_organizations["city"] = dim_organizations["city"].astype("string").str.title()

    # 4. dim_providers (homologamos city a Title Case)
    dim_providers = providers_raw.rename(columns={"id": "provider_id"}).copy()
    dim_providers["city"] = dim_providers["city"].astype("string").str.title()

    # 5. fact_encounters (agregamos distancia Haversine, conteo de ítems y date_id)
    fact_encounters = encounters_raw.rename(columns={
        "id": "encounter_id",
        "start": "start_at",
        "stop": "stop_at",
        "encounterclass": "encounter_class",
        "reasoncode": "reason_code",
        "reasondescription": "reason_description",
    }).copy()

    enc_dates = pd.to_datetime(fact_encounters["start_at"], format="mixed", utc=True).dt.tz_localize(None)
    fact_encounters["date_id"] = enc_dates.dt.strftime("%Y%m%d").astype(int)

    geo_merge = (
        fact_encounters[["encounter_id", "patient_id", "organization_id"]]
        .merge(dim_patients[["patient_id", "lat", "lon"]], on="patient_id", how="left")
        .merge(
            dim_organizations[["organization_id", "lat", "lon"]],
            on="organization_id",
            how="left",
            suffixes=("_pat", "_org"),
        )
    )
    fact_encounters["travel_distance_km"] = _haversine_km(
        geo_merge["lat_pat"],
        geo_merge["lon_pat"],
        geo_merge["lat_org"],
        geo_merge["lon_org"],
    )

    cond_counts = conditions_raw.groupby("encounter_id").size().rename("conditions_count")
    med_counts = medications_raw.groupby("encounter_id").size().rename("medications_count")
    proc_counts = procedures_raw.groupby("encounter_id").size().rename("procedures_count")

    fact_encounters = (
        fact_encounters
        .merge(cond_counts, on="encounter_id", how="left")
        .merge(med_counts, on="encounter_id", how="left")
        .merge(proc_counts, on="encounter_id", how="left")
    )
    for col in ["conditions_count", "medications_count", "procedures_count"]:
        fact_encounters[col] = fact_encounters[col].fillna(0).astype(int)

    fact_encounters = fact_encounters[[
        "encounter_id", "patient_id", "organization_id", "provider_id", "payer_id", "date_id",
        "start_at", "stop_at", "encounter_year", "encounter_class", "code", "description",
        "reason_code", "reason_description", "base_encounter_cost", "total_claim_cost",
        "payer_coverage", "patient_out_of_pocket", "claim_coverage_rate_pct",
        "duration_minutes", "duration_category", "travel_distance_km",
        "conditions_count", "medications_count", "procedures_count",
    ]]

    # 6. fact_clinical_items (unificación vertical heredando org/provider/payer y date_id)
    enc_lookup = fact_encounters[["encounter_id", "organization_id", "provider_id", "payer_id"]]

    # 6a. Conditions -> Clinical Items
    cond_items = conditions_raw.merge(enc_lookup, on="encounter_id", how="left")
    cond_df = pd.DataFrame({
        "item_type": "Condition",
        "patient_id": cond_items["patient_id"],
        "encounter_id": cond_items["encounter_id"],
        "organization_id": cond_items["organization_id"],
        "provider_id": cond_items["provider_id"],
        "payer_id": cond_items["payer_id"],
        "start_at": pd.to_datetime(cond_items["start"]),
        "stop_at": pd.to_datetime(cond_items["stop"]),
        "item_year": pd.to_datetime(cond_items["start"]).dt.year,
        "code": cond_items["code"],
        "description": cond_items["description"],
        "category": cond_items["condition_group"],
        "reason_code": "None",
        "reason_description": "Not Applicable",
        "status": cond_items["condition_status"],
        "cost_tier": "Not Applicable",
        "duration_days": cond_items["duration_days"],
        "quantity": 1,
        "base_cost": 0.00,
        "total_cost": 0.00,
        "payer_coverage": np.nan,
        "patient_out_of_pocket": np.nan,
        "coverage_rate_pct": np.nan,
    })

    # 6b. Medications -> Clinical Items
    med_items = medications_raw.merge(
        fact_encounters[["encounter_id", "organization_id", "provider_id"]],
        on="encounter_id",
        how="left",
    )
    med_df = pd.DataFrame({
        "item_type": "Medication",
        "patient_id": med_items["patient_id"],
        "encounter_id": med_items["encounter_id"],
        "organization_id": med_items["organization_id"],
        "provider_id": med_items["provider_id"],
        "payer_id": med_items["payer_id"],
        "start_at": med_items["start"],
        "stop_at": med_items["stop"],
        "item_year": med_items["prescription_year"],
        "code": med_items["code"],
        "description": med_items["description"],
        "category": med_items["medication_category"],
        "reason_code": med_items["reasoncode"],
        "reason_description": med_items["reasondescription"],
        "status": med_items["medication_status"],
        "cost_tier": "Not Applicable",
        "duration_days": med_items["treatment_duration_days"],
        "quantity": med_items["dispenses"].astype(int),
        "base_cost": med_items["base_cost"],
        "total_cost": med_items["total_cost"],
        "payer_coverage": med_items["payer_coverage"],
        "patient_out_of_pocket": med_items["patient_out_of_pocket"],
        "coverage_rate_pct": med_items["med_coverage_rate_pct"],
    })

    # 6c. Procedures -> Clinical Items
    proc_items = procedures_raw.merge(enc_lookup, on="encounter_id", how="left")
    proc_df = pd.DataFrame({
        "item_type": "Procedure",
        "patient_id": proc_items["patient_id"],
        "encounter_id": proc_items["encounter_id"],
        "organization_id": proc_items["organization_id"],
        "provider_id": proc_items["provider_id"],
        "payer_id": proc_items["payer_id"],
        "start_at": proc_items["date"],
        "stop_at": pd.NaT,
        "item_year": proc_items["procedure_year"],
        "code": proc_items["code"],
        "description": proc_items["description"],
        "category": proc_items["procedure_category"],
        "reason_code": proc_items["reasoncode"],
        "reason_description": proc_items["reasondescription"],
        "status": "Completed",
        "cost_tier": proc_items["cost_tier"],
        "duration_days": np.nan,
        "quantity": 1,
        "base_cost": proc_items["base_cost"],
        "total_cost": proc_items["base_cost"],
        "payer_coverage": np.nan,
        "patient_out_of_pocket": np.nan,
        "coverage_rate_pct": np.nan,
    })

    fact_clinical_items = pd.concat([cond_df, med_df, proc_df], ignore_index=True)
    item_dates = pd.to_datetime(fact_clinical_items["start_at"], format="mixed", utc=True).dt.tz_localize(None)
    fact_clinical_items["date_id"] = item_dates.dt.strftime("%Y%m%d").astype(int)

    # 7. dim_date (se genera al final para abarcar el rango exacto de ambas fact tables,
    #    pero se devuelve antes de las facts para respetar las Foreign Keys al hacer COPY)
    min_date = min(enc_dates.min(), item_dates.min())
    max_date = max(enc_dates.max(), item_dates.max())
    dim_date = _build_dim_date(min_date, max_date)

    return {
        "dim_patients": dim_patients,
        "dim_payers": dim_payers,
        "dim_organizations": dim_organizations,
        "dim_providers": dim_providers,
        "dim_date": dim_date,
        "fact_encounters": fact_encounters,
        "fact_clinical_items": fact_clinical_items,
    }


def load_to_postgres() -> None:
    engine = get_db_engine()
    print(f"Conectando a PostgreSQL ({engine.url.host}:{engine.url.port}/{engine.url.database})...")

    ddl_sql = SCHEMA_FILE.read_text(encoding="utf-8")
    tables = build_star_schema_frames()

    raw_conn = engine.raw_connection()
    try:
        with raw_conn.cursor() as cur:
            cur.execute(ddl_sql)
        print("Esquema DDL creado correctamente desde sql/schema.sql.\n")

        for table_name, df in tables.items():
            _copy_dataframe(raw_conn, df, table_name)
            print(f"  [OK] {table_name:<22} -> {len(df):>7,} filas cargadas")

        raw_conn.commit()
    except Exception:
        raw_conn.rollback()
        raise
    finally:
        raw_conn.close()

    # Verificación final de conteos directamente desde PostgreSQL
    print("\nVerificando registros en PostgreSQL:")
    with engine.connect() as conn:
        for table_name in tables:
            count = conn.execute(text(f"SELECT COUNT(*) FROM {table_name}")).scalar()
            print(f"  SELECT COUNT(*) FROM {table_name:<22} = {count:,}")

    print("\nCarga finalizada con éxito. Base lista para Metabase y Machine Learning.")


if __name__ == "__main__":
    load_to_postgres()