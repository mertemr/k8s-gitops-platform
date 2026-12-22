#!/usr/bin/env bash
# Publishes a directory, uncommitted changes included, to the Git server in the cluster and
# asks Argo CD to look. Usage: scripts/sync.sh [directory] (default: this repository).
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/lib.sh"
src=$(cd "${1:-$root}" && pwd)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# A throwaway repository: the real one's index, branches and history stay untouched.
export GIT_DIR="$tmp/repo" GIT_WORK_TREE="$src"
git init --quiet --initial-branch=main
git -C "$src" add --all
git -c user.name=sync -c user.email=sync@localhost -c commit.gpgsign=false \
  commit --quiet --message "Snapshot of the working tree"
git bundle create --quiet "$tmp/bundle" main

kubectl -n git-server exec -i deploy/git-server -- sh -c \
  'cat >/tmp/bundle && git --git-dir=/srv/git/platform.git fetch --quiet /tmp/bundle +main:main' <"$tmp/bundle"
echo "published $(git rev-parse --short main)"

if kubectl -n argocd get application root >/dev/null 2>&1; then
  kubectl -n argocd annotate application --all --overwrite argocd.argoproj.io/refresh=normal >/dev/null
fi
