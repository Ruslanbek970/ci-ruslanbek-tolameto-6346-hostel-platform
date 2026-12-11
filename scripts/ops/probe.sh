#!/usr/bin/env bash
# Continuous availability probe through the ALB: one request every 0.5 s, prints failures and a summary.
#   scripts/ops/probe.sh [seconds] [path]   (Ctrl-C stops early)
source "$(dirname "$0")/lib.sh"
DUR=${1:-120}; PATH_=${2:-/api/items?limit=1}
URL=$(alb_url)
ok=0; fail=0; first_fail=""; last_fail=""
end=$(( $(date +%s) + DUR ))
trap 'break' INT
while [ "$(date +%s)" -lt "$end" ]; do
  code=$(curl -sk -o /dev/null -m 3 -w '%{http_code}' "${URL}${PATH_}" || echo 000)
  if [ "$code" = 200 ]; then ok=$((ok+1)); else
    fail=$((fail+1)); last_fail=$(ts); [ -z "$first_fail" ] && first_fail=$last_fail
    echo "$(ts) HTTP $code"
  fi
  sleep 0.5
done
echo "probe ${URL}${PATH_}: ok=${ok} failed=${fail} first_fail=${first_fail:-none} last_fail=${last_fail:-none}"
