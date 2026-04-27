{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_03', 'dag_layer_2']
    )
}}

-- Layer 2 of 6: depends on layer 1, full table scan + new table write

SELECT
    l1.transaction_id,
    l1.account_id,
    l1.security_id,
    l1.portfolio_id,
    l1.trade_date,
    l1.transaction_type,
    l1.quantity,
    l1.price,
    l1.gross_amount,
    l1.net_amount,
    l1.currency_code,
    l1.source_system,
    l1.trade_year,
    l1.trade_month,
    l1.trade_quarter,
    l1.trade_size_bucket,
    -- Layer 2 adds settlement window classification
    CASE
        WHEN l1.transaction_type IN ('BUY', 'SELL') THEN 'T+2'
        WHEN l1.transaction_type IN ('TRANSFER_IN', 'TRANSFER_OUT') THEN 'T+1'
        ELSE 'SAME_DAY'
    END AS settlement_class,
    CASE
        WHEN MOD(l1.transaction_id, 7) = 0 THEN 'AUDIT_REVIEW'
        ELSE 'STANDARD'
    END AS review_class
FROM {{ ref('wc_03_deep_dag_blocking') }} l1
