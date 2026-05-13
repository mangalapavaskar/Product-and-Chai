-- ============================================================
-- AIR QUALITY DATA ANALYSIS
-- Author : Mangala Pavaskar | Technical Product Manager
-- GitHub : github.com/Product-and-Chai
-- Dataset: EPA Air Quality System (AQS) Public Data
--          https://www.epa.gov/aqs
--
-- CONTEXT
-- During my time as PM at Picarro, I owned an AI/ML platform
-- that monitored industrial air quality and emissions across
-- 25+ global deployments. Engineers received ~2 support tickets
-- per system per day from customers who couldn't distinguish
-- real contaminant events from instrument noise.
--
-- This analysis explores publicly available EPA air quality
-- data to answer the product and operational questions I faced:
-- Where are pollution events concentrated? What patterns
-- predict anomalies? How do we separate signal from noise?
--
-- These are the kinds of questions a PM should be able to
-- frame precisely before handing them to a data science team.
-- ============================================================


-- ============================================================
-- SCHEMA REFERENCE
-- (Based on EPA AQS publicly downloadable CSVs)
-- Load into any SQL engine: PostgreSQL, BigQuery, SQLite, etc.
-- ============================================================

-- CREATE TABLE aqi_daily (
--   state_code        TEXT,
--   county_code       TEXT,
--   site_num          TEXT,
--   parameter_code    TEXT,     -- pollutant type
--   parameter_name    TEXT,     -- e.g. 'PM2.5', 'CO', 'NO2', 'Ozone'
--   sample_duration   TEXT,
--   observation_count INTEGER,
--   observation_pct   NUMERIC,
--   aqi               INTEGER,  -- Air Quality Index (0–500)
--   category          TEXT,     -- 'Good', 'Moderate', 'Unhealthy', etc.
--   defining_site     TEXT,
--   number_sites      INTEGER,
--   date_local        DATE,
--   city_name         TEXT,
--   county_name       TEXT,
--   state_name        TEXT,
--   cbsa_name         TEXT,     -- metro area
--   cbsa_code         TEXT
-- );

-- CREATE TABLE monitors (
--   state_code        TEXT,
--   county_code       TEXT,
--   site_num          TEXT,
--   parameter_code    TEXT,
--   monitor_type      TEXT,
--   networks          TEXT,
--   open_date         DATE,
--   close_date        DATE,
--   last_method_code  TEXT,
--   last_method       TEXT,
--   monitoring_objective TEXT,
--   site_name         TEXT,
--   city_name         TEXT,
--   county_name       TEXT,
--   state_name        TEXT,
--   latitude          NUMERIC,
--   longitude         NUMERIC
-- );


-- ============================================================
-- SECTION 1: DATA QUALITY & COVERAGE
-- ============================================================
-- PM QUESTION: Before trusting any signal, understand the data.
-- How complete is our monitoring coverage? Are there gaps that
-- could explain missing contamination events — or false ones?
-- ============================================================

-- 1.1 Overall data completeness by state and pollutant
-- Helps identify under-monitored regions where anomalies
-- might be missed entirely — a key risk in sparse deployments.
SELECT
    state_name,
    parameter_name,
    COUNT(*)                                          AS total_readings,
    ROUND(AVG(observation_pct), 1)                   AS avg_obs_pct,
    SUM(CASE WHEN observation_pct < 75 THEN 1 END)   AS low_coverage_days,
    ROUND(
        100.0 * SUM(CASE WHEN observation_pct < 75 THEN 1 END)
        / COUNT(*), 1
    )                                                AS pct_low_coverage
FROM aqi_daily
WHERE date_local >= '2022-01-01'
GROUP BY state_name, parameter_name
HAVING COUNT(*) > 30
ORDER BY pct_low_coverage DESC, total_readings DESC;


-- 1.2 Monitor uptime — how long have sites been active?
-- In industrial deployments, instrument uptime is a proxy
-- for data trust. Sites with frequent gaps generate noise.
SELECT
    m.state_name,
    m.county_name,
    m.site_name,
    m.parameter_code,
    m.open_date,
    m.close_date,
    CASE
        WHEN m.close_date IS NULL THEN 'Active'
        ELSE 'Decommissioned'
    END                                              AS status,
    COALESCE(m.close_date, CURRENT_DATE)
        - m.open_date                                AS days_active
FROM monitors m
ORDER BY days_active DESC;


-- 1.3 Stations with suspiciously high observation gaps
-- These are candidates for instrument calibration review —
-- exactly the kind of operational insight that drove our
-- support ticket volume at Picarro.
SELECT
    state_name,
    county_name,
    site_num,
    parameter_name,
    COUNT(*)                                         AS total_days,
    SUM(CASE WHEN observation_pct < 50 THEN 1 END)  AS days_below_50pct,
    MIN(date_local)                                  AS first_reading,
    MAX(date_local)                                  AS last_reading
FROM aqi_daily
GROUP BY state_name, county_name, site_num, parameter_name
HAVING SUM(CASE WHEN observation_pct < 50 THEN 1 END) > 10
ORDER BY days_below_50pct DESC;


-- ============================================================
-- SECTION 2: POLLUTION BASELINE & DISTRIBUTION
-- ============================================================
-- PM QUESTION: What does "normal" look like for each pollutant?
-- Understanding the baseline is step one before building any
-- anomaly detection model. You cannot define an outlier without
-- first defining the center.
-- ============================================================

-- 2.1 AQI distribution by pollutant and category
-- This gives us the baseline frequency of each health category.
-- In a monitoring product, this shapes alert thresholds.
SELECT
    parameter_name,
    category,
    COUNT(*)                                         AS day_count,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (
        PARTITION BY parameter_name
    ), 1)                                            AS pct_of_days,
    ROUND(AVG(aqi), 1)                               AS avg_aqi,
    MIN(aqi)                                         AS min_aqi,
    MAX(aqi)                                         AS max_aqi
FROM aqi_daily
WHERE date_local >= '2020-01-01'
GROUP BY parameter_name, category
ORDER BY parameter_name, avg_aqi;


-- 2.2 Monthly AQI seasonality by pollutant
-- Seasonal patterns are critical — what looks like an anomaly
-- in February might be entirely normal in August.
-- This is the kind of context that prevented false positives
-- in our AI detection model.
SELECT
    parameter_name,
    EXTRACT(MONTH FROM date_local)                   AS month_num,
    TO_CHAR(date_local, 'Mon')                       AS month_name,
    ROUND(AVG(aqi), 1)                               AS avg_aqi,
    ROUND(STDDEV(aqi), 1)                            AS stddev_aqi,
    PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY aqi) AS p25_aqi,
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY aqi) AS p75_aqi,
    MAX(aqi)                                         AS max_aqi
FROM aqi_daily
WHERE date_local >= '2018-01-01'
GROUP BY parameter_name, EXTRACT(MONTH FROM date_local), TO_CHAR(date_local, 'Mon')
ORDER BY parameter_name, month_num;


-- 2.3 Year-over-year trend — is air quality improving?
-- A PM-level question: are we solving the right problem?
-- If overall AQI is trending down, the value of real-time
-- detection increases as the remaining events become rarer
-- and harder to distinguish from noise.
SELECT
    parameter_name,
    EXTRACT(YEAR FROM date_local)                    AS year,
    ROUND(AVG(aqi), 2)                               AS avg_aqi,
    COUNT(CASE WHEN category = 'Good' THEN 1 END)   AS good_days,
    COUNT(CASE WHEN category IN (
        'Unhealthy for Sensitive Groups',
        'Unhealthy',
        'Very Unhealthy',
        'Hazardous'
    ) THEN 1 END)                                    AS unhealthy_days,
    COUNT(*)                                         AS total_days,
    ROUND(
        100.0 * COUNT(CASE WHEN category = 'Good' THEN 1 END)
        / COUNT(*), 1
    )                                                AS pct_good_days
FROM aqi_daily
GROUP BY parameter_name, EXTRACT(YEAR FROM date_local)
ORDER BY parameter_name, year;


-- ============================================================
-- SECTION 3: ANOMALY DETECTION — FINDING THE SIGNAL
-- ============================================================
-- PM QUESTION: How do we define an anomaly precisely enough
-- for a data science team to model it?
--
-- At Picarro, vague anomaly definitions were a root cause of
-- false positives. A 3-sigma statistical definition tied to
-- site-specific baselines — not global averages — was the
-- insight that drove a 40% reduction in false positives.
-- ============================================================

-- 3.1 Statistical anomaly detection using z-scores
-- Flag readings that deviate more than 2.5 standard deviations
-- from the site-specific monthly baseline.
-- This is site-aware, seasonality-aware — both critical.
WITH site_baseline AS (
    SELECT
        state_name,
        county_name,
        site_num,
        parameter_name,
        EXTRACT(MONTH FROM date_local)               AS month_num,
        AVG(aqi)                                     AS baseline_avg,
        STDDEV(aqi)                                  AS baseline_std
    FROM aqi_daily
    WHERE date_local BETWEEN '2018-01-01' AND '2021-12-31'
    GROUP BY state_name, county_name, site_num, parameter_name,
             EXTRACT(MONTH FROM date_local)
),
scored AS (
    SELECT
        a.date_local,
        a.state_name,
        a.county_name,
        a.site_num,
        a.parameter_name,
        a.aqi,
        a.category,
        b.baseline_avg,
        b.baseline_std,
        CASE
            WHEN b.baseline_std > 0
            THEN ROUND((a.aqi - b.baseline_avg) / b.baseline_std, 2)
            ELSE NULL
        END                                          AS z_score
    FROM aqi_daily a
    LEFT JOIN site_baseline b
        ON  a.state_name    = b.state_name
        AND a.county_name   = b.county_name
        AND a.site_num      = b.site_num
        AND a.parameter_name = b.parameter_name
        AND EXTRACT(MONTH FROM a.date_local) = b.month_num
    WHERE a.date_local >= '2022-01-01'
)
SELECT
    date_local,
    state_name,
    county_name,
    parameter_name,
    aqi,
    category,
    ROUND(baseline_avg, 1)                           AS site_monthly_avg,
    z_score,
    CASE
        WHEN z_score > 3.0  THEN 'CRITICAL — Immediate review'
        WHEN z_score > 2.5  THEN 'HIGH — Flag for investigation'
        WHEN z_score > 2.0  THEN 'MODERATE — Monitor closely'
        ELSE                     'Normal'
    END                                              AS alert_level
FROM scored
WHERE z_score > 2.0
ORDER BY z_score DESC, date_local DESC
LIMIT 100;


-- 3.2 Persistent anomaly clusters — multi-day events
-- A single high-AQI day is often weather. Three consecutive
-- days is an industrial event worth investigating.
-- This query finds runs of elevated readings — the kind of
-- pattern that should trigger an automated investigation,
-- not just a single alert.
WITH daily_flags AS (
    SELECT
        date_local,
        state_name,
        county_name,
        site_num,
        parameter_name,
        aqi,
        category,
        CASE
            WHEN category IN (
                'Unhealthy for Sensitive Groups',
                'Unhealthy',
                'Very Unhealthy',
                'Hazardous'
            ) THEN 1 ELSE 0
        END                                          AS is_elevated,
        LAG(date_local) OVER (
            PARTITION BY state_name, county_name, site_num, parameter_name
            ORDER BY date_local
        )                                            AS prev_date
    FROM aqi_daily
),
event_groups AS (
    SELECT
        *,
        SUM(CASE
            WHEN is_elevated = 1
             AND date_local - prev_date = 1 THEN 0
            ELSE 1
        END) OVER (
            PARTITION BY state_name, county_name, site_num, parameter_name
            ORDER BY date_local
        )                                            AS event_group
    FROM daily_flags
    WHERE is_elevated = 1
)
SELECT
    state_name,
    county_name,
    parameter_name,
    MIN(date_local)                                  AS event_start,
    MAX(date_local)                                  AS event_end,
    COUNT(*)                                         AS consecutive_days,
    ROUND(AVG(aqi), 1)                               AS avg_aqi_during_event,
    MAX(aqi)                                         AS peak_aqi
FROM event_groups
GROUP BY state_name, county_name, parameter_name, event_group
HAVING COUNT(*) >= 3
ORDER BY consecutive_days DESC, peak_aqi DESC;


-- 3.3 Support ticket proxy — sites most likely to generate alerts
-- Before building an alert system, understand which sites
-- would generate the most noise vs. signal.
-- High variance + high average = legitimate concern.
-- High variance + low average = instrument calibration issue.
SELECT
    state_name,
    county_name,
    site_num,
    parameter_name,
    COUNT(*)                                         AS total_readings,
    ROUND(AVG(aqi), 1)                               AS avg_aqi,
    ROUND(STDDEV(aqi), 1)                            AS stddev_aqi,
    ROUND(STDDEV(aqi) / NULLIF(AVG(aqi), 0), 3)     AS coefficient_of_variation,
    MAX(aqi)                                         AS max_aqi,
    COUNT(CASE WHEN aqi > 100 THEN 1 END)            AS days_above_100,
    CASE
        WHEN AVG(aqi) > 80
         AND STDDEV(aqi) > 30 THEN 'High risk — real events likely'
        WHEN AVG(aqi) < 50
         AND STDDEV(aqi) > 30 THEN 'Calibration suspect — noise likely'
        WHEN STDDEV(aqi) < 10 THEN 'Stable — low alert volume expected'
        ELSE                       'Moderate — standard monitoring'
    END                                              AS site_risk_profile
FROM aqi_daily
WHERE date_local >= '2020-01-01'
GROUP BY state_name, county_name, site_num, parameter_name
HAVING COUNT(*) > 100
ORDER BY coefficient_of_variation DESC;


-- ============================================================
-- SECTION 4: GEOGRAPHIC & COMPARATIVE ANALYSIS
-- ============================================================
-- PM QUESTION: Where should we prioritize deployment?
-- Which regions have the highest unmet monitoring need?
-- ============================================================

-- 4.1 Worst air quality metro areas — deployment priority map
SELECT
    cbsa_name,
    state_name,
    parameter_name,
    ROUND(AVG(aqi), 1)                               AS avg_aqi,
    COUNT(CASE WHEN category = 'Unhealthy' THEN 1 END)       AS unhealthy_days,
    COUNT(CASE WHEN category = 'Very Unhealthy' THEN 1 END)  AS very_unhealthy_days,
    COUNT(CASE WHEN category = 'Hazardous' THEN 1 END)       AS hazardous_days,
    COUNT(*)                                         AS total_days,
    ROUND(
        100.0 * COUNT(CASE WHEN aqi > 100 THEN 1 END)
        / COUNT(*), 1
    )                                                AS pct_unhealthy_days
FROM aqi_daily
WHERE date_local >= '2020-01-01'
  AND cbsa_name IS NOT NULL
GROUP BY cbsa_name, state_name, parameter_name
HAVING COUNT(*) > 200
ORDER BY pct_unhealthy_days DESC
LIMIT 25;


-- 4.2 State-level ranking by pollutant — PM dashboard view
-- A clean summary view a product team could use to
-- prioritize which markets need the most intervention.
SELECT
    state_name,
    parameter_name,
    ROUND(AVG(aqi), 1)                               AS avg_aqi,
    RANK() OVER (
        PARTITION BY parameter_name
        ORDER BY AVG(aqi) DESC
    )                                                AS state_rank,
    COUNT(CASE WHEN aqi > 150 THEN 1 END)            AS severely_unhealthy_days,
    ROUND(
        100.0 * COUNT(CASE WHEN category = 'Good' THEN 1 END)
        / COUNT(*), 1
    )                                                AS pct_good_days
FROM aqi_daily
WHERE date_local >= '2020-01-01'
GROUP BY state_name, parameter_name
HAVING COUNT(*) > 100
ORDER BY parameter_name, state_rank;


-- 4.3 Monitoring density vs. pollution severity
-- The uncomfortable question: are the most polluted areas
-- the best monitored — or the least?
-- Under-monitored high-pollution areas = highest product need.
WITH state_aqi AS (
    SELECT
        state_name,
        parameter_name,
        ROUND(AVG(aqi), 1)                           AS avg_aqi,
        COUNT(DISTINCT county_name)                  AS monitored_counties
    FROM aqi_daily
    WHERE date_local >= '2020-01-01'
    GROUP BY state_name, parameter_name
)
SELECT
    state_name,
    parameter_name,
    avg_aqi,
    monitored_counties,
    CASE
        WHEN avg_aqi > 80 AND monitored_counties < 5
            THEN 'HIGH NEED — polluted and under-monitored'
        WHEN avg_aqi > 80 AND monitored_counties >= 5
            THEN 'Well monitored — high pollution'
        WHEN avg_aqi <= 50 AND monitored_counties >= 5
            THEN 'Well monitored — clean air'
        ELSE 'Moderate need'
    END                                              AS deployment_priority
FROM state_aqi
ORDER BY avg_aqi DESC, monitored_counties ASC;


-- ============================================================
-- SECTION 5: OPERATIONAL METRICS — PM KPI FRAMEWORK
-- ============================================================
-- PM QUESTION: If we were running this as a product,
-- what would our weekly operational review look like?
-- These are the queries that would power a monitoring dashboard.
-- ============================================================

-- 5.1 Weekly rollup — the operational heartbeat query
-- How many sites active, how many alerts fired,
-- what was the worst event this week?
SELECT
    DATE_TRUNC('week', date_local)                   AS week_start,
    parameter_name,
    COUNT(DISTINCT site_num)                         AS active_sites,
    COUNT(*)                                         AS total_readings,
    ROUND(AVG(aqi), 1)                               AS avg_aqi,
    COUNT(CASE WHEN aqi > 100 THEN 1 END)            AS alert_events,
    MAX(aqi)                                         AS peak_aqi,
    COUNT(CASE WHEN category = 'Hazardous' THEN 1 END) AS hazardous_events
FROM aqi_daily
WHERE date_local >= CURRENT_DATE - INTERVAL '90 days'
GROUP BY DATE_TRUNC('week', date_local), parameter_name
ORDER BY week_start DESC, parameter_name;


-- 5.2 Alert fatigue analysis — signal-to-noise ratio
-- The core metric that drove our AI investment at Picarro.
-- If >60% of alerts are 'Moderate' or below, your threshold
-- is too sensitive and you're generating noise, not signal.
WITH alert_summary AS (
    SELECT
        parameter_name,
        EXTRACT(YEAR FROM date_local)                AS year,
        EXTRACT(MONTH FROM date_local)               AS month,
        COUNT(*)                                     AS total_readings,
        COUNT(CASE WHEN aqi > 50  THEN 1 END)        AS moderate_plus,
        COUNT(CASE WHEN aqi > 100 THEN 1 END)        AS unhealthy_plus,
        COUNT(CASE WHEN aqi > 150 THEN 1 END)        AS very_unhealthy_plus,
        COUNT(CASE WHEN aqi > 200 THEN 1 END)        AS hazardous
    FROM aqi_daily
    GROUP BY parameter_name,
             EXTRACT(YEAR FROM date_local),
             EXTRACT(MONTH FROM date_local)
)
SELECT
    parameter_name,
    year,
    month,
    total_readings,
    moderate_plus,
    unhealthy_plus,
    hazardous,
    ROUND(100.0 * moderate_plus   / total_readings, 1) AS pct_moderate_plus,
    ROUND(100.0 * unhealthy_plus  / total_readings, 1) AS pct_unhealthy_plus,
    ROUND(100.0 * hazardous       / total_readings, 1) AS pct_hazardous,
    CASE
        WHEN 100.0 * unhealthy_plus / total_readings > 20
            THEN 'High signal — alerts are meaningful'
        WHEN 100.0 * unhealthy_plus / total_readings BETWEEN 5 AND 20
            THEN 'Moderate signal — review thresholds'
        ELSE
            'Low signal — risk of alert fatigue'
    END                                              AS signal_quality
FROM alert_summary
ORDER BY parameter_name, year, month;


-- 5.3 Mean time between events (MTBE) by site
-- The inverse of MTTR — how often do real events occur?
-- Low MTBE = high-risk site needing tighter monitoring.
-- High MTBE = stable site where alerts are rare and impactful.
WITH elevated_events AS (
    SELECT
        state_name,
        county_name,
        site_num,
        parameter_name,
        date_local,
        LAG(date_local) OVER (
            PARTITION BY state_name, county_name, site_num, parameter_name
            ORDER BY date_local
        )                                            AS prev_event_date
    FROM aqi_daily
    WHERE aqi > 100
),
gaps AS (
    SELECT
        state_name,
        county_name,
        site_num,
        parameter_name,
        date_local - prev_event_date                 AS days_between_events
    FROM elevated_events
    WHERE prev_event_date IS NOT NULL
)
SELECT
    state_name,
    county_name,
    parameter_name,
    COUNT(*)                                         AS total_events,
    ROUND(AVG(days_between_events), 1)               AS avg_days_between_events,
    MIN(days_between_events)                         AS min_gap_days,
    MAX(days_between_events)                         AS max_gap_days,
    CASE
        WHEN AVG(days_between_events) < 14
            THEN 'Frequent — high monitoring priority'
        WHEN AVG(days_between_events) BETWEEN 14 AND 60
            THEN 'Periodic — standard monitoring'
        ELSE
            'Rare — consider reducing alert sensitivity'
    END                                              AS monitoring_recommendation
FROM gaps
GROUP BY state_name, county_name, parameter_name
HAVING COUNT(*) >= 5
ORDER BY avg_days_between_events ASC;


-- ============================================================
-- END OF ANALYSIS
-- ============================================================
-- DATA SOURCE
-- EPA Air Quality System (AQS) daily summary files
-- Download: https://aqs.epa.gov/aqsweb/airdata/download_files.html
-- Files used: daily_aqi_by_county_YYYY.zip (2018–2023)
--
-- TO RUN THIS ANALYSIS
-- 1. Download EPA daily AQI CSVs from the link above
-- 2. Load into PostgreSQL, DuckDB, BigQuery, or SQLite
-- 3. Rename columns to match schema defined at top of file
-- 4. Run sections independently or in full
--
-- ABOUT THE AUTHOR
-- Mangala Pavaskar is a Technical Product Manager with 6+ years
-- in product and 13+ years in engineering. At Picarro, she owned
-- the AI/ML analytics platform for industrial air quality
-- monitoring — including the anomaly detection system that
-- reduced support tickets by 50% across 25 global deployments.
-- linkedin.com/in/mangalapavaskar
-- ============================================================
