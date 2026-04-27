-- ============================================================================
-- assert_row_counts_match.sql
--
-- Critical test: validates that worst-case and optimized produce
-- identical row counts. If this fails, the speedup claims are meaningless.
-- ============================================================================

WITH wc AS (
    SELECT
        REGEXP_REPLACE(scenario, '^wc_(0[1-6])_.*$', '\1') AS scenario_num,
        row_count
    FROM dbt_poc.benchmark_timings
    WHERE category = 'worst_case'
      AND scenario != REGEXP_REPLACE(scenario, '^wc_(0[1-6])_.*$', '\1')
),
opt AS (
    SELECT
        REGEXP_REPLACE(scenario, '^opt_(0[1-6])_.*$', '\1') AS scenario_num,
        row_count
    FROM dbt_poc.benchmark_timings
    WHERE category = 'optimized'
      AND scenario != REGEXP_REPLACE(scenario, '^opt_(0[1-6])_.*$', '\1')
)
SELECT
    wc.scenario_num,
    wc.row_count AS worst_rows,
    opt.row_count AS opt_rows
FROM wc
JOIN opt ON wc.scenario_num = opt.scenario_num
WHERE wc.row_count != opt.row_count
