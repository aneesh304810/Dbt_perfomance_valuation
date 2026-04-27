{# ============================================================================
   oracle_hints.sql

   Reusable Oracle optimizer hint macros. These are used in the OPTIMIZED
   models to demonstrate the impact of correct hint usage.
   ============================================================================ #}

{# Parallel execution hint #}
{% macro hint_parallel(degree=4) %}
/*+ PARALLEL({{ degree }}) */
{% endmacro %}


{# Force partition pruning on a specific column #}
{% macro hint_partition_pruning(table_alias, partition_column) %}
/*+ INDEX({{ table_alias }} idx_{{ table_alias }}_{{ partition_column }}_local) */
{% endmacro %}


{# Hash join hint when joining large to large #}
{% macro hint_hash_join(driving_alias, probe_alias) %}
/*+ USE_HASH({{ driving_alias }} {{ probe_alias }}) */
{% endmacro %}


{# Combined: parallel + hash join + leading driver #}
{% macro hint_optimized_join(driving_alias, joined_alias, degree=4) %}
/*+ PARALLEL({{ degree }})
    LEADING({{ driving_alias }} {{ joined_alias }})
    USE_HASH({{ joined_alias }})
    PQ_DISTRIBUTE({{ joined_alias }} HASH HASH) */
{% endmacro %}


{# Append hint for direct-path inserts (skips buffer cache, faster bulk load) #}
{% macro hint_append() %}
/*+ APPEND */
{% endmacro %}


{# Result cache for aggregations on stable data #}
{% macro hint_result_cache() %}
/*+ RESULT_CACHE */
{% endmacro %}


{# Materialize a CTE — sometimes Oracle inlines them, killing perf #}
{% macro hint_materialize_cte() %}
/*+ MATERIALIZE */
{% endmacro %}


{# Composite hint for window function optimization #}
{% macro hint_window_optimized(table_alias, partition_col, order_col, degree=4) %}
/*+ PARALLEL({{ degree }})
    INDEX({{ table_alias }} idx_{{ table_alias }}_{{ partition_col }}_{{ order_col }})
    NO_GBY_PUSHDOWN */
{% endmacro %}
