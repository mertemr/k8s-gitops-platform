#!/usr/bin/env bash
# Waits until every Argo CD application is synced and healthy, and Prometheus is reading
# Traefik's metrics. The second part takes up to a minute longer, and until then a canary
# cannot be judged.
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"
expected="argo-rollouts example-app-dev example-app-prod monitoring policies root traefik"
deadline=$((SECONDS + ${TIMEOUT:-600}))
while :; do
  ready=$(kubectl -n argocd get applications -o json 2>/dev/null | jq -r \
    '[.items[] | select(.status.sync.status == "Synced" and .status.health.status == "Healthy") | .metadata.name] | sort | join(" ")')
  [[ "$ready" == "$expected" ]] && break
  if ((SECONDS > deadline)); then
    echo "timed out" >&2
    kubectl -n argocd get applications >&2
    exit 1
  fi
  sleep 3
done
log "waiting for Traefik's metrics"
until [[ "$(prometheus 'up{job="traefik-metrics"}')" == *'=> 1 '* ]]; do
  ((SECONDS < deadline)) || { echo "timed out" >&2; exit 1; }
  sleep 3
done
echo "ready after ${SECONDS}s"
kubectl -n argocd get applications
