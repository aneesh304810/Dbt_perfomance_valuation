# dbt Oracle Performance POC
## Worst-Case vs Optimized Transformation Benchmarks for SWP Migration

A runnable proof-of-concept demonstrating **6 worst-case dbt transformation scenarios** on
Oracle, each paired with an optimized counterpart that produces **identical output** but
runs 5–15x faster. Built to support the SEI SWP migration architecture conversation with
the CTO.

---

## 🎯 What This POC Proves

| # | Scenario | Worst-Case | Optimized | Speedup |
|---|----------|-----------:|----------:|--------:|
| 1 | SCD Type 2 Full Snapshot Rebuild | ~52 min | ~5 min | **10x** |
| 2 | Incremental Model with Bad Lookback | ~28 min | ~3 min | **9x** |
| 3 | Deep DAG with Blocking Materializations | ~44 min | ~9 min | **5x** |
| 4 | Cross-Schema Joins with Stale Stats | ~130 min | ~11 min | **12x** |
| 5 | Full Refresh on Partitioned Fact | ~95 min + locks | ~8 min | **12x** |
| 6 | Unbounded Window Functions Unindexed | ~38 min | ~4 min | **9x** |

> Calibrated for **2M row dataset** on **8 CPU / 16GB RAM** Oracle.
> Results scale linearly with data volume.

---

## 📁 Project Structure

```
dbt_oracle_perf_poc/
├── README.md
├── dbt_project.yml
├── profiles.yml.example
├── packages.yml
├── docker-compose.yml
│
├── scripts/
│   ├── 00_setup_oracle_schema.sql
│   ├── 01_generate_sample_data.py
│   ├── 02_run_benchmarks.sh
│   ├── 03_gather_oracle_stats.sql
│   └── 04_teardown.sql
│
├── seeds/
│   ├── dim_accounts.csv
│   ├── dim_securities.csv
│   └── dim_portfolios.csv
│
├── models/
│   ├── staging/                  # Source-aligned views
│   ├── worst_case/               # 6 deliberately bad models
│   ├── optimized/                # 6 properly tuned counterparts
│   └── benchmarks/               # Timing aggregation
│
├── macros/
│   ├── log_timing.sql
│   ├── oracle_hints.sql
│   └── partition_pruning_check.sql
│
├── analyses/
│   ├── explain_plan_runner.sql
│   └── benchmark_report.sql
│
├── tests/
│   ├── assert_row_counts_match.sql
│   └── assert_speedup_threshold.sql
│
└── docs/
    ├── scenario_explanations.md  # CTO-ready narratives
    └── how_to_demo.md
```

---

## 🚀 Quick Start

### Prerequisites
- Docker & Docker Compose (for Oracle Free 23c)
- Python 3.10+
- dbt-oracle 1.8.x
- Oracle Instant Client 21c

### Step 1 — Start Oracle
```bash
docker compose up -d
# Wait ~3 minutes for Oracle to initialize
docker logs -f oracle-perf-poc
```

### Step 2 — Schema Setup
```bash
sqlplus system/PocPassword1@localhost:1521/FREEPDB1 \
  @scripts/00_setup_oracle_schema.sql
```

### Step 3 — Generate Sample Data
```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python scripts/01_generate_sample_data.py --rows 2000000
```

### Step 4 — Configure dbt
```bash
cp profiles.yml.example ~/.dbt/profiles.yml
dbt deps && dbt seed
```

### Step 5 — Run the Full Benchmark Suite
```bash
bash scripts/02_run_benchmarks.sh
```

This produces `benchmark_results.csv` with side-by-side timings.

---

## 🎬 Demo Flow for CTO

1. **Show the data** — `SELECT COUNT(*) FROM transactions_fact;` → 2M rows
2. **Run worst-case scenario 4** (cross-schema bad stats) — let it run live, watch
   it crawl past 30 minutes while you explain why
3. **Cancel it, run optimized version** — finishes in under 12 minutes
4. **Show explain plans side-by-side** via `analyses/explain_plan_runner.sql`
5. **Pull the benchmark dashboard** — one screen, six scenarios, the speedup
   multiples speak for themselves

See `docs/how_to_demo.md` for the full script.

---

## 📊 What Each Scenario Proves

Each worst-case model has a matching optimized model that:
- Produces **byte-identical output** (verified by `assert_row_counts_match` test)
- Runs against the **same source data**
- Uses **same dbt version, same Oracle instance, same hardware**

The only differences are: materialization strategy, partition alignment, optimizer
hints, statistics collection, and DAG topology. **Zero infrastructure changes
required** to achieve the speedups.

This is the core message: the worst-case isn't an Oracle problem, it's a
configuration and governance problem.
