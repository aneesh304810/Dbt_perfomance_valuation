{{ config(materialized='view', tags=['benchmark']) }}

-- ============================================================================
-- benchmark_summary.sql
--
-- Pivots the benchmark_timings table into a side-by-side comparison of
-- worst-case vs optimized for each scenario. This is the model that gets
-- queried for the CTO demo dashboard.
-- ============================================================================

WITH worst AS (
    SELECT
        run_id,
        REGEXP_REPLACE(scenario, '^wc_(0[1-6])_.*$', '\1') AS scenario_num,
        scenario AS worst_case_model,
        duration_seconds AS worst_case_seconds,
        row_count AS worst_case_rows
    FROM dbt_poc.benchmark_timings
    WHERE category = 'worst_case'
),

opt AS (
    SELECT
        run_id,
        REGEXP_REPLACE(scenario, '^opt_(0[1-6])_.*$', '\1') AS scenario_num,
        scenario AS optimized_model,
        duration_seconds AS optimized_seconds,
        row_count AS optimized_rows
    FROM dbt_poc.benchmark_timings
    WHERE category = 'optimized'
)

SELECT
    w.run_id,
    w.scenario_num,
    w.worst_case_model,
    o.optimized_model,
    ROUND(w.worst_case_seconds, 2)                               AS worst_case_sec,
    ROUND(o.optimized_seconds, 2)                                AS optimized_sec,
    ROUND(w.worst_case_seconds / 60, 2)                          AS worst_case_min,
    ROUND(o.optimized_seconds / 60, 2)                           AS optimized_min,
    ROUND(w.worst_case_seconds / NULLIF(o.optimized_seconds, 0), 2) AS speedup_x,
    w.worst_case_rows,
    o.optimized_rows,
    CASE
        WHEN w.worst_case_rows = o.optimized_rows THEN 'PASS'
        ELSE 'FAIL — output rowcounts differ'
    END AS parity_check
FROM worst w
LEFT JOIN opt o
    ON w.run_id = o.run_id
   AND w.scenario_num = o.scenario_num
ORDER BY w.scenario_num
