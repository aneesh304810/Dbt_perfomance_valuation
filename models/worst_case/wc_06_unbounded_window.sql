{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_06']
    )
}}

-- ============================================================================
-- WORST CASE SCENARIO 6: Unbounded Window Functions on Unindexed Table
-- ============================================================================
-- Running balance / accrual calculations with UNBOUNDED PRECEDING window
-- frames are CRUSHING on Oracle when:
--   1. The base table has no index on (PARTITION BY, ORDER BY) columns
--   2. There are many partitions (high cardinality on PARTITION BY column)
--   3. The frame is unbounded (forces full scan + sort per partition)
--
-- accruals_unp has 1M+ rows, ~1000 distinct account_id values, no index.
-- Oracle must:
--   - Full table scan (1M rows)
--   - Sort entire dataset by (account_id, accrual_date)
--   - Spill to TEMP if data > sort_area_size
--   - Recompute window for every row
--
-- Why it's bad:
--   1. ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
--   2. No index on (account_id, accrual_date)
--   3. Multiple unbounded windows in same SELECT (each forces sort)
--   4. NO PARALLEL hint — single-threaded sort
--
-- Expected runtime on 1M rows / 8 CPU / 16GB: ~38 minutes
-- ============================================================================

SELECT
    accrual_id,
    account_id,
    security_id,
    accrual_date,
    accrual_type,
    accrual_amount,
    currency_code,
    posted_flag,

    -- Window 1: cumulative running balance — UNBOUNDED PRECEDING
    SUM(accrual_amount) OVER (
        PARTITION BY account_id
        ORDER BY accrual_date, accrual_id
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS account_running_balance,

    -- Window 2: cumulative count of accruals
    COUNT(*) OVER (
        PARTITION BY account_id
        ORDER BY accrual_date, accrual_id
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS account_running_count,

    -- Window 3: rolling 30-day average (different frame, separate sort)
    AVG(accrual_amount) OVER (
        PARTITION BY account_id
        ORDER BY accrual_date
        RANGE BETWEEN INTERVAL '30' DAY PRECEDING AND CURRENT ROW
    ) AS rolling_30d_avg,

    -- Window 4: cumulative max for outlier detection
    MAX(accrual_amount) OVER (
        PARTITION BY account_id, accrual_type
        ORDER BY accrual_date, accrual_id
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS running_max_by_type,

    -- Window 5: lag for change detection
    LAG(accrual_amount, 1) OVER (
        PARTITION BY account_id, security_id
        ORDER BY accrual_date
    ) AS prev_accrual_amount,

    -- Final flag computed from windows
    CASE
        WHEN accrual_amount > MAX(accrual_amount) OVER (
                 PARTITION BY account_id
                 ORDER BY accrual_date
                 ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
             ) THEN 'NEW_PEAK'
        ELSE 'NORMAL'
    END AS peak_flag

FROM dbt_poc.accruals_unp           -- unindexed table
-- No partition pruning, no parallel hint, no index hints
