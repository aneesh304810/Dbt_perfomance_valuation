{# ============================================================================
   partition_pruning_check.sql

   Macro to verify whether partition pruning is actually happening on a query.
   Useful for demonstrating to the CTO that the worst-case model is doing a
   full scan despite being "incremental".
   ============================================================================ #}

{% macro check_partition_pruning(model_name) %}
    {% set sql %}
        SELECT
          operation,
          options,
          object_name,
          partition_start,
          partition_stop,
          cardinality,
          cost
        FROM v$sql_plan
        WHERE sql_id = (
          SELECT sql_id FROM v$sql
          WHERE sql_text LIKE '%{{ model_name }}%'
            AND parsing_schema_name = '{{ target.schema }}'
            AND ROWNUM = 1
          ORDER BY last_active_time DESC
        )
        ORDER BY id
    {% endset %}
    {{ return(sql) }}
{% endmacro %}
