#!/usr/bin/env bash
# Spiky load test (variant traffic_pattern = spiky): 3 bursts of 90 s at high concurrency with
# 90 s quiet gaps, using `hey`. Watch HPA replicas and node CPU on the dashboard while it runs.
source "$(dirname "$0")/lib.sh"
URL=$(alb_url)
HEY=/tmp/hey
[ -x $HEY ] || { curl -fsSL https://hey-release.s3.us-east-2.amazonaws.com/hey_linux_amd64 -o $HEY && chmod +x $HEY; }
watch_hpa() { while :; do echo "$(ts) $(kube '-n hostel get hpa campus-app --no-headers' 2>/dev/null)"; sleep 20; done; }
watch_hpa > /tmp/hpa-watch.log 2>&1 &
W=$!
for burst in 1 2 3; do
  echo "$(ts) burst ${burst}: 90 s, 120 concurrent clients"
  $HEY -z 90s -c 120 -disable-keepalive "${URL}/api/items?limit=20" | sed -n '/Summary/,/Requests\/sec/p;/Status code/,$p'
  echo "$(ts) quiet 90 s"; sleep 90
done
sleep 150 # scale-in (stabilization window 120 s)
kill $W
cat /tmp/hpa-watch.log
