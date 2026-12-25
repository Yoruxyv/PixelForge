#!/usr/bin/env bash
# One-time bootstrap. Never silently replace the credentials for an existing volume.
set -euo pipefail
kubectl apply -f deploy/kubernetes/namespace.yaml
k() { kubectl -n pixelforge "$@"; }
if [[ -n "$(k get pvc,secret -o name)" ]]; then
  echo "Expected an empty namespace. Reuse the existing credentials when upgrading." >&2
  exit 1
fi
app=$(openssl rand -hex 24)
printf 'admin=%s\napp=%s\n' "$(openssl rand -hex 24)" "$app" |
  k create secret generic database --from-env-file=/dev/stdin
printf 'url=postgresql://pixelforge:%s@db:5432/pixelforge\n' "$app" |
  k create secret generic api-db --from-env-file=/dev/stdin
