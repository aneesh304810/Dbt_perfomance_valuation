{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_05']
    )
}}

-- ============================================================================
-- WORST CASE SCENARIO 5: Full-Refresh Pattern on Partitioned Fact Table
-- ============================================================================
-- This scenario simulates what happens when --full-refresh is used on a
-- partitioned fact table. dbt's table materialization does:
--   1. CREATE TABLE new_table AS SELECT ...
--   2. DROP TABLE old_table
--   3. RENAME new_table TO old_table
--
-- Step 2 acquires an EXCLUSIVE lock. If any pipeline is reading the table
-- (Addepar feed, downstream Airflow task), they hang or ORA-00054.
--
-- Worse: the partition definitions are LOST when dropped. The new table
-- starts as a heap table unless explicit partition DDL is in the create
-- statement. dbt has no partition awareness in standard table materialization.
--
-- Why it's bad:
--   1. Full table scan + write on every refresh (no incremental)
--   2. Partition metadata destroyed
--   3. Lock contention with concurrent readers
--   4. Stats invalidated, must be regathered
--   5. NO_DATA_FOUND windows during the rename
--
-- Expected runtime on 5M positions / 8 CPU / 16GB: ~95 min + lock cascade
-- ============================================================================

WITH all_positions AS (
    -- Reads ALL position data — no incremental filter
    SELECT
        position_id,
        account_id,
        security_id,
        as_of_date,
        quantity,
        market_value,
        cost_basis,
        unrealized_gl,
        updated_at
    FROM dbt_poc.positions_history_p   -- Reads from the partitioned source
),

-- Recompute all derived measures from scratch
enriched AS (
    SELECT
        p.*,
        -- Performance metrics
        CASE
            WHEN p.cost_basis = 0 THEN NULL
            ELSE (p.market_value - p.cost_basis) / p.cost_basis
        END AS return_pct,
        -- Risk classification (recomputed for every row)
        CASE
            WHEN p.market_value > 1000000 THEN 'HIGH'
            WHEN p.market_value > 100000  THEN 'MEDIUM'
            ELSE 'LOW'
        END AS exposure_tier,
        -- Compute moving average over the same fact (self-join, no index)
        (
            SELECT AVG(p2.market_value)
            FROM dbt_poc.positions_history_p p2
            WHERE p2.account_id = p.account_id
              AND p2.security_id = p.security_id
              AND p2.as_of_date BETWEEN p.as_of_date - 90 AND p.as_of_date
        ) AS rolling_90d_avg_mv
    FROM all_positions p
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
    return_pct,
    exposure_tier,
    rolling_90d_avg_mv,
    updated_at
FROM enriched
