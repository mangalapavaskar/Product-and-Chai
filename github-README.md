# Product-and-Chai ☕
### A Technical PM's working notebook of data analysis, product frameworks, and hard-won platform lessons.

---

## air-quality-analysis.sql

### What this is

A SQL analysis of EPA public air quality data — written from a **product manager's perspective**, not a data engineer's.

Every query answers a business question first. The SQL is the mechanism; the question is the point.

This analysis draws on real problems I faced as PM at Picarro, where I owned an AI/ML platform monitoring industrial air quality and emissions across 25+ global deployments. We were receiving ~50 support tickets per day from customers who couldn't distinguish real contaminant events from instrument noise. The queries in this file are the analytical framing I used to define the problem precisely enough for a data science team to model it.

---

### The questions this analysis answers

| Section | Business Question |
|---|---|
| **1. Data Quality** | Can we trust this data? Where are the coverage gaps? |
| **2. Baseline & Distribution** | What does "normal" look like for each pollutant? |
| **3. Anomaly Detection** | How do we define an anomaly precisely — statistically, site-specifically, seasonality-aware? |
| **4. Geographic Analysis** | Where is monitoring most needed vs. least available? |
| **5. Operational KPIs** | What would a weekly product review dashboard look like? |

---

### Why this matters for product

Most PM portfolios show *what* was built. This shows *how I think before building*.

The anomaly detection queries in Section 3 reflect the exact framing that drove a **40% reduction in false positives** in Picarro's AI contaminant detection system. The insight: anomalies need to be defined relative to a **site-specific, seasonality-aware baseline** — not a global average. A reading that's high for a clean rural site in February is entirely normal for an industrial site in August.

That precision in problem framing is what the data science team needed to build a model that worked.

---

### Data source

**EPA Air Quality System (AQS) — Public Data**
- Download: [https://aqs.epa.gov/aqsweb/airdata/download_files.html](https://aqs.epa.gov/aqsweb/airdata/download_files.html)
- Files: `daily_aqi_by_county_YYYY.zip` (2018–2023 recommended)
- Format: CSV — load into PostgreSQL, DuckDB, BigQuery, or SQLite

Schema reference and column mappings are documented at the top of the SQL file.

---

### How to run it

```bash
# Option 1 — DuckDB (easiest, no setup)
pip install duckdb
duckdb

# In DuckDB shell:
CREATE TABLE aqi_daily AS SELECT * FROM read_csv_auto('daily_aqi_by_county_2023.csv');
.read air_quality_analysis.sql

# Option 2 — PostgreSQL
psql -U youruser -d yourdb
\copy aqi_daily FROM 'daily_aqi_by_county_2023.csv' CSV HEADER;
\i air_quality_analysis.sql
```

---

### What's next

- [ ] Retail order data analysis — patterns in high-volume POS systems (Starbucks domain)
- [ ] Python notebook version with matplotlib visualizations
- [ ] Contaminant event classification model spec — the product requirements I'd hand a data science team

---

### About me

**Mangala Pavaskar** — Technical Product Manager, Seattle WA

6+ years in product management · 13+ years in engineering · 4 industries

Currently at Starbucks, previously Picarro, Comtech Telecommunications, Hewlett Packard.

[linkedin.com/in/mangalapavaskar](https://linkedin.com/in/mangalapavaskar) · [Portfolio](https://mangalapavaskar.github.io)
