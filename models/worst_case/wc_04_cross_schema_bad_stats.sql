{{
    config(
        materialized='table',
        tags=['worst_case', 'scenario_04']
    )
}}

-- ============================================================================
-- WORST CASE SCENARIO 4: Cross-Schema Joins with Stale Stats (the silent killer)
-- ============================================================================
-- This is the worst real-world scenario. Three tables across two schemas:
--   - dbt_poc.transactions_fact_unp (NO stats — see 01_generate_sample_data.py)
--   - dbt_poc_refdata.security_master (has stats)
--   - dbt_poc_refdata.account_master (has stats)
--
-- Without stats on the largest table, Oracle's CBO underestimates cardinality
-- and chooses NESTED LOOP joins where it should choose HASH joins. On 2M rows
-- joined against 500 securities and 1000 accounts, the optimizer can pick a
-- plan that takes 2+ hours and may even ORA-01652 on TEMP exhaustion.
--
-- Why it's bad:
--   1. No stats on transactions_fact_unp → cardinality underestimate
--   2. Cross-schema join ordering left to optimizer with bad data
--   3. No optimizer hints
--   4. Function on join column (UPPER) prevents index usage
--   5. Multi-step subquery aggregation (correlated)
--
-- Expected runtime on 2M rows / 8 CPU / 16GB: ~130 minutes (often longer)
-- ============================================================================

SELECT
    t.transaction_id,
    t.account_id,
    t.trade_date,
    t.transaction_type,
    t.gross_amount,
    t.net_amount,
    t.currency_code,
    -- Account master enrichment
    am.account_name,
    am.account_type,
    am.client_id,
    am.base_currency,
    am.inception_date,
    -- Security master enrichment
    sm.cusip,
    sm.isin,
    sm.ticker,
    sm.asset_class,
    sm.sector,
    sm.country_code,
    -- Bad: function-wrapped join key kills index
    CASE
        WHEN UPPER(am.account_type) = UPPER(sm.asset_class)
             OR UPPER(t.currency_code) = UPPER(sm.currency_code)
        THEN 'CURRENCY_MATCH'
        ELSE 'CURRENCY_MISMATCH'
    END AS currency_alignment,
    -- Bad: correlated subquery counting peer trades
    (
        SELECT COUNT(*)
        FROM dbt_poc.transactions_fact_unp t2,
             dbt_poc_refdata.security_master sm2
        WHERE t2.security_id = sm2.security_id
          AND sm2.sector = sm.sector
          AND t2.account_id = t.account_id
          AND t2.trade_date BETWEEN t.trade_date - 30 AND t.trade_date
    ) AS peer_sector_trade_count
FROM dbt_poc.transactions_fact_unp t,
     dbt_poc_refdata.security_master sm,
     dbt_poc_refdata.account_master am
-- Bad: Oracle 8i style comma joins, no explicit join order, all join
-- predicates in WHERE clause make optimizer guess
WHERE t.security_id = sm.security_id
  AND t.account_id = am.account_id
  AND TRUNC(t.trade_date) >= TRUNC(SYSDATE) - 365  -- function wraps date
