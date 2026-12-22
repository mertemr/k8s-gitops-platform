# Sourced by the other scripts. Uses the pinned tools and a kubeconfig inside the
# repository, so nothing here can touch another cluster.
# shellcheck shell=bash
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export PATH="$root/.bin:$PATH"
export KUBECONFIG="$root/.kube/config"
cluster=gitops-platform
export cluster
# shellcheck source=versions.env
source "$root/versions.env"
prometheus() { # query
  kubectl -n monitoring exec statefulset/prometheus-monitoring-prometheus -c prometheus -- \
    promtool query instant http://localhost:9090 "$1" 2>/dev/null
}
log() { printf '\033[1m==> %s\033[0m\n' "$*"; }
