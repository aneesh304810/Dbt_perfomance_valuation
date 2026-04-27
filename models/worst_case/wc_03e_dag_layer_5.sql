{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_03', 'dag_layer_5']
    )
}}

-- Layer 5 of 6

SELECT
    l4.*,
    CASE
        WHEN l4.account_recency_rank <= 10 THEN 'RECENT_ACTIVITY'
        WHEN l4.account_recency_rank <= 100 THEN 'MODERATE_ACTIVITY'
        ELSE 'LOW_ACTIVITY'
    END AS activity_tier,
    CASE
        WHEN l4.ytd_net_amount > l4.account_avg_trade_size * 100 THEN 'HIGH_VALUE_YEAR'
        ELSE 'STANDARD_YEAR'
    END AS year_value_tier
FROM {{ ref('wc_03d_dag_layer_4') }} l4
