# k8s-gitops-platform

A small Kubernetes platform run entirely from Git: Argo CD deploys everything, releases go out
as canaries, and a release that hurts its users is rolled back without anyone watching. It runs
on a laptop with [kind](https://kind.sigs.k8s.io/), and the claims below are tested against a
real cluster by `make e2e`.

## What it does

- **GitOps with Argo CD.** One root application renders the rest (app of apps). Sync waves bring
  up the components in order, and a deleted or edited object is put back.
- **Canary releases judged by users' errors.** Argo Rollouts shifts traffic in Traefik to 20%,
  then 60%. At each step Prometheus is asked what share of the canary's requests succeeded.
  Below 95% the release is aborted.
- **Two environments, one chart.** `envs/dev` promotes itself when the analysis passes.
  `envs/prod` also waits for a person.
- **Guardrails.** Workload namespaces enforce the restricted Pod Security Standard and a
  built-in admission policy: no `latest` tags, and requests and a memory limit on every container.
  Debug containers follow the image rule too. A network policy lets only Traefik reach the app.

```mermaid
flowchart LR
  git[Git] --> argocd[Argo CD]
  argocd --> platform["Traefik, Prometheus,<br/>Argo Rollouts, policies"]
  argocd --> rollout["Rollout<br/>dev, prod"]
  client[Clients] --> traefik[Traefik]
  traefik -->|80%| stable[stable pods]
  traefik -->|20%| canary[canary pods]
  traefik -->|status codes| prom[Prometheus]
  prom -->|success rate| rollouts[Argo Rollouts]
  rollouts -->|weights, abort| traefik
```

## Run it

Needs Docker, Go, GNU Make, Git, curl, jq and OpenSSL. kind, kubectl, Helm and kubeconform are downloaded into
`./.bin` at pinned versions with their checksums verified. The kubeconfig stays in this directory,
so your own contexts are never touched.

```bash
make up
```

```bash
curl -H 'Host: example-app.dev.localhost' http://127.0.0.1:18090/
```

```bash
make e2e
```

```bash
make down
```

To try a release by hand, change the tag in `envs/dev/example-app.yaml` to `0.2.0` and run
`make sync`. To see one fail, also set `failPercent: 50`. `make argocd` and `make grafana` open
the dashboards.

`make sync` publishes the working tree, uncommitted changes included, to a read-only Git server
inside the cluster. Nothing has to be pushed anywhere to try a change. To follow a real
repository instead, start with `REPO_URL=https://github.com/<owner>/<repo>.git make up`.

## What the end-to-end test checks

| Scenario | Expected |
|---|---|
| Release 0.2.0 to prod | Both versions serve traffic, the rollout waits for approval, no request fails |
| Release a version to dev that answers half its requests with a 500 | Analysis aborts it, clients are back to no errors, the pods' own probes never noticed |
| Fix that release in Git | Promoted by the analysis alone |
| Delete an object | Argo CD recreates it |
| Create a pod that breaks a rule | Denied, for the expected reason |
| Reach the app from another namespace | Blocked, while Traefik stays reachable |

## Layout

```text
app/          Go service that can be told to fail a share of its requests
bootstrap/    Argo CD values, the local Git server, the root application
charts/       Helm chart of the service: Rollout, analysis, routing, policies
cluster/      kind configuration
envs/         what runs in dev and prod
gitops/       app of apps: projects, components and their Helm values
policies/     namespaces and the admission policy
scripts/      up, sync, wait, render
tests/        end-to-end test
```

## Limits

- This is a demonstration, not a production setup: one Prometheus replica without storage, no TLS,
  no alert routing, and pauses of 20 seconds where a real service needs minutes.
- Every canary of a service shares one Traefik metric name. The analysis therefore looks back less
  far than the canary has been running, or a fix would be blamed for the errors of the release it
  replaces. The end-to-end test found this, and the chart now refuses such values.
- The analysis needs traffic. Without any, the result is inconclusive and the rollout pauses for a
  person.
- Argo CD is installed by `scripts/up.sh` and does not manage itself.
- There is no secrets management yet.

## License

MIT
