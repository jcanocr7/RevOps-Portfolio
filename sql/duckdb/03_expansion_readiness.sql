-- Expansion Readiness Scoring (DuckDB)
-- DuckDB-native rewrite of the Postgres original
-- Uses max(event_date) as reference date so the query works with historical data

WITH ref AS (
    SELECT MAX(event_date)::DATE AS ref_date FROM usage_events
),

current_subscriptions AS (
    SELECT customer_id, plan_tier, mrr, start_date
    FROM (
        SELECT
            customer_id,
            plan_tier,
            mrr,
            start_date,
            ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY start_date DESC) AS rn
        FROM subscriptions
        WHERE status = 'active'
    ) sub
    WHERE rn = 1
),

usage_last_90_days AS (
    SELECT
        ue.customer_id,
        SUM(ue.event_count) AS total_events
    FROM usage_events ue, ref
    WHERE ue.event_date >= ref.ref_date - INTERVAL '90 days'
    GROUP BY ue.customer_id
),

usage_percentiles AS (
    -- Percentile within the customer's own plan tier (not globally)
    -- so Starter/Growth power users surface even if Enterprise usage is higher
    SELECT
        ue.customer_id,
        ue.total_events,
        PERCENT_RANK() OVER (
            PARTITION BY cs.plan_tier ORDER BY ue.total_events
        ) AS usage_percentile
    FROM usage_last_90_days ue
    JOIN (
        SELECT customer_id, plan_tier
        FROM (
            SELECT customer_id, plan_tier,
                   ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY start_date DESC) AS rn
            FROM subscriptions WHERE status = 'active'
        ) WHERE rn = 1
    ) cs ON ue.customer_id = cs.customer_id
),

last_upgrade AS (
    SELECT
        customer_id,
        MAX(start_date) AS last_upgrade_date
    FROM subscriptions
    WHERE status IN ('active', 'upgraded')
    GROUP BY customer_id
),

last_touch AS (
    SELECT
        customer_id,
        MAX(touch_date) AS last_touch_date
    FROM sales_touches
    GROUP BY customer_id
),

expansion_candidates AS (
    SELECT
        cs.customer_id,
        cs.plan_tier AS current_plan,
        cs.mrr,
        ROUND(up.usage_percentile * 100, 1) AS usage_percentile,
        COALESCE(DATEDIFF('day', lt.last_touch_date::DATE, ref.ref_date), 999) AS days_since_last_touch,
        CASE cs.plan_tier
            WHEN 'Starter' THEN (149 - cs.mrr) * 12
            WHEN 'Growth' THEN (499 - cs.mrr) * 12
            ELSE 0
        END AS expansion_arr_potential
    FROM current_subscriptions cs
    CROSS JOIN ref
    JOIN usage_percentiles up ON cs.customer_id = up.customer_id
    LEFT JOIN last_upgrade lu ON cs.customer_id = lu.customer_id
    LEFT JOIN last_touch lt ON cs.customer_id = lt.customer_id
    WHERE cs.plan_tier IN ('Starter', 'Growth')
      AND up.usage_percentile >= 0.75
      AND (lu.last_upgrade_date IS NULL
           OR lu.last_upgrade_date < ref.ref_date - INTERVAL '6 months')
)

SELECT
    customer_id,
    current_plan,
    mrr,
    usage_percentile,
    days_since_last_touch,
    expansion_arr_potential
FROM expansion_candidates
ORDER BY expansion_arr_potential DESC, usage_percentile DESC;
