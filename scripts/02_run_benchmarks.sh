#!/usr/bin/env bash
# ============================================================================
# 02_run_benchmarks.sh
#
# Orchestrates the full POC benchmark suite. Runs each worst-case scenario,
# then its optimized counterpart, captures timings into the benchmark_timings
# table via dbt post-hooks, and produces a final report.
#
# Usage:
#   bash scripts/02_run_benchmarks.sh           # run all 6 scenarios
#   bash scripts/02_run_benchmarks.sh 04        # run only scenario 4
#   bash scripts/02_run_benchmarks.sh --skip-worst   # skip worst-case (fast demo)
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m'

RUN_ID="run_$(date +%Y%m%d_%H%M%S)"
SCENARIOS=("01" "02" "03" "04" "05" "06")
SKIP_WORST=false
ONLY_SCENARIO=""

# Parse args
while [[ $# -gt 0 ]]; do
    case "$1" in
        --skip-worst) SKIP_WORST=true; shift ;;
        --run-id)     RUN_ID="$2"; shift 2 ;;
        0[1-6])       ONLY_SCENARIO="$1"; shift ;;
        *)            echo "Unknown arg: $1"; exit 1 ;;
    esac
done

if [[ -n "$ONLY_SCENARIO" ]]; then
    SCENARIOS=("$ONLY_SCENARIO")
fi

print_header() {
    echo -e "\n${BOLD}${BLUE}================================================================${NC}"
    echo -e "${BOLD}${BLUE}  $1${NC}"
    echo -e "${BOLD}${BLUE}================================================================${NC}\n"
}

run_scenario() {
    local scenario_num=$1
    local category=$2     # worst_case or optimized
    local prefix
    if [[ "$category" == "worst_case" ]]; then
        prefix="wc_${scenario_num}"
    else
        prefix="opt_${scenario_num}"
    fi

    print_header "Scenario $scenario_num — $category"
    echo -e "${YELLOW}Running models matching: ${prefix}_*${NC}"

    local start_ts=$(date +%s)

    # Build the full DAG chain for scenario 03 (worst case has 6 models)
    if [[ "$scenario_num" == "03" && "$category" == "worst_case" ]]; then
        dbt run \
            --select tag:scenario_03,tag:worst_case \
            --vars "{benchmark_run_id: '${RUN_ID}'}" \
            || { echo -e "${RED}✗ Failed${NC}"; return 1; }
    else
        dbt run \
            --select "${prefix}_*" \
            --vars "{benchmark_run_id: '${RUN_ID}'}" \
            || { echo -e "${RED}✗ Failed${NC}"; return 1; }
    fi

    local end_ts=$(date +%s)
    local elapsed=$((end_ts - start_ts))
    echo -e "${GREEN}✓ Scenario $scenario_num ($category) completed in ${elapsed}s${NC}\n"
}

print_header "dbt Oracle Performance POC — Benchmark Suite"
echo -e "${BOLD}Run ID:${NC}    $RUN_ID"
echo -e "${BOLD}Scenarios:${NC} ${SCENARIOS[*]}"
echo -e "${BOLD}Started:${NC}   $(date)"

# Sanity check: dbt connection
echo -e "\n${YELLOW}Verifying dbt connection...${NC}"
dbt debug --quiet || { echo -e "${RED}dbt connection failed${NC}"; exit 1; }
echo -e "${GREEN}✓ Connected${NC}"

# Build dependencies and seeds
print_header "Preparing dbt project"
dbt deps
dbt seed --vars "{benchmark_run_id: '${RUN_ID}'}"
dbt run --select staging --vars "{benchmark_run_id: '${RUN_ID}'}"

# Run each scenario
for scenario in "${SCENARIOS[@]}"; do
    if [[ "$SKIP_WORST" == "false" ]]; then
        run_scenario "$scenario" "worst_case" || true
    fi
    run_scenario "$scenario" "optimized"
done

# Refresh benchmark summary
print_header "Generating benchmark summary"
dbt run --select benchmark_summary --vars "{benchmark_run_id: '${RUN_ID}'}"

# Pull final report via SQL
print_header "Final Report"

cat << 'EOF' > /tmp/benchmark_report.sql
SET LINESIZE 200
SET PAGESIZE 100
COLUMN scenario_num    FORMAT A8     HEADING 'Scenario'
COLUMN worst_case_min  FORMAT 999.99 HEADING 'Worst|(min)'
COLUMN optimized_min   FORMAT 999.99 HEADING 'Optimized|(min)'
COLUMN speedup_x       FORMAT 999.99 HEADING 'Speedup|(x)'
COLUMN parity_check    FORMAT A40    HEADING 'Output Parity'

PROMPT
PROMPT ============================================================================
PROMPT  BENCHMARK RESULTS
PROMPT ============================================================================

SELECT
    scenario_num,
    worst_case_min,
    optimized_min,
    speedup_x,
    parity_check
FROM dbt_poc.benchmark_summary
ORDER BY scenario_num;

PROMPT
PROMPT ============================================================================
PROMPT  AGGREGATE
PROMPT ============================================================================

SELECT
    ROUND(SUM(worst_case_seconds)/60, 2)  AS total_worst_min,
    ROUND(SUM(optimized_seconds)/60, 2)   AS total_optimized_min,
    ROUND(SUM(worst_case_seconds) / NULLIF(SUM(optimized_seconds),0), 2) AS overall_speedup
FROM dbt_poc.benchmark_timings
WHERE run_id = '__RUN_ID__';

EXIT;
EOF

sed -i.bak "s/__RUN_ID__/${RUN_ID}/" /tmp/benchmark_report.sql
sqlplus -s dbt_poc/PocPassword1@localhost:1521/FREEPDB1 @/tmp/benchmark_report.sql

# Export to CSV for distribution
print_header "Exporting CSV"
sqlplus -s dbt_poc/PocPassword1@localhost:1521/FREEPDB1 << EOF > benchmark_results.csv
SET HEADING ON
SET FEEDBACK OFF
SET PAGESIZE 0
SET LINESIZE 500
SET MARKUP CSV ON DELIMITER ',' QUOTE ON

SELECT scenario_num, worst_case_model, optimized_model,
       worst_case_min, optimized_min, speedup_x, parity_check
FROM dbt_poc.benchmark_summary
ORDER BY scenario_num;

EXIT;
EOF

echo -e "${GREEN}✓ Results saved to benchmark_results.csv${NC}"
echo -e "${BOLD}Run ID for this benchmark: ${RUN_ID}${NC}\n"
