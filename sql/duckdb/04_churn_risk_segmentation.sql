-- Churn Risk Segmentation (DuckDB)
-- DuckDB-native rewrite of the Postgres original
-- Uses max(event_date) as reference date so the query works with historical data

WITH ref AS (
    SELECT MAX(event_date)::DATE AS ref_date FROM usage_events
),

current_subscriptions AS (
    SELECT customer_id, plan_tier, mrr
    FROM (
        SELECT
            customer_id,
            plan_tier,
            mrr,
            ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY start_date DESC) AS rn
        FROM subscriptions
        WHERE status = 'active'
    ) sub
    WHERE rn = 1
),

usage_30_days AS (
    SELECT
        ue.customer_id,
        COALESCE(AVG(ue.event_count), 0) AS avg_daily_events_30d
    FROM usage_events ue, ref
    WHERE ue.event_date >= ref.ref_date - INTERVAL '30 days'
    GROUP BY ue.customer_id
),

usage_90_days AS (
    SELECT
        ue.customer_id,
        COALESCE(AVG(ue.event_count), 0) AS avg_daily_events_90d
    FROM usage_events ue, ref
    WHERE ue.event_date >= ref.ref_date - INTERVAL '90 days'
    GROUP BY ue.customer_id
),

last_touch AS (
    SELECT
        customer_id,
        MAX(touch_date) AS last_touch_date
    FROM sales_touches
    GROUP BY customer_id
),

churn_risk_data AS (
    SELECT
        cs.customer_id,
        cs.plan_tier,
        cs.mrr,
        COALESCE(u30.avg_daily_events_30d, 0) AS avg_events_30d,
        COALESCE(u90.avg_daily_events_90d, 0) AS avg_events_90d,
        CASE
            WHEN u90.avg_daily_events_90d > 0
            THEN ROUND((u30.avg_daily_events_30d / u90.avg_daily_events_90d) * 100, 1)
            ELSE 0
        END AS usage_trend_pct,
        COALESCE(DATEDIFF('day', lt.last_touch_date::DATE, ref.ref_date), 999) AS days_since_touch
    FROM current_subscriptions cs
    CROSS JOIN ref
    LEFT JOIN usage_30_days u30 ON cs.customer_id = u30.customer_id
    LEFT JOIN usage_90_days u90 ON cs.customer_id = u90.customer_id
    LEFT JOIN last_touch lt ON cs.customer_id = lt.customer_id
)

SELECT
    customer_id,
    plan_tier,
    mrr,
    usage_trend_pct,
    days_since_touch,
    CASE
        WHEN usage_trend_pct < 50 AND days_since_touch > 60 THEN 'High'
        WHEN usage_trend_pct < 50 OR days_since_touch > 60 THEN 'Medium'
        ELSE 'Low'
    END AS risk_tier
FROM churn_risk_data
WHERE usage_trend_pct < 50 OR days_since_touch > 60
ORDER BY
    CASE
        WHEN usage_trend_pct < 50 AND days_since_touch > 60 THEN 1
        WHEN usage_trend_pct < 50 OR days_since_touch > 60 THEN 2
        ELSE 3
    END,
    mrr DESC;
