#!/usr/bin/env bash
# init_git_repo.sh — one-shot script to turn this into a Git repo
# Usage:
#   bash init_git_repo.sh "https://github.bbh.com/your-team/dbt-oracle-perf-poc.git"

set -e

REMOTE_URL="${1:-}"

git init
git add .
git commit -m "Initial commit: dbt Oracle performance POC

- 6 worst-case scenarios with deliberate Oracle anti-patterns
- 6 optimized counterparts producing identical output
- Full benchmark orchestration and timing capture
- CTO-ready documentation and demo script"

if [[ -n "$REMOTE_URL" ]]; then
    git branch -M main
    git remote add origin "$REMOTE_URL"
    echo ""
    echo "Remote set. To push:"
    echo "  git push -u origin main"
fi

echo ""
echo "✓ Git repo initialized"
echo "  Branch: $(git branch --show-current)"
echo "  Files:  $(git ls-files | wc -l)"
