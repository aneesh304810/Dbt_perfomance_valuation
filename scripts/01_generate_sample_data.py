#!/usr/bin/env python3
"""
01_generate_sample_data.py

Generates realistic financial transaction data and loads into BOTH the
unpartitioned (worst-case) and partitioned (optimized) versions of each table.
This ensures both worst-case and optimized scenarios run against IDENTICAL data,
making the runtime comparison apples-to-apples.

Default volume: 2,000,000 transactions across 3 years of trade dates.

Usage:
    python 01_generate_sample_data.py --rows 2000000 \
        --host localhost --port 1521 --service FREEPDB1 \
        --user dbt_poc --password PocPassword1
"""

import argparse
import random
import sys
from datetime import date, datetime, timedelta
from decimal import Decimal

import oracledb
from faker import Faker

fake = Faker()
random.seed(42)
Faker.seed(42)

TX_TYPES = ['BUY', 'SELL', 'DIV', 'INT', 'FEE', 'TRANSFER_IN', 'TRANSFER_OUT']
ACCRUAL_TYPES = ['INCOME', 'EXPENSE', 'INTEREST', 'DIVIDEND', 'FEE']
CURRENCIES = ['USD', 'EUR', 'GBP', 'JPY', 'CAD']
ASSET_CLASSES = ['EQUITY', 'FIXED_INCOME', 'MMF', 'ETF', 'MUTUAL_FUND', 'ALTERNATIVES']
SECTORS = ['TECHNOLOGY', 'FINANCIAL', 'HEALTHCARE', 'ENERGY', 'CONSUMER',
           'INDUSTRIAL', 'UTILITIES', 'MATERIALS', 'REAL_ESTATE']
SOURCE_SYSTEMS = ['ADVANTAGE', 'STAR', 'EXTERNAL_FEED', 'MANUAL']


def parse_args():
    p = argparse.ArgumentParser()
    p.add_argument('--host', default='localhost')
    p.add_argument('--port', type=int, default=1521)
    p.add_argument('--service', default='FREEPDB1')
    p.add_argument('--user', default='dbt_poc')
    p.add_argument('--password', default='PocPassword1')
    p.add_argument('--refdata-user', default='dbt_poc_refdata')
    p.add_argument('--rows', type=int, default=2_000_000,
                   help='Number of transaction rows (default 2M)')
    p.add_argument('--accounts', type=int, default=1000)
    p.add_argument('--securities', type=int, default=500)
    p.add_argument('--portfolios', type=int, default=200)
    p.add_argument('--start-date', default='2023-01-01')
    p.add_argument('--end-date', default='2026-04-25')
    p.add_argument('--batch-size', type=int, default=10_000)
    return p.parse_args()


def connect(args, user=None, password=None):
    user = user or args.user
    password = password or args.password
    dsn = oracledb.makedsn(args.host, args.port, service_name=args.service)
    conn = oracledb.connect(user=user, password=password, dsn=dsn)
    conn.autocommit = False
    return conn


def load_reference_data(args):
    """Load security_master and account_master into refdata schema."""
    print(f"[1/5] Loading reference data into {args.refdata_user}...")
    conn = connect(args, user=args.refdata_user, password=args.password)
    cur = conn.cursor()

    # Securities
    securities = []
    for sec_id in range(1, args.securities + 1):
        cusip = fake.bothify(text='?########', letters='ABCDEFGHJKLMNPQRSTUVWXYZ')[:9]
        isin = f"US{cusip}{random.randint(0,9)}"
        securities.append((
            sec_id,
            cusip,
            isin,
            fake.lexify(text='????').upper(),
            random.choice(ASSET_CLASSES),
            random.choice(SECTORS),
            random.choice(['USA', 'GBR', 'JPN', 'DEU', 'CAN']),
            random.choice(CURRENCIES),
            fake.date_between(start_date='-10y', end_date='-1y'),
            fake.date_between(start_date='+1y', end_date='+30y'),
        ))
    cur.executemany(
        """INSERT INTO security_master
           (security_id, cusip, isin, ticker, asset_class, sector,
            country_code, currency_code, issue_date, maturity_date)
           VALUES (:1,:2,:3,:4,:5,:6,:7,:8,:9,:10)""",
        securities
    )

    # Accounts
    accounts = []
    for acc_id in range(1, args.accounts + 1):
        accounts.append((
            acc_id,
            fake.company()[:100],
            random.randint(1, 200),
            random.choice(['INSTITUTIONAL', 'RETAIL', 'TRUST', 'FOUNDATION']),
            random.choice(CURRENCIES),
            fake.date_between(start_date='-15y', end_date='-1y'),
        ))
    cur.executemany(
        """INSERT INTO account_master
           (account_id, account_name, client_id, account_type,
            base_currency, inception_date)
           VALUES (:1,:2,:3,:4,:5,:6)""",
        accounts
    )

    conn.commit()
    cur.close()
    conn.close()
    print(f"   ✓ Loaded {len(securities)} securities, {len(accounts)} accounts")


def date_range(start, end):
    """Yield random date between start and end."""
    delta = (end - start).days
    return start + timedelta(days=random.randint(0, delta))


def load_transactions(args):
    """Load transactions into BOTH unpartitioned and partitioned tables."""
    print(f"[2/5] Generating {args.rows:,} transactions...")
    conn = connect(args)
    cur = conn.cursor()

    start = datetime.strptime(args.start_date, '%Y-%m-%d').date()
    end = datetime.strptime(args.end_date, '%Y-%m-%d').date()

    insert_sql_unp = """
        INSERT INTO transactions_fact_unp
        (transaction_id, account_id, security_id, portfolio_id, trade_date,
         settle_date, transaction_type, quantity, price, gross_amount,
         net_amount, currency_code, source_system, updated_at)
        VALUES (:1,:2,:3,:4,:5,:6,:7,:8,:9,:10,:11,:12,:13,:14)
    """
    insert_sql_p = """
        INSERT INTO transactions_fact_p
        (transaction_id, account_id, security_id, portfolio_id, trade_date,
         settle_date, transaction_type, quantity, price, gross_amount,
         net_amount, currency_code, source_system, updated_at)
        VALUES (:1,:2,:3,:4,:5,:6,:7,:8,:9,:10,:11,:12,:13,:14)
    """

    batch = []
    written = 0
    for i in range(1, args.rows + 1):
        trade_dt = date_range(start, end)
        settle_dt = trade_dt + timedelta(days=random.choice([1, 2, 3]))
        qty = round(random.uniform(1, 10000), 4)
        price = round(random.uniform(1, 500), 4)
        gross = round(qty * price, 2)
        net = round(gross - random.uniform(0, gross * 0.005), 2)

        # Late-arriving data simulation: ~15% of rows have updated_at
        # significantly after their trade_date (corrections, accruals)
        if random.random() < 0.15:
            updated_at = datetime.combine(
                trade_dt + timedelta(days=random.randint(30, 90)),
                datetime.min.time()
            )
        else:
            updated_at = datetime.combine(
                trade_dt, datetime.min.time()
            ) + timedelta(hours=random.randint(8, 18))

        batch.append((
            i,
            random.randint(1, args.accounts),
            random.randint(1, args.securities),
            random.randint(1, args.portfolios),
            trade_dt,
            settle_dt,
            random.choice(TX_TYPES),
            qty,
            price,
            gross,
            net,
            random.choice(CURRENCIES),
            random.choice(SOURCE_SYSTEMS),
            updated_at,
        ))

        if len(batch) >= args.batch_size:
            cur.executemany(insert_sql_unp, batch)
            cur.executemany(insert_sql_p, batch)
            conn.commit()
            written += len(batch)
            print(f"   {written:,}/{args.rows:,} ({100*written/args.rows:.1f}%)",
                  end='\r', flush=True)
            batch = []

    if batch:
        cur.executemany(insert_sql_unp, batch)
        cur.executemany(insert_sql_p, batch)
        conn.commit()
        written += len(batch)

    print(f"   ✓ Loaded {written:,} transactions into both tables          ")
    cur.close()
    conn.close()


def load_positions(args):
    """Generate position snapshots: 1 row per (account, security, month-end)."""
    print(f"[3/5] Generating position history...")
    conn = connect(args)
    cur = conn.cursor()

    start = datetime.strptime(args.start_date, '%Y-%m-%d').date()
    end = datetime.strptime(args.end_date, '%Y-%m-%d').date()

    # Generate month-end dates
    month_ends = []
    cur_dt = start
    while cur_dt <= end:
        next_month = (cur_dt.replace(day=28) + timedelta(days=4)).replace(day=1)
        month_end = next_month - timedelta(days=1)
        if month_end <= end:
            month_ends.append(month_end)
        cur_dt = next_month

    # ~30% of accounts hold ~50% of securities each month
    insert_sql_unp = """
        INSERT INTO positions_history_unp
        (position_id, account_id, security_id, as_of_date, quantity,
         market_value, cost_basis, unrealized_gl, updated_at, source_hash)
        VALUES (:1,:2,:3,:4,:5,:6,:7,:8,:9,:10)
    """
    insert_sql_p = """
        INSERT INTO positions_history_p
        (position_id, account_id, security_id, as_of_date, quantity,
         market_value, cost_basis, unrealized_gl, updated_at, source_hash)
        VALUES (:1,:2,:3,:4,:5,:6,:7,:8,:9,:10)
    """

    pos_id = 0
    batch = []
    for me_date in month_ends:
        active_accounts = random.sample(
            range(1, args.accounts + 1),
            int(args.accounts * 0.3)
        )
        for acc in active_accounts:
            held = random.sample(
                range(1, args.securities + 1),
                int(args.securities * 0.5)
            )
            for sec in held:
                pos_id += 1
                qty = round(random.uniform(100, 50000), 4)
                cost = round(qty * random.uniform(50, 200), 2)
                mv = round(cost * random.uniform(0.7, 1.5), 2)
                ugl = round(mv - cost, 2)
                src_hash = fake.sha256()[:64]
                batch.append((
                    pos_id, acc, sec, me_date, qty, mv, cost, ugl,
                    datetime.combine(me_date, datetime.min.time()),
                    src_hash,
                ))
                if len(batch) >= args.batch_size:
                    cur.executemany(insert_sql_unp, batch)
                    cur.executemany(insert_sql_p, batch)
                    conn.commit()
                    batch = []

    if batch:
        cur.executemany(insert_sql_unp, batch)
        cur.executemany(insert_sql_p, batch)
        conn.commit()

    print(f"   ✓ Loaded {pos_id:,} positions into both tables")
    cur.close()
    conn.close()


def load_accruals(args):
    """Generate daily accruals — high volume, used in window function scenarios."""
    print(f"[4/5] Generating accruals...")
    conn = connect(args)
    cur = conn.cursor()

    start = datetime.strptime(args.start_date, '%Y-%m-%d').date()
    end = datetime.strptime(args.end_date, '%Y-%m-%d').date()

    insert_sql_unp = """
        INSERT INTO accruals_unp
        (accrual_id, account_id, security_id, accrual_date,
         accrual_type, accrual_amount, currency_code, posted_flag)
        VALUES (:1,:2,:3,:4,:5,:6,:7,:8)
    """
    insert_sql_p = """
        INSERT INTO accruals_p
        (accrual_id, account_id, security_id, accrual_date,
         accrual_type, accrual_amount, currency_code, posted_flag)
        VALUES (:1,:2,:3,:4,:5,:6,:7,:8)
    """

    target_count = max(args.rows // 2, 500_000)
    batch = []
    for acc_id in range(1, target_count + 1):
        acc_dt = date_range(start, end)
        batch.append((
            acc_id,
            random.randint(1, args.accounts),
            random.randint(1, args.securities),
            acc_dt,
            random.choice(ACCRUAL_TYPES),
            round(random.uniform(0.01, 5000), 4),
            random.choice(CURRENCIES),
            random.choice(['Y', 'N']),
        ))
        if len(batch) >= args.batch_size:
            cur.executemany(insert_sql_unp, batch)
            cur.executemany(insert_sql_p, batch)
            conn.commit()
            batch = []

    if batch:
        cur.executemany(insert_sql_unp, batch)
        cur.executemany(insert_sql_p, batch)
        conn.commit()

    print(f"   ✓ Loaded {target_count:,} accruals into both tables")
    cur.close()
    conn.close()


def gather_stats_partitioned_only(args):
    """
    Critical: gather stats ONLY on partitioned tables. The unpartitioned
    tables are left with stale/missing stats to simulate the worst-case
    optimizer behavior in real environments.
    """
    print(f"[5/5] Gathering stats (partitioned tables ONLY — by design)...")
    conn = connect(args)
    cur = conn.cursor()

    for table in ['transactions_fact_p', 'positions_history_p', 'accruals_p']:
        cur.execute(f"""
            BEGIN
              DBMS_STATS.GATHER_TABLE_STATS(
                ownname => 'DBT_POC',
                tabname => '{table.upper()}',
                estimate_percent => DBMS_STATS.AUTO_SAMPLE_SIZE,
                method_opt => 'FOR ALL COLUMNS SIZE AUTO',
                cascade => TRUE,
                degree => 4
              );
            END;
        """)
        print(f"   ✓ Stats gathered: {table}")

    # Reference data
    refdata_conn = connect(args, user=args.refdata_user)
    refdata_cur = refdata_conn.cursor()
    for table in ['security_master', 'account_master']:
        refdata_cur.execute(f"""
            BEGIN
              DBMS_STATS.GATHER_TABLE_STATS(
                ownname => 'DBT_POC_REFDATA',
                tabname => '{table.upper()}',
                cascade => TRUE
              );
            END;
        """)

    refdata_cur.close()
    refdata_conn.close()
    cur.close()
    conn.close()
    print("   ✓ Worst-case tables intentionally left without stats")


def main():
    args = parse_args()
    print(f"\n{'='*70}")
    print(f"  Generating dbt Oracle Performance POC sample data")
    print(f"  Target rows: {args.rows:,}")
    print(f"  Date range: {args.start_date} → {args.end_date}")
    print(f"{'='*70}\n")

    load_reference_data(args)
    load_transactions(args)
    load_positions(args)
    load_accruals(args)
    gather_stats_partitioned_only(args)

    print(f"\n{'='*70}")
    print("  ✓ Sample data load complete")
    print(f"{'='*70}\n")
    print("Next: dbt deps && dbt seed && bash scripts/02_run_benchmarks.sh\n")


if __name__ == '__main__':
    sys.exit(main())
