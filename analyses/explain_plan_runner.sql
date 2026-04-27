-- ============================================================================
-- explain_plan_runner.sql
--
-- Run as a dbt analysis: dbt compile --select explain_plan_runner
-- Then copy the compiled SQL to SQL Developer or sqlplus and run it.
-- This shows the EXPLAIN PLAN difference between worst-case and optimized.
-- ============================================================================

-- Step 1: Show the worst-case plan
EXPLAIN PLAN SET STATEMENT_ID = 'WC_04' FOR
SELECT
    t.transaction_id, t.account_id, t.gross_amount,
    am.account_name, sm.cusip, sm.sector
FROM dbt_poc.transactions_fact_unp t,
     dbt_poc_refdata.security_master sm,
     dbt_poc_refdata.account_master am
WHERE t.security_id = sm.security_id
  AND t.account_id = am.account_id
  AND TRUNC(t.trade_date) >= TRUNC(SYSDATE) - 365;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, 'WC_04', 'BASIC +PARTITION +PARALLEL'));

-- Step 2: Show the optimized plan
EXPLAIN PLAN SET STATEMENT_ID = 'OPT_04' FOR
SELECT /*+ PARALLEL(4) LEADING(t am sm) USE_HASH(am sm) */
    t.transaction_id, t.account_id, t.gross_amount,
    am.account_name, sm.cusip, sm.sector
FROM dbt_poc.transactions_fact_p t
INNER JOIN dbt_poc_refdata.account_master am ON t.account_id = am.account_id
INNER JOIN dbt_poc_refdata.security_master sm ON t.security_id = sm.security_id
WHERE t.trade_date >= ADD_MONTHS(SYSDATE, -12);

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, 'OPT_04', 'BASIC +PARTITION +PARALLEL'));

-- Compare the two plans:
-- - Worst case: NESTED LOOPS, FULL TABLE SCAN of transactions_fact_unp
-- - Optimized:  HASH JOIN, PARTITION RANGE ITERATOR with pruning
