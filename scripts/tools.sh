#!/usr/bin/env bash
# Installs the pinned kind, kubectl, helm and kubeconform into ./.bin, checking each
# download against the checksum its project publishes.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=versions.env
source versions.env

os=linux
case "$(uname -s)" in Darwin) os=darwin ;; esac
arch=amd64
case "$(uname -m)" in arm64 | aarch64) arch=arm64 ;; esac

mkdir -p .bin
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fetch() { curl -fsSL --retry 3 -o "$2" "$1"; }

verify() { # file expected-sha256
  local actual
  actual=$( (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | cut -d' ' -f1)
  [[ "$actual" == "$2" ]] || { echo "checksum mismatch for $1" >&2; exit 1; }
}

have() { # name version
  [[ -x ".bin/$1" && "$(cat ".bin/.$1.version" 2>/dev/null)" == "$2" ]]
}

done_with() { chmod +x ".bin/$1"; echo "$2" >".bin/.$1.version"; echo "installed $1 $2"; }

if ! have kind "$KIND_VERSION"; then
  url="https://github.com/kubernetes-sigs/kind/releases/download/$KIND_VERSION/kind-$os-$arch"
  fetch "$url" "$tmp/kind"
  fetch "$url.sha256sum" "$tmp/kind.sum"
  verify "$tmp/kind" "$(cut -d' ' -f1 "$tmp/kind.sum")"
  mv "$tmp/kind" .bin/kind
  done_with kind "$KIND_VERSION"
fi

if ! have kubectl "$KUBECTL_VERSION"; then
  url="https://dl.k8s.io/release/$KUBECTL_VERSION/bin/$os/$arch/kubectl"
  fetch "$url" "$tmp/kubectl"
  fetch "$url.sha256" "$tmp/kubectl.sum"
  verify "$tmp/kubectl" "$(cat "$tmp/kubectl.sum")"
  mv "$tmp/kubectl" .bin/kubectl
  done_with kubectl "$KUBECTL_VERSION"
fi

if ! have helm "$HELM_VERSION"; then
  file="helm-$HELM_VERSION-$os-$arch.tar.gz"
  fetch "https://get.helm.sh/$file" "$tmp/$file"
  fetch "https://get.helm.sh/$file.sha256sum" "$tmp/helm.sum"
  verify "$tmp/$file" "$(cut -d' ' -f1 "$tmp/helm.sum")"
  tar -xzf "$tmp/$file" -C "$tmp" "$os-$arch/helm"
  mv "$tmp/$os-$arch/helm" .bin/helm
  done_with helm "$HELM_VERSION"
fi

if ! have kubeconform "$KUBECONFORM_VERSION"; then
  file="kubeconform-$os-$arch.tar.gz"
  url="https://github.com/yannh/kubeconform/releases/download/$KUBECONFORM_VERSION"
  fetch "$url/$file" "$tmp/$file"
  fetch "$url/CHECKSUMS" "$tmp/kubeconform.sum"
  verify "$tmp/$file" "$(grep " $file\$" "$tmp/kubeconform.sum" | cut -d' ' -f1)"
  tar -xzf "$tmp/$file" -C "$tmp" kubeconform
  mv "$tmp/kubeconform" .bin/kubeconform
  done_with kubeconform "$KUBECONFORM_VERSION"
fi
