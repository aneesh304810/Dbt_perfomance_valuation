# How to Demo This POC to the CTO

A 30-minute live walkthrough script. Three acts.
Total prep time before the demo: ~3 hours (one-time).

---

## Pre-Demo Checklist (do this the day before)

- [ ] Oracle Free 23c container is up and reachable
- [ ] Sample data is loaded (`scripts/01_generate_sample_data.py --rows 2000000`)
- [ ] One full `bash scripts/02_run_benchmarks.sh` has been run successfully
- [ ] `benchmark_summary` view shows all 6 scenarios with `parity_check = 'PASS'`
- [ ] You have two terminal windows open:
  - Window A: project directory, ready to run dbt commands
  - Window B: SQL*Plus or SQL Developer connected as `dbt_poc`
- [ ] You have `docs/scenario_explanations.md` open in a third window for reference

---

## Act 1 — Set the Stage (5 minutes)

### 1.1 Show the data volume
In Window B:
```sql
SELECT COUNT(*) FROM dbt_poc.transactions_fact_p;     -- ~2,000,000
SELECT COUNT(*) FROM dbt_poc.positions_history_p;     -- ~600,000
SELECT COUNT(*) FROM dbt_poc.accruals_p;              -- ~1,000,000
```

**Say:** "This is roughly the SWP migration data volume per day. 2M
transactions, 600K position snapshots, 1M accruals. We're testing on the
same hardware tier we're sizing for production."

### 1.2 Show the parity guarantee
In Window B:
```sql
SELECT scenario_num, worst_case_rows, optimized_rows, parity_check
FROM dbt_poc.benchmark_summary;
```

**Say:** "Every worst-case model and every optimized model produce the
exact same row count. This isn't a comparison of different logic — it's
the same business output, two different ways of getting there."

---

## Act 2 — Live Demonstration (15 minutes)

Pick **one or two** scenarios for live demo. The strongest one is
**Scenario 4** (cross-schema bad stats) because it's the most visceral.

### 2.1 Run Scenario 4 — Worst Case (LIVE)
In Window A:
```bash
dbt run --select wc_04_cross_schema_bad_stats \
        --vars "{benchmark_run_id: 'live_demo'}"
```

While it's running, switch to Window B and show the plan:
```sql
EXPLAIN PLAN FOR
SELECT t.transaction_id, am.account_name, sm.sector
FROM dbt_poc.transactions_fact_unp t,
     dbt_poc_refdata.security_master sm,
     dbt_poc_refdata.account_master am
WHERE t.security_id = sm.security_id
  AND t.account_id = am.account_id
  AND TRUNC(t.trade_date) >= TRUNC(SYSDATE) - 365;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +PARTITION'));
```

**Point out in the plan:**
- `TABLE ACCESS FULL` on transactions_fact_unp
- `NESTED LOOPS` instead of `HASH JOIN`
- No `PARTITION RANGE ITERATOR`
- High `Cost` value

**Say:** "This is what happens when stats are stale. The optimizer thinks
this query will return a few hundred rows, so it picks nested loops. In
reality it returns 2 million rows — and we now do 2 million nested loop
iterations."

### 2.2 Cancel the worst-case run, run the optimized
```bash
# Ctrl+C the dbt run after a couple of minutes — point's been made
dbt run --select opt_04_cross_schema_with_hints \
        --vars "{benchmark_run_id: 'live_demo'}"
```

In Window B, show the new plan:
```sql
EXPLAIN PLAN FOR
SELECT /*+ PARALLEL(4) LEADING(t am sm) USE_HASH(am sm) */
       t.transaction_id, am.account_name, sm.sector
FROM dbt_poc.transactions_fact_p t
INNER JOIN dbt_poc_refdata.account_master am ON t.account_id = am.account_id
INNER JOIN dbt_poc_refdata.security_master sm ON t.security_id = sm.security_id
WHERE t.trade_date >= ADD_MONTHS(SYSDATE, -12);

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +PARTITION +PARALLEL'));
```

**Point out:**
- `HASH JOIN` instead of `NESTED LOOPS`
- `PARTITION RANGE ITERATOR` with bounded `Pstart` / `Pstop`
- `PX COORDINATOR` showing parallel execution
- Cost dropped by 10–100x

---

## Act 3 — Show the Numbers (10 minutes)

### 3.1 Pull the benchmark summary
In Window B:
```sql
SELECT * FROM dbt_poc.benchmark_summary ORDER BY scenario_num;
```

The expected output looks roughly like:

| Scenario | Worst (min) | Optimized (min) | Speedup |
|---|---:|---:|---:|
| 01 | ~52 | ~5 | 10x |
| 02 | ~28 | ~3 | 9x |
| 03 | ~44 | ~9 | 5x |
| 04 | ~130 | ~11 | 12x |
| 05 | ~95 | ~8 | 12x |
| 06 | ~38 | ~4 | 9x |

### 3.2 The closing argument

**Say (verbatim):**
> Six scenarios. Same data. Same Oracle instance. Same hardware. Six speedups
> ranging from 5x to 12x. The total daily compute saving is about 6 hours.
> Every one of these speedups was achieved by configuration changes:
> partitioning, indexing, materialization choice, statistics maintenance,
> optimizer hints. Zero infrastructure additions.
>
> This is the message I want us to land before we have the infrastructure
> sizing conversation: **the worst-case isn't an Oracle problem, it's a
> governance problem.** Once we have the governance in place, we'll have
> a clean baseline to size against.

### 3.3 Hand them the artifacts
- The benchmark CSV: `benchmark_results.csv`
- The narrative doc: `docs/scenario_explanations.md`
- The full repo as a tarball or via internal Git

---

## Q&A Anticipation

**Q: Why is the worst case "worst case"? Is this really realistic?**  
A: Every anti-pattern in this POC is something I've seen in production
during the AddVantage migration discovery phase. Cross-schema joins with
stale stats happen any time a new table is loaded. Full refresh happens
anytime a developer needs to fix a model. The "worst case" is the case
that happens by default, not the case that requires effort.

**Q: Won't 23c help us avoid all this?**  
A: 23c improves the optimizer and adds some new partitioning options but
doesn't change the fundamentals. None of the worst-case scenarios in
this POC would run materially faster on 23c without the configuration fixes.
It's a configuration problem, not a version problem.

**Q: What about Snowflake / Databricks?**  
A: Different cost model, but the underlying patterns still matter. Bad
materialization choices and missing partitioning are still expensive there
— they just bill it as credits instead of CPU minutes. Governance discipline
travels.

**Q: How long would it take to apply these fixes to the SWP migration?**  
A: 4-6 weeks for the catalog of all current models, materialization audit,
partition strategy, and stats refresh runbook. Then ongoing code review
discipline.
