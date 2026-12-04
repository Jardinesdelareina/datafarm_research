#!/usr/bin/env bash
set -euo pipefail

DURATION="${1:-60}"
PSQL_URL="${PSQL_URL:-postgresql://postgres:postgres@localhost:6432/exchange}"

echo "Load for ${DURATION}s against ${PSQL_URL}"

end=$(( $(date +%s) + DURATION ))
i=0
while [ "$(date +%s)" -lt "$end" ]; do
  i=$((i+1))
  psql "$PSQL_URL" -q -c "
    call expr.create_user(100);
    call extr.pr_generate_orders(1000);
  " >/dev/null
done

echo "Done: ${i} iterations"