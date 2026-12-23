SHELL := /usr/bin/env bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

export KUBECONFIG := $(CURDIR)/.kube/config
export PATH := $(CURDIR)/.bin:$(PATH)

SCRIPTS := $(wildcard scripts/*.sh tests/*.sh)
SHELLCHECK := koalaman/shellcheck:v0.12.0
# Pinned by digest: a tag can be moved to another image.
TRIVY := aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36
CRD_SCHEMAS := https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json

.PHONY: help tools up wait sync e2e down test unit lint render scan argocd grafana

help: ## List targets
	@grep -hE '^[a-z0-9-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-10s %s\n", $$1, $$2}'

tools: ## Install the pinned tools into ./.bin
	scripts/tools.sh

up: tools ## Create the cluster and wait until everything is healthy
	scripts/up.sh
	scripts/wait.sh

wait: ## Wait until every application is synced and healthy
	scripts/wait.sh

sync: ## Publish the working tree to the cluster
	scripts/sync.sh

e2e: ## Test releases, rollback, self-healing and policies on the cluster
	tests/e2e.sh

down: ## Delete the cluster
	kind delete cluster --name gitops-platform

test: unit lint render scan ## Everything that needs no cluster

unit: ## Go tests
	cd app && go vet ./... && go test ./...

lint: ## shellcheck
	docker run --rm -v "$(CURDIR)":/src:ro -w /src $(SHELLCHECK) -x $(SCRIPTS)

render: tools ## Render the charts and validate them against their schemas
	scripts/render.sh | kubeconform -strict -summary -skip CustomResourceDefinition -kubernetes-version 1.36.0 \
	  -schema-location default -schema-location '$(CRD_SCHEMAS)'

# Trivy gets the image as a file. The Docker socket would give it control of the whole host.
scan: ## Fail on HIGH or CRITICAL vulnerabilities that have a fix
	docker build --quiet -t example-app:scan app
	@mkdir -p .build
	docker save -o .build/example-app.tar example-app:scan
	docker run --rm -v "$(CURDIR)/.build/example-app.tar":/image.tar:ro $(TRIVY) image \
	  --quiet --exit-code 1 --severity HIGH,CRITICAL --ignore-unfixed --input /image.tar

argocd: ## Argo CD on http://localhost:18091 (prints the admin password)
	@kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
	kubectl -n argocd port-forward svc/argocd-server 18091:80

grafana: ## Grafana on http://localhost:18092 (prints the admin password)
	@kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
	kubectl -n monitoring port-forward svc/monitoring-grafana 18092:80
