{{ config(materialized='view') }}

SELECT
    accrual_id,
    account_id,
    security_id,
    accrual_date,
    accrual_type,
    accrual_amount,
    currency_code,
    posted_flag
FROM dbt_poc.accruals_p
