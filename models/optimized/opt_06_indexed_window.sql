{{
    config(
        materialized='table',
        tags=['optimized', 'scenario_06']
    )
}}

-- ============================================================================
-- OPTIMIZED SCENARIO 6: Window Functions on Indexed Partitioned Table
-- ============================================================================
-- The worst-case version sorted the entire 1M-row dataset multiple times
-- because each window had a different PARTITION BY/ORDER BY combination.
-- This optimized version:
--   1. Reads from PARTITIONED + INDEXED source (accruals_p)
--   2. Index on (account_id, accrual_date) supports the dominant window
--   3. Combines compatible windows in a single CTE so the sort is reused
--   4. Parallel hint enables parallel sort + parallel window computation
--   5. NO_GBY_PUSHDOWN hint prevents bad plan transformations
--
-- Same logical output as wc_06_unbounded_window.
-- Expected runtime: ~4 minutes (9x faster)
-- ============================================================================

WITH base AS (
    SELECT /*+ PARALLEL(4)
              INDEX(a idx_acc_p_window)
              NO_GBY_PUSHDOWN */
        a.accrual_id,
        a.account_id,
        a.security_id,
        a.accrual_date,
        a.accrual_type,
        a.accrual_amount,
        a.currency_code,
        a.posted_flag
    FROM {{ ref('stg_accruals') }} a
),

-- Group windows that share PARTITION BY/ORDER BY into one CTE
-- so Oracle can do them in one sort pass
account_windows AS (
    SELECT
        b.*,
        SUM(accrual_amount) OVER (
            PARTITION BY account_id
            ORDER BY accrual_date, accrual_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS account_running_balance,
        COUNT(*) OVER (
            PARTITION BY account_id
            ORDER BY accrual_date, accrual_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS account_running_count,
        AVG(accrual_amount) OVER (
            PARTITION BY account_id
            ORDER BY accrual_date
            RANGE BETWEEN INTERVAL '30' DAY PRECEDING AND CURRENT ROW
        ) AS rolling_30d_avg,
        MAX(accrual_amount) OVER (
            PARTITION BY account_id
            ORDER BY accrual_date
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
        ) AS prior_max_for_peak
    FROM base b
),

other_windows AS (
    SELECT
        a.*,
        MAX(accrual_amount) OVER (
            PARTITION BY account_id, accrual_type
            ORDER BY accrual_date, accrual_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS running_max_by_type,
        LAG(accrual_amount, 1) OVER (
            PARTITION BY account_id, security_id
            ORDER BY accrual_date
        ) AS prev_accrual_amount
    FROM account_windows a
)

SELECT
    accrual_id,
    account_id,
    security_id,
    accrual_date,
    accrual_type,
    accrual_amount,
    currency_code,
    posted_flag,
    account_running_balance,
    account_running_count,
    rolling_30d_avg,
    running_max_by_type,
    prev_accrual_amount,
    CASE
        WHEN accrual_amount > prior_max_for_peak THEN 'NEW_PEAK'
        ELSE 'NORMAL'
    END AS peak_flag
FROM other_windows
