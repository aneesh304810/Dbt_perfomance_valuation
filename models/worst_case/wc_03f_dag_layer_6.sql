{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_03', 'dag_layer_6']
    )
}}

-- Layer 6 of 6: final mart

SELECT
    l5.transaction_id,
    l5.account_id,
    l5.security_id,
    l5.portfolio_id,
    l5.trade_date,
    l5.transaction_type,
    l5.gross_amount,
    l5.net_amount,
    l5.currency_code,
    l5.trade_size_bucket,
    l5.settlement_class,
    l5.review_class,
    l5.account_recency_rank,
    l5.security_size_rank,
    l5.ytd_net_amount,
    l5.account_avg_trade_size,
    l5.activity_tier,
    l5.year_value_tier,
    -- Final composite score
    (l5.account_recency_rank * 0.3 +
     l5.security_size_rank * 0.4 +
     CASE l5.year_value_tier WHEN 'HIGH_VALUE_YEAR' THEN 100 ELSE 0 END
    ) AS composite_priority_score
FROM {{ ref('wc_03e_dag_layer_5') }} l5
