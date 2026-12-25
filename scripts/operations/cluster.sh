#!/usr/bin/env bash
# Disposable GitHub runner only. Never reuse the operator's current cluster.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
umask 077
# Do not propagate the registry token to downloads, builds or evidence tools.
pull_token=${PULL_TOKEN:-}
unset PULL_TOKEN
mkdir -p evidence
exec > >(tee evidence/cluster.log) 2>&1
work=$(mktemp -d)
export KUBECONFIG="$work/config"
export PATH="$work:$PATH"
k() { kubectl --context kind-pf-ci -n pixelforge "$@"; }
cleanup() {
  set +e
  touch evidence/stop
  if [[ -n "${monitor:-}" ]]; then wait "$monitor" 2>/dev/null; fi
  k get pods,pvc,svc,hpa -o wide > evidence/status.txt
  k get events --sort-by=.metadata.creationTimestamp > evidence/cluster-events.txt
  k get pv -o wide > evidence/volumes.txt
  cat evidence/status.txt
  # Avoid exporting arbitrary request URLs or authorization data.
  kind delete cluster --name pf-ci
  rm -rf "$work"
}
git log -1 --format=%H > evidence/revision.txt
echo "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" > evidence/run.txt
curl -fsSL --retry 3 https://kind.sigs.k8s.io/dl/v0.30.0/kind-linux-amd64 -o "$work/kind"
echo "517ab7fc89ddeed5fa65abf71530d90648d9638ef0c4cde22c2c11f8097b8889  $work/kind" | sha256sum -c -
chmod +x "$work/kind"
trap cleanup EXIT
kind create cluster --name pf-ci --wait 120s --config=- <<'YAML'
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    extraPortMappings:
      - containerPort: 30081
        hostPort: 18081
        listenAddress: "127.0.0.1"
YAML
bash scripts/operations/bootstrap.sh
printf 'password=%s\n' "$(openssl rand -hex 24)" | k create secret generic grafana --from-env-file=/dev/stdin
curl -fsSL --retry 3 https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.8.0/components.yaml -o "$work/metrics.yaml"
echo "ff64d1a13b9ac3b0635f0dd985815fb44c23eed4706c04e5db1daadf6bc0a83b  $work/metrics.yaml" | sha256sum -c -
# kind uses a self-signed kubelet certificate. Keep both exceptions in this workspace.
sed -i '/- --metric-resolution=15s/a\        - --kubelet-insecure-tls' "$work/metrics.yaml"
kubectl apply -f "$work/metrics.yaml"
cp -r deploy "$work/"
sed -i 's@ca_file: .*@insecure_skip_verify: true@' "$work/deploy/monitoring/prometheus.yml"
# Exercise the same private-pull overlay on PRs without creating credentials.
for app in frontend backend; do
    echo "  - target: {kind: Deployment, name: $app}
    patch: |-
      - op: add
        path: /spec/template/spec/imagePullSecrets
        value: [{name: ghcr}]" >> "$work/pulls"
done
sed -i "/^patches:/r $work/pulls" "$work/deploy/monitoring/kustomization.yaml"
kubectl kustomize "$work/deploy/monitoring" > "$work/private.yaml"
test "$(grep -c 'imagePullSecrets:' "$work/private.yaml")" = 2
kubectl apply --dry-run=server --validate=strict -f "$work/private.yaml"
if [[ -n "$pull_token" ]]; then
  [[ "$FRONTEND" =~ ^ghcr.io/yoruxyv/pixelforge-frontend@sha256:[0-9a-f]{64}$ ]]
  [[ "$BACKEND" =~ ^ghcr.io/yoruxyv/pixelforge-backend@sha256:[0-9a-f]{64}$ ]]
  export DOCKER_CONFIG="$work/docker"
  mkdir -p "$DOCKER_CONFIG"
  echo "$pull_token" | docker login ghcr.io -u "$GITHUB_ACTOR" --password-stdin
  unset pull_token
  k create secret generic ghcr --type=kubernetes.io/dockerconfigjson --from-file=.dockerconfigjson="$DOCKER_CONFIG/config.json"
  docker logout ghcr.io
  rm -f "$DOCKER_CONFIG/config.json"
else
  cp deploy/monitoring/kustomization.yaml "$work/deploy/monitoring/kustomization.yaml"
  kind load docker-image --name pf-ci "$FRONTEND" "$BACKEND"
fi
PREVIOUS="pixelforge/frontend:$(git rev-parse HEAD^1)"
export PREVIOUS ASSET_REVISION="$GITHUB_SHA"
# Use the previous app source with the patched runtime. Restrictive umasks
# otherwise make nginx.conf unreadable by the unprivileged worker.
git archive HEAD^1 frontend | (umask 022; tar -x -C "$work")
cp frontend/nginx.conf "$work/frontend/nginx.conf"
test "$(stat -c %a "$work/frontend/nginx.conf")" = 644
docker build --build-arg "ASSET_REVISION=$(git rev-parse HEAD^1)" -f frontend/Dockerfile --label "org.opencontainers.image.revision=$(git rev-parse HEAD^1)" -t "$PREVIOUS" "$work/frontend"
docker run --rm --entrypoint sh "$PREVIOUS" -c 'test -r /etc/nginx/nginx.conf && test -r /usr/share/nginx/html/index.html'
kind load docker-image --name pf-ci "$PREVIOUS"
printf '%s\n' "$PREVIOUS" "$FRONTEND" "$BACKEND" | tee evidence/references.txt
kubectl kustomize "$work/deploy/monitoring" |
  sed "s|image: pixelforge/frontend:local|image: $PREVIOUS|;s|image: pixelforge/backend:local|image: $BACKEND|" > "$work/rendered.yaml"
kubectl apply --dry-run=server --validate=strict -f "$work/rendered.yaml"
kubectl apply -f "$work/rendered.yaml"
k patch service frontend --type merge -p '{"spec":{"type":"NodePort","ports":[{"port":8080,"nodePort":30081}]}}'
kubectl -n kube-system rollout status deploy/metrics-server --timeout=180s
for resource in statefulset/db deploy/backend deploy/frontend deploy/state deploy/prometheus deploy/grafana; do
  k rollout status "$resource" --timeout=240s
done
k wait deploy/frontend --for=jsonpath='{.status.availableReplicas}'=2 --timeout=120s
k get pods -o wide
kubectl get pv
k get pvc
k top pods || kubectl wait apiservice/v1beta1.metrics.k8s.io --for=condition=Available --timeout=90s
url=http://127.0.0.1:18081
curl --retry 5 --retry-all-errors -fsS --max-time 5 "$url/api/" | jq -e '.status=="online"'
curl -fsS "$url/api/usage" | jq -e 'has("uses_remaining")'
uid() { k get pod db-0 -o jsonpath='{.metadata.uid}'; }
binding() { k get pvc data-db-0 -o jsonpath='{.metadata.uid}/{.spec.volumeName}/{.status.phase}'; }
usage() { k exec -i deployment/backend -- python - "$1" "127.0.0.1:upscale" < scripts/operations/usage.py; }
old=$(uid)
volume=$(binding)
usage write
k port-forward deployment/backend 18082:8000 > "$work/api.log" 2>&1 &
for _ in {1..30}; do
  if grep -q 'Forwarding from' "$work/api.log"; then break; fi
  sleep 1
done
node scripts/operations/probe.mjs &
monitor=$!
while [[ ! -f evidence/recovered.txt ]]; do
  if ! kill -0 "$monitor" 2>/dev/null; then wait "$monitor"; exit 1; fi
  sleep 1
done
k wait pod/db-0 --for=condition=Ready --timeout=120s
echo "db $old -> $(uid) claim/PV/phase $volume -> $(binding)"
[[ "$old" != "$(uid)" && "$volume" == */Bound && "$volume" == "$(binding)" ]]
usage read
curl -fsS --max-time 6 "$url/api/usage" | jq -e 'has("uses_remaining")'
# Rehearse a broken selector on a diagnostic copy of the API Service.
diagnose() {
  k create service clusterip probe --tcp=8000:8000
  k get svc probe -o wide
  k get pods -l app=backend --show-labels
  check() { k exec deployment/backend -- python -c 'import urllib.request; print(urllib.request.urlopen("http://probe:8000/",timeout=3).read())'; }
  sleep 3
  k get endpointslice -l kubernetes.io/service-name=probe -o wide
  if check; then return 1; fi
  k patch svc probe --type merge -p '{"spec":{"selector":{"app":"backend"}}}'
  for _ in {1..15}; do
    if check; then break; fi
    sleep 2
  done
  k get endpointslice -l kubernetes.io/service-name=probe -o wide
  check
  k delete svc probe
}
diagnose 2>&1 | tee evidence/fault.log
k port-forward service/prometheus 19090:9090 > "$work/prom.log" 2>&1 &
k port-forward service/grafana 13000:3000 > "$work/grafana.log" 2>&1 &
(cd frontend && npm ci --no-audit --no-fund && npx playwright install --with-deps chromium)
bash scripts/operations/reliability.sh
touch evidence/stop
wait "$monitor"
awk '$2!=200{print;bad++} END{print NR,"HTTP samples,",bad+0,"failures"; exit (NR<100 || bad>0)}' evidence/http.log
node frontend/scripts/report.mjs
