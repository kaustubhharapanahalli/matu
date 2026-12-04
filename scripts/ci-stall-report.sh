#!/bin/sh
# CI only: if the test process is still running after a set time, print
# where every one of its threads is waiting, then stop it.
#
# Why: on the 3-core macOS runner the test run has frozen a few seconds in,
# with no failure and no output, until the job's 30-minute limit cancelled it
# (2026-12-03, twice). A cancelled job leaves no evidence. A stack sample of
# the stuck process shows what each thread is blocked on, and stopping it
# fails the job in minutes instead of half an hour.
#
# Usage: scripts/ci-stall-report.sh [seconds]   (default 600), run in the
# background before scripts/check.sh.
set -u
limit="${1:-600}"
sleep "$limit"

pids=$(pgrep -f 'swiftpm-testing-helper|xctest|MatuPackageTests' || true)
if [ -z "$pids" ]; then
  exit 0
fi

echo "::error::Tests still running after ${limit}s; sampling, then stopping them."
for pid in $pids; do
  echo "==> process $pid: $(ps -o command= -p "$pid" | cut -c1-200)"
  # 3 seconds is enough for a process that is not moving.
  sample "$pid" 3 -mayDie 2>&1 || echo "sample failed for $pid"
done
for pid in $pids; do kill -TERM "$pid" 2>/dev/null || true; done
