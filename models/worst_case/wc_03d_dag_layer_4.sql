{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_03', 'dag_layer_4']
    )
}}

-- Layer 4 of 6

SELECT
    l3.*,
    -- Layer 4: cumulative metrics via correlated subquery (intentionally bad)
    SUM(l3.net_amount) OVER (
        PARTITION BY l3.account_id, l3.trade_year
        ORDER BY l3.trade_date
    ) AS ytd_net_amount,
    AVG(l3.gross_amount) OVER (
        PARTITION BY l3.account_id
    ) AS account_avg_trade_size
FROM {{ ref('wc_03c_dag_layer_3') }} l3
