{# ============================================================================
   log_timing.sql

   Macros to capture model execution time into the benchmark_timings table.
   Uses pre-hook to record start, post-hook to record end + duration.
   ============================================================================ #}

{% macro start_timing(model) %}
    {# Stash start time using Oracle's session context #}
    {% set sql %}
        BEGIN
          DBMS_SESSION.SET_CONTEXT(
            'DBT_BENCH_CTX',
            'START_{{ model.name | upper }}',
            TO_CHAR(SYSTIMESTAMP, 'YYYY-MM-DD HH24:MI:SS.FF6')
          );
        EXCEPTION WHEN OTHERS THEN NULL;
        END;
    {% endset %}
    {{ return(sql) }}
{% endmacro %}


{% macro log_timing(model, category) %}
    {% set run_id = var('benchmark_run_id', 'manual_run') %}
    {% set sql %}
        INSERT INTO {{ target.schema }}.benchmark_timings (
          run_id, scenario, category, model_name,
          start_time, end_time, duration_seconds, row_count, notes
        )
        SELECT
          '{{ run_id }}',
          '{{ model.name }}',
          '{{ category }}',
          '{{ model.schema }}.{{ model.name }}',
          NVL(
            TO_TIMESTAMP(
              SYS_CONTEXT('DBT_BENCH_CTX', 'START_{{ model.name | upper }}'),
              'YYYY-MM-DD HH24:MI:SS.FF6'
            ),
            SYSTIMESTAMP - INTERVAL '1' SECOND
          ),
          SYSTIMESTAMP,
          EXTRACT(SECOND FROM (
            SYSTIMESTAMP -
            NVL(
              TO_TIMESTAMP(
                SYS_CONTEXT('DBT_BENCH_CTX', 'START_{{ model.name | upper }}'),
                'YYYY-MM-DD HH24:MI:SS.FF6'
              ),
              SYSTIMESTAMP - INTERVAL '1' SECOND
            )
          )) +
          EXTRACT(MINUTE FROM (
            SYSTIMESTAMP -
            NVL(
              TO_TIMESTAMP(
                SYS_CONTEXT('DBT_BENCH_CTX', 'START_{{ model.name | upper }}'),
                'YYYY-MM-DD HH24:MI:SS.FF6'
              ),
              SYSTIMESTAMP - INTERVAL '1' SECOND
            )
          )) * 60,
          (SELECT COUNT(*) FROM {{ this }}),
          'Auto-logged by dbt post-hook'
        FROM dual
    {% endset %}
    {{ return(sql) }}
{% endmacro %}
