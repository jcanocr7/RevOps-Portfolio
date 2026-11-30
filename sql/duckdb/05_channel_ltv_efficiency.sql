-- Channel LTV Efficiency Analysis (DuckDB)
-- DuckDB-native rewrite of the Postgres original

WITH customer_ltv AS (
    SELECT
        s.customer_id,
        SUM(
            s.mrr * (
                DATEDIFF('month', s.start_date::DATE, COALESCE(s.end_date::DATE, CURRENT_DATE)) + 1
            )
        ) AS lifetime_value,
        MIN(s.start_date) AS first_subscription_date,
        MAX(COALESCE(s.end_date, CURRENT_DATE)) AS last_active_date
    FROM subscriptions s
    GROUP BY s.customer_id
),

customer_lifetime_months AS (
    SELECT
        customer_id,
        lifetime_value,
        DATEDIFF('month', first_subscription_date::DATE, last_active_date::DATE) + 1 AS lifetime_months
    FROM customer_ltv
),

channel_metrics AS (
    SELECT
        c.acquisition_channel,
        COUNT(DISTINCT c.customer_id) AS customer_count,
        ROUND(AVG(clm.lifetime_months), 1) AS avg_lifetime_months,
        ROUND(AVG(clm.lifetime_value), 2) AS avg_ltv,
        ROUND(SUM(clm.lifetime_value), 2) AS total_ltv,
        ROUND(QUANTILE_CONT(clm.lifetime_value, 0.5), 2) AS median_ltv
    FROM customers c
    JOIN customer_lifetime_months clm ON c.customer_id = clm.customer_id
    GROUP BY c.acquisition_channel
)

SELECT
    acquisition_channel,
    customer_count,
    avg_lifetime_months,
    avg_ltv,
    median_ltv,
    total_ltv,
    RANK() OVER (ORDER BY avg_ltv DESC) AS ltv_rank
FROM channel_metrics
ORDER BY avg_ltv DESC;
