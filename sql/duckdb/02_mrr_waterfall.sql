-- MRR Movement Waterfall Analysis (DuckDB)
-- DuckDB-native rewrite of the Postgres original

WITH monthly_mrr AS (
    SELECT
        s.customer_id,
        DATE_TRUNC('month', month_date)::DATE AS month,
        SUM(s.mrr) AS mrr
    FROM subscriptions s,
         UNNEST(generate_series(
             DATE_TRUNC('month', s.start_date::DATE),
             DATE_TRUNC('month', COALESCE(s.end_date::DATE, CURRENT_DATE)),
             INTERVAL '1 month'
         )) AS t(month_date)
    GROUP BY s.customer_id, DATE_TRUNC('month', month_date)
),

mrr_changes AS (
    SELECT
        customer_id,
        month,
        mrr AS current_mrr,
        LAG(mrr) OVER (PARTITION BY customer_id ORDER BY month) AS previous_mrr,
        LAG(month) OVER (PARTITION BY customer_id ORDER BY month) AS previous_month
    FROM monthly_mrr
),

mrr_movements AS (
    SELECT
        month,
        customer_id,
        current_mrr,
        previous_mrr,
        CASE
            WHEN previous_mrr IS NULL THEN 'new'
            WHEN previous_month < month - INTERVAL '1 month' THEN 'new'
            WHEN current_mrr > previous_mrr THEN 'expansion'
            WHEN current_mrr < previous_mrr THEN 'contraction'
            ELSE 'retained'
        END AS movement_type,
        CASE
            WHEN previous_mrr IS NULL THEN current_mrr
            WHEN previous_month < month - INTERVAL '1 month' THEN current_mrr
            WHEN current_mrr > previous_mrr THEN current_mrr - previous_mrr
            WHEN current_mrr < previous_mrr THEN current_mrr - previous_mrr
            ELSE 0
        END AS mrr_change
    FROM mrr_changes
),

churned_mrr AS (
    SELECT
        mc.month + INTERVAL '1 month' AS month,
        mc.customer_id,
        -mc.current_mrr AS mrr_change,
        'churned' AS movement_type
    FROM mrr_changes mc
    LEFT JOIN monthly_mrr mm ON mc.customer_id = mm.customer_id
        AND mm.month = mc.month + INTERVAL '1 month'
    WHERE mm.customer_id IS NULL
      AND mc.month < DATE_TRUNC('month', CURRENT_DATE)
)

SELECT
    strftime(month, '%Y-%m') AS month,
    SUM(CASE WHEN movement_type = 'new' THEN mrr_change ELSE 0 END) AS new_mrr,
    SUM(CASE WHEN movement_type = 'expansion' THEN mrr_change ELSE 0 END) AS expansion_mrr,
    SUM(CASE WHEN movement_type = 'contraction' THEN mrr_change ELSE 0 END) AS contraction_mrr,
    SUM(CASE WHEN movement_type = 'churned' THEN mrr_change ELSE 0 END) AS churned_mrr,
    SUM(mrr_change) AS net_new_mrr,
    SUM(SUM(mrr_change)) OVER (ORDER BY month) AS cumulative_mrr
FROM (
    SELECT month, customer_id, mrr_change, movement_type
    FROM mrr_movements
    WHERE movement_type != 'retained'
    UNION ALL
    SELECT month, customer_id, mrr_change, movement_type
    FROM churned_mrr
) combined
GROUP BY month
ORDER BY month;
