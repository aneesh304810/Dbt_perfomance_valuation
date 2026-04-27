{{
    config(
        materialized='table',
        tags=['optimized', 'scenario_03']
    )
}}

-- ============================================================================
-- OPTIMIZED SCENARIO 3: Single Model Replaces 6-Layer Blocking Chain
-- ============================================================================
-- The worst-case used 6 separate table materializations, each blocking the
-- next. This optimized version:
--   1. Uses CTEs in a SINGLE SQL statement → Oracle plans it as one query
--   2. CBO can fold redundant scans, push predicates, and parallelize
--   3. Single CREATE TABLE AS SELECT instead of 6
--   4. Parallel hint applied at the outer SELECT level
--
-- Same business output as wc_03f_dag_layer_6 (the final layer).
-- Expected runtime: ~9 minutes (5x faster)
-- ============================================================================

WITH layer_1_enrichment AS (
    SELECT {{ hint_parallel(4) }}
        t.transaction_id,
        t.account_id,
        t.security_id,
        t.portfolio_id,
        t.trade_date,
        t.transaction_type,
        t.quantity,
        t.price,
        t.gross_amount,
        t.net_amount,
        t.currency_code,
        t.source_system,
        EXTRACT(YEAR FROM t.trade_date) AS trade_year,
        EXTRACT(MONTH FROM t.trade_date) AS trade_month,
        TO_CHAR(t.trade_date, 'YYYY-Q') AS trade_quarter,
        CASE
            WHEN t.gross_amount < 10000 THEN 'SMALL'
            WHEN t.gross_amount < 100000 THEN 'MEDIUM'
            WHEN t.gross_amount < 1000000 THEN 'LARGE'
            ELSE 'BLOCK'
        END AS trade_size_bucket
    FROM {{ ref('stg_transactions') }} t
),

layer_2_classification AS (
    SELECT
        l1.*,
        CASE
            WHEN l1.transaction_type IN ('BUY', 'SELL') THEN 'T+2'
            WHEN l1.transaction_type IN ('TRANSFER_IN', 'TRANSFER_OUT') THEN 'T+1'
            ELSE 'SAME_DAY'
        END AS settlement_class,
        CASE
            WHEN MOD(l1.transaction_id, 7) = 0 THEN 'AUDIT_REVIEW'
            ELSE 'STANDARD'
        END AS review_class
    FROM layer_1_enrichment l1
),

-- Layers 3+4 combined: window functions in a single sort
layer_3_4_windows AS (
    SELECT
        l2.*,
        ROW_NUMBER() OVER (
            PARTITION BY l2.account_id
            ORDER BY l2.trade_date DESC, l2.transaction_id DESC
        ) AS account_recency_rank,
        DENSE_RANK() OVER (
            PARTITION BY l2.security_id
            ORDER BY l2.gross_amount DESC
        ) AS security_size_rank,
        SUM(l2.net_amount) OVER (
            PARTITION BY l2.account_id, l2.trade_year
            ORDER BY l2.trade_date
        ) AS ytd_net_amount,
        AVG(l2.gross_amount) OVER (
            PARTITION BY l2.account_id
        ) AS account_avg_trade_size
    FROM layer_2_classification l2
)

-- Final layer: tiering + composite score in one pass
SELECT
    transaction_id,
    account_id,
    security_id,
    portfolio_id,
    trade_date,
    transaction_type,
    gross_amount,
    net_amount,
    currency_code,
    trade_size_bucket,
    settlement_class,
    review_class,
    account_recency_rank,
    security_size_rank,
    ytd_net_amount,
    account_avg_trade_size,
    CASE
        WHEN account_recency_rank <= 10 THEN 'RECENT_ACTIVITY'
        WHEN account_recency_rank <= 100 THEN 'MODERATE_ACTIVITY'
        ELSE 'LOW_ACTIVITY'
    END AS activity_tier,
    CASE
        WHEN ytd_net_amount > account_avg_trade_size * 100 THEN 'HIGH_VALUE_YEAR'
        ELSE 'STANDARD_YEAR'
    END AS year_value_tier,
    (account_recency_rank * 0.3 +
     security_size_rank * 0.4 +
     CASE
         WHEN ytd_net_amount > account_avg_trade_size * 100 THEN 100
         ELSE 0
     END
    ) AS composite_priority_score
FROM layer_3_4_windows
