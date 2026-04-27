-- ============================================================================
-- assert_speedup_threshold.sql
--
-- Test fails if any optimized scenario is NOT at least 3x faster than its
-- worst-case counterpart. This is a guardrail against accidental regression.
-- ============================================================================

SELECT
    scenario_num,
    worst_case_seconds,
    optimized_seconds,
    speedup_x
FROM (
    SELECT
        w.run_id,
        REGEXP_REPLACE(w.scenario, '^wc_(0[1-6])_.*$', '\1') AS scenario_num,
        w.duration_seconds AS worst_case_seconds,
        o.duration_seconds AS optimized_seconds,
        ROUND(w.duration_seconds / NULLIF(o.duration_seconds, 0), 2) AS speedup_x
    FROM dbt_poc.benchmark_timings w
    JOIN dbt_poc.benchmark_timings o
        ON w.run_id = o.run_id
       AND REGEXP_REPLACE(w.scenario, '^wc_(0[1-6])_.*$', '\1') =
           REGEXP_REPLACE(o.scenario, '^opt_(0[1-6])_.*$', '\1')
    WHERE w.category = 'worst_case'
      AND o.category = 'optimized'
)
WHERE speedup_x < 3
