{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_03', 'dag_layer_1']
    )
}}

-- ============================================================================
-- WORST CASE SCENARIO 3: Deep DAG with Blocking Table Materializations
-- ============================================================================
-- Layer 1 of a 6-layer chain. Each layer materializes as a TABLE (not view),
-- so Oracle does a full CTAS each time. The chain looks like:
--
--   layer_1 (table) → layer_2 (table) → ... → layer_6 (table)
--
-- Each layer is forced to wait for the prior, scan the entire prior table,
-- write a new full table, drop the old one. Six full scans + six full writes
-- when most should have been views.
--
-- This file is layer 1. Subsequent layers ref this and chain forward.
--
-- Why it's bad:
--   1. Forces full materialization at every step
--   2. No threading benefit — forced sequential by ref dependencies
--   3. Pollutes redo log + temp tablespace
--   4. Recompiles dependent objects on each rebuild
--
-- Expected runtime for full 6-layer chain: ~44 minutes
-- ============================================================================

SELECT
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
    -- Layer 1 enrichment: derive trade year/month/quarter
    EXTRACT(YEAR FROM t.trade_date) AS trade_year,
    EXTRACT(MONTH FROM t.trade_date) AS trade_month,
    TO_CHAR(t.trade_date, 'YYYY-Q') AS trade_quarter,
    -- Trade size bucket
    CASE
        WHEN t.gross_amount < 10000 THEN 'SMALL'
        WHEN t.gross_amount < 100000 THEN 'MEDIUM'
        WHEN t.gross_amount < 1000000 THEN 'LARGE'
        ELSE 'BLOCK'
    END AS trade_size_bucket
FROM dbt_poc.transactions_fact_unp t
