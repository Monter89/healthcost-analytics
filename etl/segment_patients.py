import numpy as np
import pandas as pd
from sklearn.cluster import KMeans
from sklearn.metrics import silhouette_score
from sklearn.preprocessing import StandardScaler
from sqlalchemy import text
from etl.load_postgres import get_db_engine


FEATURES_SQL = """
WITH enc_agg AS (
    SELECT
        patient_id,
        COUNT(*) AS total_encounters,
        AVG(CASE WHEN encounter_class IN ('Emergency', 'Inpatient', 'Urgent Care') THEN 1.0 ELSE 0.0 END) AS acute_ratio,
        AVG(CASE WHEN encounter_class = 'Wellness' THEN 1.0 ELSE 0.0 END) AS wellness_ratio,
        COALESCE(SUM(total_claim_cost), 0) AS enc_total_cost,
        COALESCE(SUM(patient_out_of_pocket), 0) AS enc_oop_cost,
        COALESCE(AVG(travel_distance_km), 0) AS avg_travel_km
    FROM fact_encounters
    GROUP BY patient_id
),
items_agg AS (
    SELECT
        patient_id,
        COUNT(*) FILTER (WHERE item_type = 'Condition' AND status = 'Active / Chronic') AS active_chronic_conditions,
        COUNT(DISTINCT code) FILTER (WHERE item_type = 'Medication') AS distinct_medications,
        COALESCE(SUM(total_cost), 0) AS items_total_cost,
        COALESCE(SUM(patient_out_of_pocket), 0) AS items_oop_cost
    FROM fact_clinical_items
    GROUP BY patient_id
)
SELECT
    p.patient_id,
    p.age,
    COALESCE(e.total_encounters, 0) AS total_encounters,
    COALESCE(e.acute_ratio, 0) AS acute_ratio,
    COALESCE(e.wellness_ratio, 0) AS wellness_ratio,
    COALESCE(e.enc_total_cost, 0) + COALESCE(i.items_total_cost, 0) AS total_combined_cost,
    COALESCE(e.enc_oop_cost, 0) + COALESCE(i.items_oop_cost, 0) AS total_oop_cost,
    COALESCE(i.active_chronic_conditions, 0) AS active_chronic_conditions,
    COALESCE(i.distinct_medications, 0) AS distinct_medications,
    COALESCE(e.avg_travel_km, 0) AS avg_travel_km
FROM dim_patients p
LEFT JOIN enc_agg e ON p.patient_id = e.patient_id
LEFT JOIN items_agg i ON p.patient_id = i.patient_id;
"""


def _assign_business_labels(df: pd.DataFrame) -> dict[int, str]:
    """Asigna etiquetas clínicas interpretables según el perfil promedio de cada clúster."""
    summary = df.groupby("cluster").agg(
        mean_cost=("total_combined_cost", "mean"),
        mean_chronic=("active_chronic_conditions", "mean"),
        mean_acute=("acute_ratio", "mean"),
    )

    remaining = set(summary.index)
    mapping: dict[int, str] = {}

    # 1. Mayor gasto acumulado combinado
    high_cost_id = int(summary.loc[list(remaining), "mean_cost"].idxmax())
    mapping[high_cost_id] = "High-Cost / Complex Care"
    remaining.remove(high_cost_id)

    # 2. Mayor carga de condiciones crónicas activas
    chronic_id = int(summary.loc[list(remaining), "mean_chronic"].idxmax())
    mapping[chronic_id] = "Chronic / Polymedicated"
    remaining.remove(chronic_id)

    # 3. Mayor proporción de consultas de urgencia/episódicas
    acute_id = int(summary.loc[list(remaining), "mean_acute"].idxmax())
    mapping[acute_id] = "Episodic / Acute Care"
    remaining.remove(acute_id)

    # 4. Perfil preventivo de menor consumo
    preventive_id = int(remaining.pop())
    mapping[preventive_id] = "Low-Risk / Preventive"

    return mapping


def run_segmentation(n_clusters: int = 4) -> None:
    engine = get_db_engine()
    df = pd.read_sql(FEATURES_SQL, engine)

    X = pd.DataFrame({
        "age": df["age"].astype(float),
        "log_encounters": np.log1p(df["total_encounters"].astype(float)),
        "acute_ratio": df["acute_ratio"].astype(float),
        "wellness_ratio": df["wellness_ratio"].astype(float),
        "log_total_cost": np.log1p(df["total_combined_cost"].astype(float)),
        "log_oop_cost": np.log1p(df["total_oop_cost"].astype(float)),
        "active_chronic_conditions": df["active_chronic_conditions"].astype(float),
        "log_medications": np.log1p(df["distinct_medications"].astype(float)),
        "avg_travel_km": df["avg_travel_km"].astype(float),
    })

    scaler = StandardScaler()
    X_scaled = scaler.fit_transform(X)

    model = KMeans(n_clusters=n_clusters, random_state=42, n_init=20)
    df["cluster"] = model.fit_predict(X_scaled)

    sil_score = silhouette_score(X_scaled, df["cluster"])
    label_map = _assign_business_labels(df)
    df["patient_segment"] = df["cluster"].map(label_map)

    with engine.begin() as conn:
        conn.execute(text("""
            ALTER TABLE dim_patients
            ADD COLUMN IF NOT EXISTS patient_segment VARCHAR(50) DEFAULT 'Unassigned';
        """))
        df[["patient_id", "patient_segment"]].to_sql(
            "_tmp_patient_segments", conn, if_exists="replace", index=False
        )
        conn.execute(text("""
            UPDATE dim_patients p
            SET patient_segment = t.patient_segment
            FROM _tmp_patient_segments t
            WHERE p.patient_id = t.patient_id;
        """))
        conn.execute(text("DROP TABLE _tmp_patient_segments;"))

    profile = (
        df.groupby("patient_segment")
        .agg(
            pacientes=("patient_id", "count"),
            edad_media=("age", "mean"),
            visitas_prom=("total_encounters", "mean"),
            urgencias_pct=("acute_ratio", lambda s: (s * 100).mean()),
            cronicas_prom=("active_chronic_conditions", "mean"),
            farmacos_distintos=("distinct_medications", "mean"),
            gasto_total_prom=("total_combined_cost", "mean"),
            bolsillo_prom=("total_oop_cost", "mean"),
        )
        .round(2)
        .sort_values("gasto_total_prom", ascending=False)
    )

    print(f"[OK] Segmentación K-Means completada (k={n_clusters} | Silhouette Score: {sil_score:.3f})\n")
    print(profile.to_string())


if __name__ == "__main__":
    run_segmentation()