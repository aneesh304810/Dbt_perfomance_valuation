-- ============================================================================
-- 04_teardown.sql
--
-- Drops everything created by this POC. Use when you're done with the demo
-- or want to start completely fresh.
--
-- Usage:
--   sqlplus system/PocPassword1@localhost:1521/FREEPDB1 @scripts/04_teardown.sql
-- ============================================================================

PROMPT Tearing down POC schemas...

BEGIN EXECUTE IMMEDIATE 'DROP USER dbt_poc CASCADE'; EXCEPTION WHEN OTHERS THEN NULL; END;
/

BEGIN EXECUTE IMMEDIATE 'DROP USER dbt_poc_refdata CASCADE'; EXCEPTION WHEN OTHERS THEN NULL; END;
/

PURGE RECYCLEBIN;

PROMPT Teardown complete. To rebuild: run scripts/00_setup_oracle_schema.sql
EXIT;
