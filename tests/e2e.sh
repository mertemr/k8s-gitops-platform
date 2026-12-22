#!/usr/bin/env bash
# Proves the platform's promises on the running cluster. Releases are made the way a person
# makes them, by changing files under envs/, but in a copy: the working tree is not edited.
# The copy and the traffic logs stay in the system's temporary directory for inspection.
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "$0")/../scripts/lib.sh"

run=$(mktemp -d)
work="$run/repo"
mkdir "$work"
traffic_pids=()

# shellcheck disable=SC2329 # called by the trap
finish() {
  ((${#traffic_pids[@]} == 0)) || kill "${traffic_pids[@]}" 2>/dev/null || true
  reset_to "$root" || true
  echo "logs: $run"
}
trap finish EXIT

git -C "$root" ls-files -z --cached --others --exclude-standard |
  tar -C "$root" --null --files-from=- -cf - | tar -C "$work" -xf -

pass() { printf '  \033[32mok\033[0m   %s\n' "$*"; }
fail() {
  printf '  \033[31mFAIL\033[0m %s\n' "$*" >&2
  kubectl -n argocd get applications >&2 || true
  kubectl get rollouts -A >&2 || true
  kubectl get analysisruns -A -o json | jq -c '.items[] | [.metadata.namespace, .status.phase,
    .status.message, (.status.metricResults[]?.measurements[]? | [.value, .phase, .message])]' >&2 || true
  exit 1
}

get() { curl -fsS -m 5 -H "Host: example-app.$1.localhost" http://127.0.0.1:18090/; }
rollout() { kubectl -n "$1" get rollout example-app -o "jsonpath={$2}"; }

until_true() { # seconds description command...
  local deadline=$((SECONDS + $1)) what=$2
  shift 2
  until "$@" >/dev/null 2>&1; do
    ((SECONDS < deadline)) || fail "timed out: $what"
    sleep 2
  done
  pass "$what"
}

set_value() { # env key value
  local file="$work/envs/$1/example-app.yaml" content
  content=$(sed -E "s/^( *)$2: .*/\1$2: $3/" "$file")
  printf '%s\n' "$content" >"$file"
}

traffic() { # env log: about 15 requests a second, one line each: body and status
  while :; do
    printf '%s\n' "$(curl -s -m 5 -w ' %{http_code}' -H "Host: example-app.$1.localhost" \
      http://127.0.0.1:18090/ | tr -d '\n')" >>"$2"
    sleep 0.05
  done
}

released() { # env version
  [[ "$(rollout "$1" .status.phase)" == Healthy ]] &&
    [[ "$(rollout "$1" '.spec.template.spec.containers[0].image')" == "example-app:$2" ]] &&
    [[ "$(get "$1" | jq -r .version)" == "$2" ]]
}
waits_at_gate() {
  [[ "$(rollout "$1" .status.currentStepIndex)" == 6 ]] &&
    [[ "$(rollout "$1" '.status.pauseConditions[0].reason')" == CanaryPauseStep ]]
}
aborted() { [[ "$(rollout "$1" .status.abort)" == true ]]; }

synced_to() { # revision
  local revisions
  revisions=$(kubectl -n argocd get applications example-app-dev example-app-prod \
    -o 'jsonpath={.items[*].status.sync.revision}')
  [[ "$revisions" == "$1"*" $1"* ]]
}
# Deploys a directory from scratch: without a previous version there is no canary to wait for.
reset_to() {
  local revision
  revision=$("$root/scripts/sync.sh" "$1" | sed 's/published //')
  until_true 90 "Argo CD sees $revision" synced_to "$revision"
  for env in dev prod; do kubectl -n "$env" delete rollout example-app --wait >/dev/null; done
}

log "starting point"
reset_to "$work"
until_true 300 "dev serves 0.1.0" released dev 0.1.0
until_true 300 "prod serves 0.1.0" released prod 0.1.0

# The scenarios below touch different objects, so they run at the same time.

policies() {
  local secure limits out
  secure='"securityContext":{"runAsNonRoot":true,"runAsUser":65532,"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"seccompProfile":{"type":"RuntimeDefault"}}'
  limits='"resources":{"requests":{"cpu":"1m","memory":"8Mi"},"limits":{"memory":"16Mi"}}'
  denied "an image tagged latest" "tag other than latest" example-app:latest "$secure,$limits"
  denied "an image without a tag" "tag other than latest" localhost:5000/example-app "$secure,$limits"
  denied "a container without limits" "memory limit" example-app:0.1.0 "$secure"
  denied "a container that may run as root" "PodSecurity" example-app:0.1.0 "$limits"
  try_pod example-app:0.1.0 "$secure,$limits" >/dev/null || fail "a compliant pod was denied"
  pass "a compliant pod is admitted"
  debug_container example-app:0.1.0 >/dev/null || fail "a compliant debug container was denied"
  if out=$(debug_container example-app:latest); then fail "a debug container tagged latest was admitted"; fi
  [[ "$out" == *"tag other than latest"* ]] || fail "a debug container was denied for another reason: $out"
  pass "a debug container tagged latest is denied"
  connects traefik.traefik || fail "the network probe cannot reach Traefik"
  if connects example-app.dev; then fail "another namespace reached the app directly"; fi
  pass "only Traefik can reach the app"
  reads_git argocd-repo-server || fail "Argo CD's repo server cannot reach the Git server"
  if reads_git argocd-server; then fail "another pod reached the Git server"; fi
  pass "only Argo CD's repo server can reach the Git server"
}
debug_container() { # image
  local pod
  pod=$(kubectl -n prod get pods -l app.kubernetes.io/name=example-app -o 'jsonpath={.items[0].metadata.name}')
  kubectl -n prod patch pod "$pod" --subresource ephemeralcontainers --dry-run=server \
    -p "{\"spec\":{\"ephemeralContainers\":[{\"name\":\"debug\",\"image\":\"$1\",$secure}]}}" 2>&1
}
reads_git() { # deployment
  kubectl -n argocd exec "deploy/$1" -- timeout 4 bash -c '</dev/tcp/git-server.git-server/9418' 2>/dev/null
}
try_pod() { # image fields
  kubectl -n dev run probe --dry-run=server --restart=Never --image="$1" \
    --overrides="{\"spec\":{\"containers\":[{\"name\":\"probe\",\"image\":\"$1\",$2}]}}" 2>&1
}
denied() { # description expected-message image fields
  local out
  if out=$(try_pod "$3" "$4"); then fail "$1 was admitted"; fi
  [[ "$out" == *"$2"* ]] || fail "$1 was denied for another reason: $out"
  pass "$1 is denied"
}
connects() { kubectl -n git-server exec deploy/git-server -- timeout 4 bash -c "</dev/tcp/$1/80" 2>/dev/null; }

self_healing() {
  local old_uid
  old_uid=$(pdb_uid)
  kubectl -n prod delete pdb example-app >/dev/null
  until_true 90 "a deleted object comes back" recreated "$old_uid"
}
pdb_uid() { kubectl -n prod get pdb example-app -o 'jsonpath={.metadata.uid}'; }
recreated() { local now; now=$(pdb_uid) && [[ -n "$now" && "$now" != "$1" ]]; }

good_release() { # prod: 0.1.0 to 0.2.0, with a manual gate
  local log="$run/traffic-prod" recent
  until_true 240 "the canary passes its analysis and waits for a person" waits_at_gate prod
  recent=$(tail -n 100 "$log")
  [[ "$recent" == *'"0.1.0"'* && "$recent" == *'"0.2.0"'* ]] || fail "traffic is not split"
  pass "both versions serve traffic while it waits"
  kubectl -n prod patch rollout example-app --subresource status --type merge \
    -p '{"status":{"pauseConditions":null}}' >/dev/null
  until_true 90 "0.2.0 is promoted after approval" released prod 0.2.0
  no_failures "$log"
}
no_failures() {
  local total bad
  total=$(wc -l <"$1")
  bad=$(grep -cv ' 200$' "$1" || true)
  ((total > 100 && bad == 0)) || fail "$bad of $total requests failed during the release"
  pass "none of $total requests failed during the release"
}

bad_release() { # dev: 0.2.0 answering half its requests with a 500, then the fix
  local log="$run/traffic-dev" restarts total bad
  until_true 240 "the analysis aborts the release" aborted dev
  restarts=$(kubectl -n dev get pods -o json | jq '[.items[].status.containerStatuses[]?.restartCount] | add')
  [[ "$restarts" == 0 ]] || fail "pods restarted, so the probes caught it first"
  pass "the pods' own probes never noticed"
  sleep 3
  for _ in $(seq 60); do get dev >/dev/null || fail "clients still see errors after the abort"; done
  pass "60 of 60 requests succeed after the abort"
  total=$(wc -l <"$log")
  bad=$(grep -c ' 500$' "$log" || true)
  ((bad > 0 && bad * 100 / total < 20)) || fail "$bad of $total requests failed, expected a few"
  pass "$bad of $total requests failed, with the canary at 20% of the traffic"

  set_value dev failPercent 0
  "$root/scripts/sync.sh" "$work" >/dev/null
  until_true 240 "the fix is promoted by its analysis alone" released dev 0.2.0
}

set_value prod tag 0.2.0
set_value dev tag 0.2.0
set_value dev failPercent 50
for env in dev prod; do
  traffic "$env" "$run/traffic-$env" &
  traffic_pids+=($!)
done
"$root/scripts/sync.sh" "$work" >/dev/null

scenarios=(policies self_healing good_release bad_release)
pids=()
for scenario in "${scenarios[@]}"; do
  (trap - EXIT; "$scenario") >"$run/$scenario.log" 2>&1 &
  pids+=($!)
done
failed=0
for i in "${!scenarios[@]}"; do
  wait "${pids[$i]}" || failed=1
  log "${scenarios[$i]//_/ }"
  cat "$run/${scenarios[$i]}.log"
done
((failed == 0)) || exit 1
log "all checks passed in ${SECONDS}s"
