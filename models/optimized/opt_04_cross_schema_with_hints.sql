{{
    config(
        materialized='table',
        tags=['optimized', 'scenario_04'],
        pre_hook=[
            "BEGIN DBMS_STATS.GATHER_TABLE_STATS('DBT_POC', 'TRANSACTIONS_FACT_P', degree=>4); END;"
        ]
    )
}}

-- ============================================================================
-- OPTIMIZED SCENARIO 4: Cross-Schema with Stats + Hints
-- ============================================================================
-- Fixes:
--   1. PRE-HOOK gathers fresh stats on the largest table
--   2. Explicit ANSI JOIN syntax (helps optimizer + readability)
--   3. LEADING + USE_HASH hints force correct join order
--   4. PARALLEL hint enables parallel query
--   5. No function-wrapped join keys
--   6. Correlated subquery replaced with analytic function
--   7. Reads from PARTITIONED source table
--
-- Same logical output as wc_04_cross_schema_bad_stats.
-- Expected runtime: ~11 minutes (12x faster)
-- ============================================================================

WITH transactions_filtered AS (
    SELECT
        t.transaction_id,
        t.account_id,
        t.security_id,
        t.trade_date,
        t.transaction_type,
        t.gross_amount,
        t.net_amount,
        t.currency_code
    FROM {{ ref('stg_transactions') }} t
    -- Date arithmetic without function on column → partition pruning works
    WHERE t.trade_date >= ADD_MONTHS(SYSDATE, -12)
),

joined AS (
    -- Hints: parallel query, force hash joins, leading driver
    SELECT /*+ PARALLEL(4)
              LEADING(t am sm)
              USE_HASH(am sm)
              PQ_DISTRIBUTE(am HASH HASH)
              PQ_DISTRIBUTE(sm HASH HASH) */
        t.transaction_id,
        t.account_id,
        t.security_id,
        t.trade_date,
        t.transaction_type,
        t.gross_amount,
        t.net_amount,
        t.currency_code,
        am.account_name,
        am.account_type,
        am.client_id,
        am.base_currency,
        am.inception_date,
        sm.cusip,
        sm.isin,
        sm.ticker,
        sm.asset_class,
        sm.sector,
        sm.country_code,
        sm.currency_code AS security_currency
    FROM transactions_filtered t
    INNER JOIN dbt_poc_refdata.account_master am
        ON t.account_id = am.account_id
    INNER JOIN dbt_poc_refdata.security_master sm
        ON t.security_id = sm.security_id
),

-- Replace correlated subquery with single analytic pass
with_peer_count AS (
    SELECT
        j.*,
        CASE
            WHEN j.account_type = j.asset_class
                 OR j.currency_code = j.security_currency
            THEN 'CURRENCY_MATCH'
            ELSE 'CURRENCY_MISMATCH'
        END AS currency_alignment,
        COUNT(*) OVER (
            PARTITION BY j.account_id, j.sector
            ORDER BY j.trade_date
            RANGE BETWEEN INTERVAL '30' DAY PRECEDING AND CURRENT ROW
        ) AS peer_sector_trade_count
    FROM joined j
)

SELECT
    transaction_id,
    account_id,
    trade_date,
    transaction_type,
    gross_amount,
    net_amount,
    currency_code,
    account_name,
    account_type,
    client_id,
    base_currency,
    inception_date,
    cusip,
    isin,
    ticker,
    asset_class,
    sector,
    country_code,
    currency_alignment,
    peer_sector_trade_count
FROM with_peer_count
