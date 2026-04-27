{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_03', 'dag_layer_3']
    )
}}

-- Layer 3 of 6

SELECT
    l2.*,
    -- Layer 3: aggregate window calc requiring full sort
    ROW_NUMBER() OVER (
        PARTITION BY l2.account_id
        ORDER BY l2.trade_date DESC, l2.transaction_id DESC
    ) AS account_recency_rank,
    DENSE_RANK() OVER (
        PARTITION BY l2.security_id
        ORDER BY l2.gross_amount DESC
    ) AS security_size_rank
FROM {{ ref('wc_03b_dag_layer_2') }} l2
