#!/usr/bin/env bash
# Runner hook after every job (ACTIONS_RUNNER_HOOK_JOB_COMPLETED): keeps the
# CI from filling the host disk (all volumes live on the host's root fs).
# Normal: drops this runner's dind images/containers/networks unused for a
# day and caps its build cache. Low disk (< CI_MIN_FREE_GB, default 15 GB):
# everything in dind, the Gradle build cache and Go build cache.
set -uo pipefail
min_free_gb="${CI_MIN_FREE_GB:-15}"
free_gb() { df -P -BG /runner/_work | awk 'NR==2 {gsub("G","",$4); print $4}'; }
docker system prune -af --filter until=24h >/dev/null 2>&1 || true
docker builder prune -af --keep-storage 3gb >/dev/null 2>&1 || true
if (( $(free_gb) < min_free_gb )); then
  echo "CI cleanup: $(free_gb) GB free < ${min_free_gb} GB, pruning caches"
  docker system prune -af --volumes >/dev/null 2>&1 || true
  docker builder prune -af >/dev/null 2>&1 || true
  rm -rf "$HOME/.gradle/caches/build-cache-1" "$HOME/.gradle/caches/transforms-"* 2>/dev/null || true
  rm -rf "$HOME/.cache/go-build" 2>/dev/null || true
  echo "CI cleanup: $(free_gb) GB free"
fi
exit 0
