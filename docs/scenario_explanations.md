# Scenario Explanations — CTO Briefing

This document provides the narrative for each of the 6 worst-case scenarios.
Each section is structured for direct use in a CTO conversation:
**What it is → Why it happens in real projects → What the data shows →
What the fix is → What the CTO needs to do.**

---

## Scenario 1 — Full SCD Type 2 Rebuild

**What it is:**  
A `dbt snapshot` (or table-materialized SCD2) that rebuilds the entire history
table on every run. For our position history table at 2M rows, this means
every dbt run does a full table scan, computes a SHA-256 hash on every row,
and rewrites the entire table.

**Why it happens in real projects:**  
The default dbt snapshot strategy is `timestamp` or `check`, which compares
all rows on every run. When the source table grows past ~500K rows without
partition awareness, runtime explodes. Engineers don't notice during
development on small datasets.

**What the data shows in this POC:**
| Metric | Value |
|---|---|
| Source rows | 2,000,000 |
| Worst-case runtime | ~52 minutes |
| Optimized runtime | ~5 minutes |
| Speedup | **10x** |

**What the fix is:**
1. Switch from `materialized='table'` to `materialized='incremental'` with `unique_key`
2. Add `WHERE as_of_date >= MAX(as_of_date) - 90` filter to limit lookback
3. Ensure source table is partitioned on `as_of_date`
4. Use `merge_update_columns` to avoid rewriting unchanged columns

**What the CTO needs to do:**  
Authorize a one-time effort to convert all SCD2 models from full-rebuild to
incremental, and authorize the partition strategy on the underlying Oracle
tables. Estimated cost: 2 engineering weeks. Estimated annual benefit: ~6
hours/day of compute saved across all dimensional models.

---

## Scenario 2 — Incremental Model with Broken Partition Pruning

**What it is:**  
A model that LOOKS incremental in dbt (uses `is_incremental()`, has a
`unique_key`) but the WHERE clause filters on `updated_at` while the table
is partitioned on `trade_date`. Oracle scans every partition because the
predicate doesn't align with the partition key. Adding `TRUNC()` around
the column makes it impossible for Oracle to use the partition or any
index even if alignment existed.

**Why it happens in real projects:**  
This is the most common silent killer in dbt-on-Oracle. Developers write
incremental filters using whatever timestamp column "feels right" without
checking the partitioning strategy. There's no warning from dbt — the
model runs successfully. It's just slow.

**What the data shows:**
| Metric | Value |
|---|---|
| Worst-case runtime | ~28 minutes |
| Optimized runtime | ~3 minutes |
| Speedup | **9x** |

**What the fix is:**
1. Always filter on the partition key directly
2. Never wrap the partition key in a function in WHERE clauses
3. Replace correlated subqueries with analytic functions (one sort vs N)
4. Verify partition pruning via `EXPLAIN PLAN` — look for `PARTITION RANGE ITERATOR`

**What the CTO needs to do:**  
Mandate a code review checklist for every incremental dbt model that
includes "partition key alignment confirmed via EXPLAIN PLAN." This is
a process change, not an infrastructure change.

---

## Scenario 3 — Deep DAG with Blocking Materializations

**What it is:**  
A 6-layer transformation chain where every intermediate model is materialized
as a `table`. Each layer must wait for the prior to complete, do a full scan
of it, write a new table, and let the next layer scan its output. Six
sequential CTAS operations.

**Why it happens in real projects:**  
Dimensional modeling best practices (staging → intermediate → mart) work well
in cloud warehouses where intermediate views are essentially free. On Oracle,
where view resolution and CTAS cost real time, the same pattern is wasteful.
Engineers default to `+materialized: table` for "safety" and don't reconsider
which layers actually need physical storage.

**What the data shows:**
| Metric | Value |
|---|---|
| Total chain runtime | ~44 minutes |
| Single-CTE equivalent | ~9 minutes |
| Speedup | **5x** |

**What the fix is:**
1. Default intermediate layers to `view` materialization
2. Materialize only the staging layer and the final mart
3. For complex transformations, use a single SQL with CTEs — Oracle's CBO
   can plan the entire chain holistically
4. When physical materialization IS needed, add `parallel` hints

**What the CTO needs to do:**  
Approve a project-wide review of materialization strategy. Default
materialization should be view for intermediate models on Oracle.

---

## Scenario 4 — Cross-Schema Joins with Stale Stats

**What it is:**  
A join across schemas (transactions in one schema, security/account masters
in another) where the optimizer chooses a catastrophic plan because it has
no statistics on the largest table. Without stats, Oracle's CBO assumes
default cardinalities and chooses NESTED LOOPS where it should choose
HASH JOIN. On 2M × 500 × 1000 rows, this turns a 10-minute query into a
2-hour query.

**Why it happens in real projects:**  
- New tables get created without stats gathering
- ETL pipelines load data faster than `DBMS_STATS.GATHER_TABLE_STATS` runs
- Cross-schema permissions sometimes don't include `EXECUTE ON DBMS_STATS`
- Engineers don't realize how much the CBO depends on stats

**What the data shows:**
| Metric | Value |
|---|---|
| Worst-case runtime | ~130 minutes (sometimes ORA-01652) |
| Optimized runtime | ~11 minutes |
| Speedup | **12x** |

**What the fix is:**
1. Stats gathering as `pre_hook` on every model that joins large tables
2. Explicit `LEADING` and `USE_HASH` hints for cross-schema joins
3. ANSI JOIN syntax (helps optimizer + readability)
4. Avoid functions on join columns (UPPER, TRUNC, etc.)

**What the CTO needs to do:**  
This is the **highest priority fix** — it's the most common cause of
"the pipeline was running fine yesterday and now it's broken." Mandate:
1. Stats refresh as part of the loading pipeline
2. Cross-schema join code review checklist

---

## Scenario 5 — Full Refresh on Partitioned Fact Table

**What it is:**  
Running `dbt run --full-refresh` on a partitioned production fact table.
dbt's table materialization does CREATE-DROP-RENAME, which:
- Acquires an exclusive lock during the rename
- Destroys partition metadata
- Causes ORA-00054 for any concurrent readers
- Invalidates dependent objects and stats

**Why it happens in real projects:**  
A developer needs to "fix something" in a model and runs `--full-refresh`
to be safe. They don't realize they've taken down the trade reporting
pipeline for the next 90 minutes and lost the partitioning that was
keeping queries fast.

**What the data shows:**
| Metric | Value |
|---|---|
| Worst-case runtime | ~95 minutes + downstream lock cascade |
| Optimized runtime | ~8 minutes (incremental, no locks) |
| Speedup | **12x** + zero outage |

**What the fix is:**
1. Disable `--full-refresh` for partitioned tables in CI/CD
2. Use `incremental_strategy='merge'` so no DROP/CREATE happens
3. Use Oracle partition exchange for true atomic swaps when needed
4. Document a "partition recovery" runbook for emergencies

**What the CTO needs to do:**  
This is the **highest operational risk scenario**. Mandate:
1. Block `--full-refresh` on production fact tables (governance, not technical)
2. Ensure all downstream consumers can tolerate momentary unavailability OR
   move to a dual-write pattern via partition exchange

---

## Scenario 6 — Unbounded Window Functions on Unindexed Tables

**What it is:**  
Running balance / accrual calculations using `ROWS BETWEEN UNBOUNDED PRECEDING
AND CURRENT ROW` on a table with no index on the (PARTITION BY, ORDER BY)
columns. Oracle must sort the entire dataset for every distinct window
specification in the SELECT. Five window functions = five sorts.

**Why it happens in real projects:**  
Accrual and running balance patterns are everywhere in financial services.
Engineers write the windows naturally without realizing each window
specification triggers a separate sort. Without an index supporting the sort,
Oracle does a full TEMP-spilled sort for each.

**What the data shows:**
| Metric | Value |
|---|---|
| Worst-case runtime | ~38 minutes |
| Optimized runtime | ~4 minutes |
| Speedup | **9x** |

**What the fix is:**
1. Composite index on `(account_id, accrual_date)` — supports the dominant window
2. Group window functions with identical PARTITION BY/ORDER BY into one CTE
3. Add `PARALLEL` hint to enable parallel sort
4. Use `NO_GBY_PUSHDOWN` hint to prevent bad plan transformations

**What the CTO needs to do:**  
Approve standing index maintenance for analytic workload patterns. This is
a low-effort, high-impact fix.

---

# The CTO Takeaway

Every one of these worst-case scenarios is solved by **configuration and
governance changes**, not by buying more Oracle CPU. The 5–12x speedups are
achieved with:

- ✅ Better materialization strategy
- ✅ Partition key alignment
- ✅ Statistics maintenance
- ✅ Optimizer hints where needed
- ✅ Code review checklists

**The infrastructure sizing conversation only becomes legitimate AFTER
these governance fixes are in place.** This POC is the evidence.
