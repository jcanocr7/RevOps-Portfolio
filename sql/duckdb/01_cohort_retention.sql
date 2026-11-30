-- Cohort Retention Analysis (DuckDB)
-- DuckDB-native rewrite of the Postgres original

WITH cohort_base AS (
    SELECT
        customer_id,
        DATE_TRUNC('month', signup_date::DATE) AS cohort_month
    FROM customers
),

cohort_sizes AS (
    SELECT
        cohort_month,
        COUNT(DISTINCT customer_id) AS cohort_size
    FROM cohort_base
    GROUP BY cohort_month
),

customer_active_months AS (
    SELECT DISTINCT
        s.customer_id,
        active_month::DATE AS active_month
    FROM subscriptions s,
         UNNEST(generate_series(
             DATE_TRUNC('month', s.start_date::DATE),
             DATE_TRUNC('month', COALESCE(s.end_date::DATE, CURRENT_DATE)),
             INTERVAL '1 month'
         )) AS t(active_month)
),

retention_data AS (
    SELECT
        cb.cohort_month,
        DATEDIFF('month', cb.cohort_month, cam.active_month) AS month_number,
        COUNT(DISTINCT cb.customer_id) AS retained_customers
    FROM cohort_base cb
    JOIN customer_active_months cam ON cb.customer_id = cam.customer_id
    WHERE cam.active_month >= cb.cohort_month
    GROUP BY cb.cohort_month, month_number
)

SELECT
    strftime(rd.cohort_month, '%Y-%m') AS cohort,
    cs.cohort_size,
    rd.month_number,
    rd.retained_customers,
    ROUND(rd.retained_customers * 100.0 / cs.cohort_size, 1) AS retention_pct
FROM retention_data rd
JOIN cohort_sizes cs ON rd.cohort_month = cs.cohort_month
WHERE rd.month_number BETWEEN 0 AND 12
ORDER BY rd.cohort_month, rd.month_number;
