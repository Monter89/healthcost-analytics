import pandas as pd
from sqlalchemy import text
from etl.load_postgres import BASE_DIR, CLEAN_DIR, get_db_engine

RAW_DIR = BASE_DIR / "raw_data"


def verify_pipeline() -> None:
    engine = get_db_engine()

    # 1. Comparación de totales financieros: Raw vs. Clean CSV
    raw_enc = pd.read_csv(RAW_DIR / "encounters.csv")
    clean_enc = pd.read_csv(CLEAN_DIR / "encounters.csv")

    raw_med = pd.read_csv(RAW_DIR / "medications.csv")
    clean_med = pd.read_csv(CLEAN_DIR / "medications.csv")

    raw_proc = pd.read_csv(RAW_DIR / "procedures.csv")
    clean_proc = pd.read_csv(CLEAN_DIR / "procedures.csv")

    assert len(raw_enc) == len(clean_enc), "Diferencia de filas en encounters"
    assert round(raw_enc["TOTAL_CLAIM_COST"].sum(), 2) == round(clean_enc["total_claim_cost"].sum(), 2), \
        "Diferencia de costos en encounters (Raw vs Clean)"

    assert len(raw_med) == len(clean_med), "Diferencia de filas en medications"
    assert round(raw_med["TOTALCOST"].sum(), 2) == round(clean_med["total_cost"].sum(), 2), \
        "Diferencia de costos en medications (Raw vs Clean)"

    assert len(raw_proc) == len(clean_proc), "Diferencia de filas en procedures"
    assert round(raw_proc["BASE_COST"].sum(), 2) == round(clean_proc["base_cost"].sum(), 2), \
        "Diferencia de costos en procedures (Raw vs Clean)"

    # 2. Comparación Clean CSV vs. PostgreSQL
    with engine.connect() as conn:
        pg_enc_cost = float(conn.execute(text("SELECT SUM(total_claim_cost) FROM fact_encounters")).scalar())
        pg_med_cost = float(conn.execute(text(
            "SELECT SUM(total_cost) FROM fact_clinical_items WHERE item_type = 'Medication'"
        )).scalar())
        pg_proc_cost = float(conn.execute(text(
            "SELECT SUM(total_cost) FROM fact_clinical_items WHERE item_type = 'Procedure'"
        )).scalar())
        pg_timeline_rows = int(conn.execute(text("SELECT COUNT(*) FROM vw_patient_timeline")).scalar())

    assert round(clean_enc["total_claim_cost"].sum(), 2) == round(pg_enc_cost, 2), \
        "Diferencia de costos en encounters (Clean vs PostgreSQL)"
    assert round(clean_med["total_cost"].sum(), 2) == round(pg_med_cost, 2), \
        "Diferencia de costos en medications (Clean vs PostgreSQL)"
    assert round(clean_proc["base_cost"].sum(), 2) == round(pg_proc_cost, 2), \
        "Diferencia de costos en procedures (Clean vs PostgreSQL)"
    assert pg_timeline_rows == (len(clean_enc) + len(raw_med) + len(raw_proc) + len(pd.read_csv(RAW_DIR / "conditions.csv"))), \
        "Conteo inconsistente en vw_patient_timeline"

    print("[OK] Reconciliación 3-way (Raw -> Clean -> PostgreSQL) aprobada al 100%.")
    print(f"     - Encounters total_claim_cost : ${pg_enc_cost:,.2f}")
    print(f"     - Medications total_cost      : ${pg_med_cost:,.2f}")
    print(f"     - Procedures total_cost       : ${pg_proc_cost:,.2f}")
    print(f"     - Eventos en timeline         : {pg_timeline_rows:,}")


if __name__ == "__main__":
    verify_pipeline()