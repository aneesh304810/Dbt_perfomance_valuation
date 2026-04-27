-- ============================================================================
-- 00_setup_oracle_schema.sql
--
-- Creates two parallel schemas:
--   DBT_POC          → main working schema for dbt models
--   DBT_POC_REFDATA  → secondary schema used to demonstrate cross-schema joins
--
-- Tables are created with REALISTIC structures matching SWP migration patterns:
-- transactions, positions, prices, accruals.
--
-- Some tables are intentionally created without partitioning or indexes so the
-- "worst case" scenarios can run against them. Partitioned/indexed equivalents
-- exist for the "optimized" scenarios.
-- ============================================================================

-- Drop existing if rerunning
BEGIN EXECUTE IMMEDIATE 'DROP USER dbt_poc CASCADE'; EXCEPTION WHEN OTHERS THEN NULL; END;
/
BEGIN EXECUTE IMMEDIATE 'DROP USER dbt_poc_refdata CASCADE'; EXCEPTION WHEN OTHERS THEN NULL; END;
/

-- Create users
CREATE USER dbt_poc IDENTIFIED BY PocPassword1
  DEFAULT TABLESPACE USERS
  TEMPORARY TABLESPACE TEMP
  QUOTA UNLIMITED ON USERS;

CREATE USER dbt_poc_refdata IDENTIFIED BY PocPassword1
  DEFAULT TABLESPACE USERS
  TEMPORARY TABLESPACE TEMP
  QUOTA UNLIMITED ON USERS;

GRANT CONNECT, RESOURCE, CREATE SESSION, CREATE TABLE, CREATE VIEW,
      CREATE MATERIALIZED VIEW, CREATE PROCEDURE, CREATE TRIGGER,
      CREATE SEQUENCE, CREATE SYNONYM, ALTER SESSION TO dbt_poc;
GRANT CONNECT, RESOURCE, CREATE SESSION, CREATE TABLE TO dbt_poc_refdata;
GRANT SELECT ANY DICTIONARY TO dbt_poc;
GRANT EXECUTE ON DBMS_STATS TO dbt_poc;
GRANT EXECUTE ON DBMS_LOCK TO dbt_poc;

-- Cross-schema grants
GRANT SELECT ON dbt_poc_refdata TO dbt_poc;

ALTER SESSION SET CURRENT_SCHEMA = dbt_poc;

-- ============================================================================
-- WORST-CASE TABLES (no partitioning, no useful indexes, stale stats friendly)
-- ============================================================================

-- transactions_fact_unp: NO PARTITIONING (worst case)
CREATE TABLE dbt_poc.transactions_fact_unp (
  transaction_id    NUMBER(15) NOT NULL,
  account_id        NUMBER(10) NOT NULL,
  security_id       NUMBER(10) NOT NULL,
  portfolio_id      NUMBER(10) NOT NULL,
  trade_date        DATE       NOT NULL,
  settle_date       DATE,
  transaction_type  VARCHAR2(20),
  quantity          NUMBER(18,6),
  price             NUMBER(18,6),
  gross_amount      NUMBER(18,2),
  net_amount        NUMBER(18,2),
  currency_code     VARCHAR2(3),
  source_system     VARCHAR2(20),
  updated_at        TIMESTAMP  DEFAULT SYSTIMESTAMP,
  CONSTRAINT pk_tx_unp PRIMARY KEY (transaction_id)
);

-- positions_history_unp: SCD2 source, no partitioning
CREATE TABLE dbt_poc.positions_history_unp (
  position_id       NUMBER(15) NOT NULL,
  account_id        NUMBER(10) NOT NULL,
  security_id       NUMBER(10) NOT NULL,
  as_of_date        DATE       NOT NULL,
  quantity          NUMBER(18,6),
  market_value      NUMBER(18,2),
  cost_basis        NUMBER(18,2),
  unrealized_gl     NUMBER(18,2),
  updated_at        TIMESTAMP  DEFAULT SYSTIMESTAMP,
  source_hash       VARCHAR2(64),
  CONSTRAINT pk_pos_unp PRIMARY KEY (position_id, as_of_date)
);

-- accruals_unp: large data, no useful indexes
CREATE TABLE dbt_poc.accruals_unp (
  accrual_id        NUMBER(15) NOT NULL,
  account_id        NUMBER(10) NOT NULL,
  security_id       NUMBER(10) NOT NULL,
  accrual_date      DATE       NOT NULL,
  accrual_type      VARCHAR2(20),
  accrual_amount    NUMBER(18,4),
  currency_code     VARCHAR2(3),
  posted_flag       VARCHAR2(1) DEFAULT 'N',
  CONSTRAINT pk_acc_unp PRIMARY KEY (accrual_id)
);

-- ============================================================================
-- OPTIMIZED TABLES (partitioned, indexed, stats-ready)
-- ============================================================================

-- transactions_fact_p: RANGE PARTITIONED on trade_date (monthly)
CREATE TABLE dbt_poc.transactions_fact_p (
  transaction_id    NUMBER(15) NOT NULL,
  account_id        NUMBER(10) NOT NULL,
  security_id       NUMBER(10) NOT NULL,
  portfolio_id      NUMBER(10) NOT NULL,
  trade_date        DATE       NOT NULL,
  settle_date       DATE,
  transaction_type  VARCHAR2(20),
  quantity          NUMBER(18,6),
  price             NUMBER(18,6),
  gross_amount      NUMBER(18,2),
  net_amount        NUMBER(18,2),
  currency_code     VARCHAR2(3),
  source_system     VARCHAR2(20),
  updated_at        TIMESTAMP  DEFAULT SYSTIMESTAMP
)
PARTITION BY RANGE (trade_date)
INTERVAL (NUMTOYMINTERVAL(1, 'MONTH'))
(
  PARTITION p_initial VALUES LESS THAN (DATE '2022-01-01')
);

CREATE INDEX dbt_poc.idx_tx_p_account_date ON dbt_poc.transactions_fact_p (account_id, trade_date) LOCAL;
CREATE INDEX dbt_poc.idx_tx_p_security ON dbt_poc.transactions_fact_p (security_id) LOCAL;
CREATE INDEX dbt_poc.idx_tx_p_updated ON dbt_poc.transactions_fact_p (updated_at) LOCAL;

-- positions_history_p: PARTITIONED on as_of_date
CREATE TABLE dbt_poc.positions_history_p (
  position_id       NUMBER(15) NOT NULL,
  account_id        NUMBER(10) NOT NULL,
  security_id       NUMBER(10) NOT NULL,
  as_of_date        DATE       NOT NULL,
  quantity          NUMBER(18,6),
  market_value      NUMBER(18,2),
  cost_basis        NUMBER(18,2),
  unrealized_gl     NUMBER(18,2),
  updated_at        TIMESTAMP  DEFAULT SYSTIMESTAMP,
  source_hash       VARCHAR2(64)
)
PARTITION BY RANGE (as_of_date)
INTERVAL (NUMTOYMINTERVAL(1, 'MONTH'))
(
  PARTITION p_initial VALUES LESS THAN (DATE '2022-01-01')
);

CREATE INDEX dbt_poc.idx_pos_p_account ON dbt_poc.positions_history_p (account_id, as_of_date) LOCAL;
CREATE INDEX dbt_poc.idx_pos_p_security ON dbt_poc.positions_history_p (security_id, as_of_date) LOCAL;

-- accruals_p: with composite index for window functions
CREATE TABLE dbt_poc.accruals_p (
  accrual_id        NUMBER(15) NOT NULL,
  account_id        NUMBER(10) NOT NULL,
  security_id       NUMBER(10) NOT NULL,
  accrual_date      DATE       NOT NULL,
  accrual_type      VARCHAR2(20),
  accrual_amount    NUMBER(18,4),
  currency_code     VARCHAR2(3),
  posted_flag       VARCHAR2(1) DEFAULT 'N'
)
PARTITION BY RANGE (accrual_date)
INTERVAL (NUMTOYMINTERVAL(1, 'MONTH'))
(
  PARTITION p_initial VALUES LESS THAN (DATE '2022-01-01')
);

CREATE INDEX dbt_poc.idx_acc_p_window ON dbt_poc.accruals_p (account_id, accrual_date) LOCAL;

-- ============================================================================
-- REFERENCE DATA SCHEMA (for cross-schema scenario)
-- ============================================================================

CREATE TABLE dbt_poc_refdata.security_master (
  security_id        NUMBER(10) NOT NULL,
  cusip              VARCHAR2(9),
  isin               VARCHAR2(12),
  ticker             VARCHAR2(20),
  asset_class        VARCHAR2(30),
  sector             VARCHAR2(50),
  country_code       VARCHAR2(3),
  currency_code      VARCHAR2(3),
  issue_date         DATE,
  maturity_date      DATE,
  CONSTRAINT pk_secmaster PRIMARY KEY (security_id)
);

CREATE TABLE dbt_poc_refdata.account_master (
  account_id         NUMBER(10) NOT NULL,
  account_name       VARCHAR2(100),
  client_id          NUMBER(10),
  account_type       VARCHAR2(30),
  base_currency      VARCHAR2(3),
  inception_date     DATE,
  CONSTRAINT pk_acctmaster PRIMARY KEY (account_id)
);

-- ============================================================================
-- BENCHMARK TIMING TABLE
-- ============================================================================

CREATE TABLE dbt_poc.benchmark_timings (
  run_id            VARCHAR2(50),
  scenario          VARCHAR2(100),
  category          VARCHAR2(20),  -- 'worst_case' or 'optimized'
  model_name        VARCHAR2(200),
  start_time        TIMESTAMP,
  end_time          TIMESTAMP,
  duration_seconds  NUMBER(15,3),
  row_count         NUMBER(15),
  notes             VARCHAR2(500)
);

CREATE INDEX dbt_poc.idx_bench_run ON dbt_poc.benchmark_timings (run_id, scenario);

-- ============================================================================
-- Done
-- ============================================================================
PROMPT Schema setup complete. Next: run scripts/01_generate_sample_data.py
EXIT;
