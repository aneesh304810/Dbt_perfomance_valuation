{{
    config(
        materialized='incremental',
        unique_key='transaction_id',
        incremental_strategy='merge',
        tags=['worst_case', 'scenario_02']
    )
}}

-- ============================================================================
-- WORST CASE SCENARIO 2: Incremental Model with Broken Partition Pruning
-- ============================================================================
-- This is the most common silent killer in production: the model LOOKS
-- incremental on paper, but the WHERE clause uses updated_at while the
-- table is partitioned on trade_date. Oracle scans ALL partitions because
-- the predicate doesn't align with the partition key.
--
-- Worse: the 90-day lookback window catches late-arriving accruals/
-- corrections, but does it the wrong way — function on partition column
-- (TRUNC) prevents pruning entirely.
--
-- Why it's bad:
--   1. WHERE updated_at >= MAX(updated_at) — wrong column, no pruning
--   2. TRUNC(trade_date) wraps the partition key — pruning broken
--   3. NOT EXISTS subquery causes nested loop semi-join on 2M rows
--   4. No parallelism hint
--
-- Expected runtime on 2M rows / 8 CPU / 16GB: ~28 minutes
-- ============================================================================

SELECT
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
    t.updated_at,
    -- Enrichment: count of prior transactions for same account/security
    (
        SELECT COUNT(*)
        FROM dbt_poc.transactions_fact_unp t2
        WHERE t2.account_id = t.account_id
          AND t2.security_id = t.security_id
          AND TRUNC(t2.trade_date) < TRUNC(t.trade_date)
    ) AS prior_tx_count,
    -- Running sum: bad correlated subquery instead of analytic
    (
        SELECT NVL(SUM(t3.net_amount), 0)
        FROM dbt_poc.transactions_fact_unp t3
        WHERE t3.account_id = t.account_id
          AND t3.security_id = t.security_id
          AND TRUNC(t3.trade_date) <= TRUNC(t.trade_date)
    ) AS running_net
FROM dbt_poc.transactions_fact_unp t

{% if is_incremental() %}
    -- BAD: filters on updated_at but table is partitioned on trade_date
    -- TRUNC() on the column kills any chance of index usage
    WHERE TRUNC(t.updated_at) >= TRUNC(
        (SELECT NVL(MAX(updated_at), DATE '1900-01-01')
         FROM {{ this }})
    ) - 90
{% endif %}
