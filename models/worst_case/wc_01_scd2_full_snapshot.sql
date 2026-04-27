{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_01']
    )
}}

-- ============================================================================
-- WORST CASE SCENARIO 1: Full SCD Type 2 Rebuild Every Run
-- ============================================================================
-- This model rebuilds the ENTIRE position history dimension every dbt run,
-- including row-by-row hash comparison against a 2M+ row table with NO
-- partition pruning, NO incremental filter, NO indexes used.
--
-- Why it's bad:
--   1. Reads entire positions_history_unp table on every run
--   2. Self-joins with LAG() over an unbounded window
--   3. Computes hash of every row to detect changes
--   4. Materializes as full table — drops + recreates each run
--   5. No partition pruning (table isn't partitioned)
--
-- Expected runtime on 2M rows / 8 CPU / 16GB: ~52 minutes
-- ============================================================================

WITH all_history AS (
    -- Full table scan: NO date filter, NO partition pruning possible
    SELECT
        position_id,
        account_id,
        security_id,
        as_of_date,
        quantity,
        market_value,
        cost_basis,
        unrealized_gl,
        updated_at,
        -- Compute hash of every row to detect changes
        STANDARD_HASH(
            account_id || '|' ||
            security_id || '|' ||
            TO_CHAR(quantity, '9999999999999.999999') || '|' ||
            TO_CHAR(market_value, '99999999999.99') || '|' ||
            TO_CHAR(cost_basis, '99999999999.99'),
            'SHA256'
        ) AS row_hash
    FROM dbt_poc.positions_history_unp
    -- No WHERE clause — reads everything
),

-- LAG over the entire dataset, partitioned by natural key
with_previous AS (
    SELECT
        h.*,
        LAG(row_hash) OVER (
            PARTITION BY account_id, security_id
            ORDER BY as_of_date
        ) AS prev_row_hash,
        LAG(as_of_date) OVER (
            PARTITION BY account_id, security_id
            ORDER BY as_of_date
        ) AS prev_as_of_date,
        LEAD(as_of_date) OVER (
            PARTITION BY account_id, security_id
            ORDER BY as_of_date
        ) AS next_as_of_date
    FROM all_history h
),

-- SCD2 effective dating with cross-row comparisons
scd2_typed AS (
    SELECT
        position_id,
        account_id,
        security_id,
        as_of_date,
        quantity,
        market_value,
        cost_basis,
        unrealized_gl,
        row_hash,
        as_of_date AS dbt_valid_from,
        NVL(
            next_as_of_date - INTERVAL '1' DAY,
            DATE '9999-12-31'
        ) AS dbt_valid_to,
        CASE
            WHEN next_as_of_date IS NULL THEN 'Y'
            ELSE 'N'
        END AS is_current_flag,
        CASE
            WHEN prev_row_hash IS NULL THEN 'NEW'
            WHEN prev_row_hash != row_hash THEN 'CHANGED'
            ELSE 'UNCHANGED'
        END AS change_type
    FROM with_previous
)

SELECT
    position_id,
    account_id,
    security_id,
    as_of_date,
    quantity,
    market_value,
    cost_basis,
    unrealized_gl,
    row_hash,
    dbt_valid_from,
    dbt_valid_to,
    is_current_flag,
    change_type
FROM scd2_typed
WHERE change_type != 'UNCHANGED'   -- filter applied AFTER the expensive work
