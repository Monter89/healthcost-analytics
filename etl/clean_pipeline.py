from pathlib import Path
import numpy as np
import pandas as pd


# Rutas del proyecto resueltas dinámicamente desde etl/clean_pipeline.py
BASE_DIR = Path(__file__).resolve().parent.parent
RAW_DIR = BASE_DIR / "raw_data"
CLEAN_DIR = BASE_DIR / "dataset" / "clean"


def _clean_synthea_name(series: pd.Series) -> pd.Series:
    """Elimina los sufijos numéricos que Synthea agrega a nombres propios (ej. 'John123' -> 'John')."""
    return (
        series.astype("string")
        .fillna("")
        .str.replace(r"\d+", "", regex=True)
        .str.strip()
    )


def _format_us_zip(series: pd.Series, fill_value: str = "None") -> pd.Series:
    """Normaliza códigos postales evitando '.0' y preservando ceros iniciales (ej. 2472.0 -> '02472')."""
    def _parse(val):
        if pd.isna(val):
            return fill_value
        text = str(val).strip()
        if text.endswith(".0"):
            text = text[:-2]
        return text.zfill(5) if text.isdigit() and len(text) < 5 else text

    return series.apply(_parse).astype("string")


def clean_patients(df_raw: pd.DataFrame, reference_date: pd.Timestamp) -> pd.DataFrame:
    df = df_raw.copy()
    df.columns = df.columns.str.lower()

    df["birthdate"] = pd.to_datetime(df["birthdate"])
    df["deathdate"] = pd.to_datetime(df["deathdate"])

    for col in ["first", "last", "maiden"]:
        if col in df.columns:
            df[col] = _clean_synthea_name(df[col]).replace("", "None")

    for col in ["prefix", "suffix", "drivers", "passport"]:
        if col in df.columns:
            df[col] = df[col].astype("string").fillna("None").str.strip()

    if "zip" in df.columns:
        df["zip"] = _format_us_zip(df["zip"], fill_value="None")

    if "marital" in df.columns:
        df["marital"] = df["marital"].astype("string").fillna("Unknown").str.strip()

    df["full_name"] = (df["first"] + " " + df["last"]).str.strip()
    df["patient_status"] = np.where(df["deathdate"].isna(), "Alive", "Deceased")

    end_date = df["deathdate"].fillna(reference_date)
    df["age"] = ((end_date - df["birthdate"]).dt.days // 365.25).clip(lower=0).astype(int)

    cond_age = [
        df["age"] < 18,
        df["age"] < 35,
        df["age"] < 55,
        df["age"] < 75,
    ]
    cat_age = ["0-17 (Pediatric)", "18-34 (Young Adult)", "35-54 (Adult)", "55-74 (Senior)"]
    df["age_group"] = np.select(cond_age, cat_age, default="75+ (Elderly)")

    total_spend = df["healthcare_expenses"] + df["healthcare_coverage"]
    df["coverage_ratio_pct"] = np.where(
        total_spend > 0,
        (df["healthcare_coverage"] / total_spend * 100).round(2),
        0.0,
    )

    return df


def clean_payers(df_raw: pd.DataFrame) -> pd.DataFrame:
    df = df_raw.copy()
    df.columns = df.columns.str.lower()

    df["name"] = (
        df["name"]
        .astype("string")
        .str.strip()
        .replace({"NO_INSURANCE": "No Insurance", "no_insurance": "No Insurance"})
    )

    for col in ["address", "city", "state_headquartered", "phone"]:
        if col in df.columns:
            df[col] = df[col].astype("string").fillna("Not Applicable").str.strip()

    if "zip" in df.columns:
        df["zip"] = _format_us_zip(df["zip"], fill_value="Not Applicable")

    name_lower = df["name"].str.lower()
    cond_payer = [
        name_lower.str.contains(r"no[_ ]insurance", regex=True),
        name_lower.str.contains(r"medicare|medicaid|dual eligible|veterans|tricare", regex=True),
    ]
    cat_payer = ["Uninsured", "Public / Government"]
    df["payer_type"] = np.select(cond_payer, cat_payer, default="Private Insurance")

    total_enc = df["covered_encounters"] + df["uncovered_encounters"]
    df["encounter_coverage_rate_pct"] = np.where(
        total_enc > 0,
        (df["covered_encounters"] / total_enc * 100).round(2),
        0.0,
    )

    return df


def clean_organizations(df_raw: pd.DataFrame) -> pd.DataFrame:
    df = df_raw.copy()
    df.columns = df.columns.str.lower()

    if "phone" in df.columns:
        df["phone"] = df["phone"].astype("string").fillna("None").str.strip()

    if "zip" in df.columns:
        df["zip"] = _format_us_zip(df["zip"], fill_value="None")

    name_lower = df["name"].str.lower()
    cond_org = [
        name_lower.str.contains(r"hospital|medical center|infirmary", regex=True),
        name_lower.str.contains(r"urgent care|emergency", regex=True),
        name_lower.str.contains(r"clinic|health center|primary care|family|associates|care", regex=True),
    ]
    cat_org = ["Hospital", "Urgent Care", "Clinic / Primary Care"]
    df["facility_type"] = np.select(cond_org, cat_org, default="Other Facility")

    df["revenue_per_visit"] = np.where(
        df["utilization"] > 0,
        (df["revenue"] / df["utilization"]).round(2),
        0.0,
    )

    return df


def clean_providers(df_raw: pd.DataFrame) -> pd.DataFrame:
    df = df_raw.copy()
    df.columns = df.columns.str.lower()

    df = df.rename(columns={"organization": "organization_id"})
    df["name"] = _clean_synthea_name(df["name"])
    df["speciality"] = df["speciality"].astype("string").fillna("General Practice").str.strip().str.title()

    if "zip" in df.columns:
        df["zip"] = _format_us_zip(df["zip"], fill_value="None")

    spec_lower = df["speciality"].str.lower()
    cond_spec = [
        spec_lower.str.contains(
            r"general practice|family practice|internal medicine|pediatrics|nurse practitioner|physician assistant|geriatrics|obstetrics",
            regex=True,
        ),
        spec_lower.str.contains(
            r"psych|mental|behavioral|social worker|counselor|addiction",
            regex=True,
        ),
        spec_lower.str.contains(
            r"physical therapy|occupational therapy|chiropractic|speech|dietitian|nutrition|optometry|podiatry|audiology",
            regex=True,
        ),
    ]
    cat_spec = [
        "Primary Care",
        "Mental & Behavioral Health",
        "Allied Health & Therapy",
    ]
    df["speciality_group"] = np.select(
        cond_spec,
        cat_spec,
        default="Medical & Surgical Specialties",
    )

    return df


def clean_encounters(df_raw: pd.DataFrame) -> pd.DataFrame:
    df = df_raw.copy()
    df.columns = df.columns.str.lower()

    df = df.rename(columns={
        "patient": "patient_id",
        "organization": "organization_id",
        "provider": "provider_id",
        "payer": "payer_id",
    })

    df["start"] = pd.to_datetime(df["start"], utc=True).dt.tz_localize(None)
    df["stop"] = pd.to_datetime(df["stop"], utc=True).dt.tz_localize(None)

    df["code"] = df["code"].astype("string")
    df["reasoncode"] = df["reasoncode"].apply(lambda x: f"{x:.0f}" if pd.notna(x) else "None")
    df["reasondescription"] = df["reasondescription"].astype("string").fillna("No Diagnosis / Routine")

    clase_map = {
        "wellness": "Wellness",
        "ambulatory": "Ambulatory",
        "outpatient": "Outpatient",
        "urgentcare": "Urgent Care",
        "emergency": "Emergency",
        "inpatient": "Inpatient",
    }
    df["encounterclass"] = (
        df["encounterclass"]
        .map(clase_map)
        .fillna(df["encounterclass"].str.title())
    )

    df["patient_out_of_pocket"] = (df["total_claim_cost"] - df["payer_coverage"]).round(2)
    df["claim_coverage_rate_pct"] = np.where(
        df["total_claim_cost"] > 0,
        (df["payer_coverage"] / df["total_claim_cost"] * 100).round(2),
        0.0,
    )

    df["duration_minutes"] = ((df["stop"] - df["start"]).dt.total_seconds() / 60).clip(lower=0).round(1)
    cond_dur = [
        df["duration_minutes"] <= 30,
        df["duration_minutes"] <= 60,
        df["duration_minutes"] <= 1440,
    ]
    cat_dur = ["<= 30 min", "31 - 60 min", "1 - 24 hrs"]
    df["duration_category"] = np.select(cond_dur, cat_dur, default="> 24 hrs")

    df["encounter_year"] = df["start"].dt.year

    return df


def clean_conditions(df_raw: pd.DataFrame) -> pd.DataFrame:
    df = df_raw.copy()
    df.columns = df.columns.str.lower()

    df = df.rename(columns={
        "patient": "patient_id",
        "encounter": "encounter_id",
    })

    df["start"] = pd.to_datetime(df["start"])
    df["stop"] = pd.to_datetime(df["stop"])

    df["code"] = df["code"].astype("string")
    df["description"] = (
        df["description"]
        .astype("string")
        .str.replace(r"\s*\([^)]*\)$", "", regex=True)
        .str.strip()
    )

    df["condition_status"] = np.where(df["stop"].isna(), "Active / Chronic", "Resolved")
    df["duration_days"] = (df["stop"] - df["start"]).dt.days.clip(lower=0)

    desc_lower = df["description"].str.lower()
    cond_grupos = [
        desc_lower.str.contains(
            r"sinusitis|pharyngitis|bronchitis|pneumonia|influenza|otitis|streptococcal|infection|tuberculosis|covid|respiratory|asthma",
            regex=True,
        ),
        desc_lower.str.contains(
            r"hypertension|diabetes|prediabetes|obesity|body mass index|anemia|hyperlipidemia|osteoarthritis|osteoporosis|chronic kidney|heart|coronary|stroke",
            regex=True,
        ),
        desc_lower.str.contains(
            r"pregnancy|miscarriage|preeclampsia|gestational|childbirth|fetus|maternal",
            regex=True,
        ),
    ]
    cat_grupos = [
        "Respiratory & Infectious",
        "Chronic & Metabolic",
        "Pregnancy & Maternal",
    ]
    df["condition_group"] = np.select(cond_grupos, cat_grupos, default="Other Clinical Conditions")

    return df


def clean_medications(df_raw: pd.DataFrame) -> pd.DataFrame:
    df = df_raw.copy()
    df.columns = df.columns.str.lower()

    df = df.rename(columns={
        "patient": "patient_id",
        "payer": "payer_id",
        "encounter": "encounter_id",
        "totalcost": "total_cost",
    })

    df["start"] = pd.to_datetime(df["start"], utc=True).dt.tz_localize(None)
    df["stop"] = pd.to_datetime(df["stop"], utc=True).dt.tz_localize(None)

    df["code"] = df["code"].astype("string")
    df["description"] = (
        df["description"]
        .astype("string")
        .str.replace(r"\s+", " ", regex=True)
        .str.strip()
    )

    df["reasoncode"] = df["reasoncode"].apply(lambda x: f"{x:.0f}" if pd.notna(x) else "None")
    df["reasondescription"] = (
        df["reasondescription"]
        .astype("string")
        .fillna("Preventive / Unspecified")
        .str.replace(r"\s*\([^)]*\)$", "", regex=True)
        .str.strip()
    )

    df["medication_status"] = np.where(df["stop"].isna(), "Active", "Completed")
    df["treatment_duration_days"] = (
        ((df["stop"] - df["start"]).dt.total_seconds() / 86400).clip(lower=0).round(1)
    )

    df["patient_out_of_pocket"] = ((df["total_cost"] - df["payer_coverage"]).clip(lower=0)).round(2)
    df["med_coverage_rate_pct"] = np.where(
        df["total_cost"] > 0,
        (df["payer_coverage"] / df["total_cost"] * 100).clip(upper=100).round(2),
        0.0,
    )

    med_lower = df["description"].str.lower()
    cond_med = [
        med_lower.str.contains(
            r"hydrochlorothiazide|atenolol|amlodipine|olmesartan|simvastatin|lisinopril|losartan|metoprolol|atorvastatin|warfarin|clopidogrel|furosemide|nitroglycerin|verapamil|diltiazem|aspirin",
            regex=True,
        ),
        med_lower.str.contains(
            r"insulin|metformin|glipizide|sitagliptin|liraglutide|empagliflozin|epoetin",
            regex=True,
        ),
        med_lower.str.contains(
            r"albuterol|fluticasone|budesonide|montelukast|ipratropium|tiotropium|salmeterol",
            regex=True,
        ),
        med_lower.str.contains(
            r"amoxicillin|acetaminophen|ibuprofen|naproxen|azithromycin|cephalexin|ciprofloxacin|doxycycline|penicillin|oxycodone|tramadol|morphine",
            regex=True,
        ),
        med_lower.str.contains(
            r"etonogestrel|ethinyl estradiol|levonorgestrel|norethindrone|medroxyprogesterone|yaz|mirena",
            regex=True,
        ),
    ]
    cat_med = [
        "Cardiovascular & Antihypertensive",
        "Diabetes & Metabolic",
        "Respiratory & Inhalers",
        "Antibiotics & Pain Relief",
        "Contraceptives & Hormonal",
    ]
    df["medication_category"] = np.select(cond_med, cat_med, default="Other Medications")
    df["prescription_year"] = df["start"].dt.year

    return df


def clean_procedures(df_raw: pd.DataFrame) -> pd.DataFrame:
    df = df_raw.copy()
    df.columns = df.columns.str.lower()

    df = df.rename(columns={
        "patient": "patient_id",
        "encounter": "encounter_id",
    })

    df["date"] = pd.to_datetime(df["date"], utc=True).dt.tz_localize(None)

    df["code"] = df["code"].astype("string")
    df["description"] = (
        df["description"]
        .astype("string")
        .str.replace(r"\s*\([^)]*\)$", "", regex=True)
        .str.strip()
    )

    df["reasoncode"] = df["reasoncode"].apply(lambda x: f"{x:.0f}" if pd.notna(x) else "None")
    df["reasondescription"] = (
        df["reasondescription"]
        .astype("string")
        .fillna("Preventive / Unspecified")
        .str.replace(r"\s*\([^)]*\)$", "", regex=True)
        .str.strip()
    )

    proc_lower = df["description"].str.lower()
    cond_proc = [
        proc_lower.str.contains(
            r"reconciliation|counseling|education|care plan|discharge|referral|review of systems",
            regex=True,
        ),
        proc_lower.str.contains(
            r"uterine|fetal|pregnancy|prenatal|obstetric|childbirth|delivery|contraceptive|intrauterine",
            regex=True,
        ),
        proc_lower.str.contains(
            r"culture|examination|hemoglobin|hematocrit|platelet|colonoscopy|biopsy|x-ray|radiography|ultrasound|tomography|mri|ecg|electrocardiogram|echocardiography|screening|test|panel|measurement|assessment|evaluation",
            regex=True,
        ),
        proc_lower.str.contains(
            r"dialysis|chemotherapy|radiation|cardioversion|immunotherapy|injection|infusion|surgery|excision|resection|incision|transplant|catheterization|intubation|therapy|rehabilitation|suture",
            regex=True,
        ),
    ]
    cat_proc = [
        "Care Management & Preventive",
        "Prenatal & Maternal Care",
        "Diagnostics & Lab Tests",
        "Therapeutic & Specialized",
    ]
    df["procedure_category"] = np.select(cond_proc, cat_proc, default="Other Procedures")

    cond_cost = [
        df["base_cost"] < 1000,
        df["base_cost"] <= 5000,
    ]
    cat_cost = [
        "Low (< $1,000)",
        "Medium ($1,000 - $5,000)",
    ]
    df["cost_tier"] = np.select(cond_cost, cat_cost, default="High (> $5,000)")
    df["procedure_year"] = df["date"].dt.year

    return df


def validate_foreign_keys(tables: dict[str, pd.DataFrame]) -> None:
    """Verifica la integridad referencial entre hechos y dimensiones antes de exportar."""
    checks = [
        ("providers", "organization_id", "organizations", "id"),
        ("encounters", "patient_id", "patients", "id"),
        ("encounters", "organization_id", "organizations", "id"),
        ("encounters", "provider_id", "providers", "id"),
        ("encounters", "payer_id", "payers", "id"),
        ("conditions", "patient_id", "patients", "id"),
        ("conditions", "encounter_id", "encounters", "id"),
        ("medications", "patient_id", "patients", "id"),
        ("medications", "encounter_id", "encounters", "id"),
        ("medications", "payer_id", "payers", "id"),
        ("procedures", "patient_id", "patients", "id"),
        ("procedures", "encounter_id", "encounters", "id"),
    ]

    for child_tbl, fk_col, parent_tbl, pk_col in checks:
        invalid_count = (~tables[child_tbl][fk_col].isin(tables[parent_tbl][pk_col])).sum()
        if invalid_count > 0:
            raise ValueError(
                f"Error de integridad referencial: {invalid_count} registros huérfanos en "
                f"{child_tbl}.{fk_col} -> {parent_tbl}.{pk_col}"
            )


def run_pipeline(raw_dir: Path = RAW_DIR, clean_dir: Path = CLEAN_DIR) -> dict[str, pd.DataFrame]:
    clean_dir.mkdir(parents=True, exist_ok=True)
    print(f"Iniciando ETL desde: {raw_dir}")

    encounters_clean = clean_encounters(pd.read_csv(raw_dir / "encounters.csv"))
    ref_date = encounters_clean["start"].max()

    tables = {
        "patients": clean_patients(pd.read_csv(raw_dir / "patients.csv"), reference_date=ref_date),
        "payers": clean_payers(pd.read_csv(raw_dir / "payers.csv")),
        "organizations": clean_organizations(pd.read_csv(raw_dir / "organizations.csv")),
        "providers": clean_providers(pd.read_csv(raw_dir / "providers.csv")),
        "encounters": encounters_clean,
        "conditions": clean_conditions(pd.read_csv(raw_dir / "conditions.csv")),
        "medications": clean_medications(pd.read_csv(raw_dir / "medications.csv")),
        "procedures": clean_procedures(pd.read_csv(raw_dir / "procedures.csv")),
    }

    validate_foreign_keys(tables)
    print("Integridad referencial (PK/FK) verificada sin registros huérfanos.\n")

    for name, df in tables.items():
        out_path = clean_dir / f"{name}.csv"
        df.to_csv(out_path, index=False, encoding="utf-8", na_rep="")
        print(f"  [OK] {name:<14} -> {df.shape[0]:>6,} filas x {df.shape[1]:>2} cols | {out_path.name}")

    print(f"\nPipeline finalizado. Archivos listos en: {clean_dir}")
    return tables


if __name__ == "__main__":
    run_pipeline()