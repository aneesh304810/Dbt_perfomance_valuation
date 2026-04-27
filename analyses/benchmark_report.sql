-- ============================================================================
-- benchmark_report.sql
--
-- Run as: dbt compile --select benchmark_report
-- Or directly: paste into your Oracle client
--
-- Produces a single-screen executive summary of all benchmark runs.
-- ============================================================================

WITH latest_run AS (
    SELECT MAX(run_id) AS run_id FROM dbt_poc.benchmark_timings
),
results AS (
    SELECT
        REGEXP_REPLACE(b.scenario, '^(wc|opt)_(0[1-6])_.*$', '\2') AS scenario_num,
        b.category,
        b.duration_seconds,
        b.row_count
    FROM dbt_poc.benchmark_timings b, latest_run lr
    WHERE b.run_id = lr.run_id
)
SELECT
    r1.scenario_num                                       AS "Scenario",
    ROUND(MAX(CASE WHEN r1.category = 'worst_case'
                   THEN r1.duration_seconds END) / 60, 2) AS "Worst (min)",
    ROUND(MAX(CASE WHEN r1.category = 'optimized'
                   THEN r1.duration_seconds END) / 60, 2) AS "Optimized (min)",
    ROUND(
        MAX(CASE WHEN r1.category = 'worst_case' THEN r1.duration_seconds END) /
        NULLIF(MAX(CASE WHEN r1.category = 'optimized' THEN r1.duration_seconds END), 0),
        2
    )                                                     AS "Speedup (x)",
    MAX(CASE WHEN r1.category = 'worst_case' THEN r1.row_count END) AS "Worst Rows",
    MAX(CASE WHEN r1.category = 'optimized' THEN r1.row_count END)  AS "Opt Rows"
FROM results r1
GROUP BY r1.scenario_num
ORDER BY r1.scenario_num
