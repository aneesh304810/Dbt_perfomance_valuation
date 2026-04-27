{{ config(materialized='view') }}

SELECT
    position_id,
    account_id,
    security_id,
    as_of_date,
    quantity,
    market_value,
    cost_basis,
    unrealized_gl,
    updated_at,
    source_hash
FROM dbt_poc.positions_history_p
