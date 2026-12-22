#!/usr/bin/env bash
# Prints every manifest the platform deploys, rendered, for validation.
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"
cd "$root"

helm template gitops gitops
version() { sed -nE "s/^  $1: //p" gitops/values.yaml; }
component() { # name repository chart version
  echo ---
  helm template "$1" "$3" --repo "$2" --version "$4" --namespace "$1" \
    --kube-version "${KUBECTL_VERSION#v}" --values "gitops/components/$1.yaml"
}
component argo-rollouts https://argoproj.github.io/argo-helm argo-rollouts "$(version argoRollouts)"
component monitoring https://prometheus-community.github.io/helm-charts kube-prometheus-stack "$(version kubePrometheusStack)"
component traefik https://traefik.github.io/charts traefik "$(version traefik)"
for env in dev prod; do
  echo ---
  helm template example-app charts/example-app --namespace "$env" --values "envs/$env/example-app.yaml"
done
for file in policies/*.yaml bootstrap/git-server.yaml bootstrap/root.yaml; do
  echo ---
  cat "$file"
done
