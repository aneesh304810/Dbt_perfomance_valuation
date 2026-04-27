-- ============================================================================
-- 03_gather_oracle_stats.sql
--
-- Run this BEFORE the optimized scenarios to ensure the CBO has fresh stats.
-- Notice we deliberately do NOT gather stats on the *_unp tables — those
-- are the tables used by the worst-case scenarios and are meant to have
-- stale or missing stats to demonstrate the optimizer pain point.
--
-- Usage:
--   sqlplus dbt_poc/PocPassword1@localhost:1521/FREEPDB1 @scripts/03_gather_oracle_stats.sql
-- ============================================================================

PROMPT Gathering stats on partitioned (optimized) tables...

BEGIN
  DBMS_STATS.GATHER_TABLE_STATS(
    ownname          => 'DBT_POC',
    tabname          => 'TRANSACTIONS_FACT_P',
    estimate_percent => DBMS_STATS.AUTO_SAMPLE_SIZE,
    method_opt       => 'FOR ALL COLUMNS SIZE AUTO',
    cascade          => TRUE,
    degree           => 4,
    granularity      => 'AUTO'
  );
END;
/

BEGIN
  DBMS_STATS.GATHER_TABLE_STATS(
    ownname          => 'DBT_POC',
    tabname          => 'POSITIONS_HISTORY_P',
    estimate_percent => DBMS_STATS.AUTO_SAMPLE_SIZE,
    method_opt       => 'FOR ALL COLUMNS SIZE AUTO',
    cascade          => TRUE,
    degree           => 4
  );
END;
/

BEGIN
  DBMS_STATS.GATHER_TABLE_STATS(
    ownname          => 'DBT_POC',
    tabname          => 'ACCRUALS_P',
    estimate_percent => DBMS_STATS.AUTO_SAMPLE_SIZE,
    method_opt       => 'FOR ALL COLUMNS SIZE AUTO',
    cascade          => TRUE,
    degree           => 4
  );
END;
/

BEGIN
  DBMS_STATS.GATHER_SCHEMA_STATS(
    ownname          => 'DBT_POC_REFDATA',
    estimate_percent => DBMS_STATS.AUTO_SAMPLE_SIZE,
    cascade          => TRUE
  );
END;
/

PROMPT
PROMPT Worst-case (_unp) tables intentionally left without fresh stats.
PROMPT This is by design to demonstrate the CBO impact of stale statistics.
PROMPT
PROMPT To "fix" the worst case (so you can show before/after of stats alone),
PROMPT uncomment and run:
PROMPT
PROMPT -- BEGIN
PROMPT --   DBMS_STATS.GATHER_TABLE_STATS('DBT_POC', 'TRANSACTIONS_FACT_UNP', degree=>4);
PROMPT --   DBMS_STATS.GATHER_TABLE_STATS('DBT_POC', 'POSITIONS_HISTORY_UNP', degree=>4);
PROMPT --   DBMS_STATS.GATHER_TABLE_STATS('DBT_POC', 'ACCRUALS_UNP', degree=>4);
PROMPT -- END;
PROMPT -- /

EXIT;
