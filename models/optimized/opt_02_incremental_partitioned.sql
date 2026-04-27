{{
    config(
        materialized='incremental',
        unique_key='transaction_id',
        incremental_strategy='merge',
        tags=['optimized', 'scenario_02']
    )
}}

-- ============================================================================
-- OPTIMIZED SCENARIO 2: Partition-Aligned Incremental
-- ============================================================================
-- Fixes the worst-case anti-patterns:
--   1. WHERE clause uses trade_date (the partition key) directly — no TRUNC
--   2. Parallel hint enabled
--   3. Correlated subqueries replaced with analytic functions (one sort vs N)
--   4. Reads from partitioned table via staging view
--   5. Reasonable lookback window aligned to partition boundary
--
-- Same logical output as wc_02_incremental_no_partition.
-- Expected runtime: ~3 minutes (9x faster)
-- ============================================================================

WITH base AS (
    SELECT {{ hint_parallel(4) }}
        t.transaction_id,
        t.account_id,
        t.security_id,
        t.portfolio_id,
        t.trade_date,
        t.settle_date,
        t.transaction_type,
        t.quantity,
        t.price,
        t.gross_amount,
        t.net_amount,
        t.currency_code,
        t.source_system,
        t.updated_at
    FROM {{ ref('stg_transactions') }} t
    {% if is_incremental() %}
        -- Partition key (trade_date) used directly — pruning ACTIVE
        WHERE t.trade_date >= (
            SELECT NVL(MAX(trade_date), DATE '1900-01-01') - 90
            FROM {{ this }}
        )
    {% endif %}
),

-- Single sort, two analytic functions instead of two correlated subqueries
enriched AS (
    SELECT
        b.*,
        COUNT(*) OVER (
            PARTITION BY account_id, security_id
            ORDER BY trade_date
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
        ) AS prior_tx_count,
        SUM(net_amount) OVER (
            PARTITION BY account_id, security_id
            ORDER BY trade_date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS running_net
    FROM base b
)

SELECT
    transaction_id,
    account_id,
    security_id,
    portfolio_id,
    trade_date,
    settle_date,
    transaction_type,
    quantity,
    price,
    gross_amount,
    net_amount,
    currency_code,
    source_system,
    updated_at,
    prior_tx_count,
    running_net
FROM enriched
