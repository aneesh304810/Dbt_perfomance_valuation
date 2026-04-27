{{ config(materialized='view') }}

-- Staging view over the partitioned transactions table
-- Used by all OPTIMIZED scenarios

SELECT
    transaction_id,
    account_id,
    security_id,
    portfolio_id,
    trade_date,
    settle_date,
    transaction_type,
    quantity,
    price,
    gross_amount,
    net_amount,
    currency_code,
    source_system,
    updated_at
FROM dbt_poc.transactions_fact_p
