#!/usr/bin/env bash
# Creates the kind cluster, installs Argo CD and hands the rest over to it.
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"
cd "$root"

repo_url=${REPO_URL:-git://git-server.git-server.svc/platform.git}
revision=${REVISION:-main}

mkdir -p .kube
clusters=$(kind get clusters 2>/dev/null)
if ! grep -qx "$cluster" <<<"$clusters"; then
  log "creating the kind cluster"
  kind create cluster --config cluster/kind.yaml --image "$KIND_NODE_IMAGE" --wait 120s
fi

log "building and loading the example images"
for version in 0.1.0 0.2.0; do
  docker build --quiet --provenance=false --build-arg "VERSION=$version" -t "example-app:$version" app
done
kind load docker-image --name "$cluster" example-app:0.1.0 example-app:0.2.0

log "installing Argo CD"
helm upgrade --install argocd argo-cd --repo https://argoproj.github.io/argo-helm \
  --version "$ARGOCD_CHART_VERSION" --namespace argocd --create-namespace \
  --values bootstrap/argocd-values.yaml --wait --timeout 5m >/dev/null

if [[ "$repo_url" == git://git-server.* ]]; then
  kubectl apply -f bootstrap/git-server.yaml >/dev/null
  kubectl -n git-server rollout status deploy/git-server --timeout 120s
  scripts/sync.sh
fi

# Created here because the chart would generate a new password, and restart Grafana, on every sync.
kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f - >/dev/null
if ! kubectl -n monitoring get secret grafana-admin >/dev/null 2>&1; then
  kubectl -n monitoring create secret generic grafana-admin \
    --from-literal=admin-user=admin --from-literal=admin-password="$(openssl rand -hex 16)" >/dev/null
fi

log "applying the root application"
sed -e "s|__REPO_URL__|$repo_url|" -e "s|__REVISION__|$revision|" bootstrap/root.yaml | kubectl apply -f -
