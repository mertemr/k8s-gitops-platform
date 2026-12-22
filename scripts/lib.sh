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
log() { printf '\033[1m==> %s\033[0m\n' "$*"; }
