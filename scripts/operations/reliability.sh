#!/usr/bin/env bash
set -euo pipefail
[[ "$(kubectl config current-context)" == kind-pf-ci ]]
k() { kubectl -n pixelforge "$@"; }
url=http://127.0.0.1:18081
stamp() { date -u +%FT%TZ; }
pods() { k get pods -l app=frontend -o json; }
ready() {
  pods | jq -r '.items[] | select(.metadata.deletionTimestamp==null and
    any(.status.conditions[]?; .type=="Ready" and .status=="True")) | .metadata.uid' | sort
}
image_id() {
  pods | jq -er '[.items[] | select(.metadata.deletionTimestamp==null) |
    .status.containerStatuses[] | select(.name=="frontend" and .ready).imageID] |
    unique | select(length==1) | .[0] | select(length>0)'
}
rollout() {
  k rollout status deploy/frontend --timeout=180s
  k get deployment frontend -o json | jq -e --arg ref "$1" '
    .spec.template.spec.containers[] | select(.name=="frontend").image==$ref'
  pods | jq -e --arg ref "$1" '
    [.items[] | select(.metadata.deletionTimestamp==null)] |
    length>=2 and all(.[]; any(.spec.containers[]; .name=="frontend" and .image==$ref) and
      any(.status.containerStatuses[]; .name=="frontend" and .ready and .imageID!=""))'
  pods | jq -c '.items[] | select(.metadata.deletionTimestamp==null) |
    [.metadata.uid, (.spec.containers[] | select(.name=="frontend").image),
    (.status.containerStatuses[] | select(.name=="frontend").imageID)]'
  for path in /api/readyz /api/api/readyz /api/metrics; do
    test "$(curl --max-time 5 -s -o /dev/null -w '%{http_code}' "$url$path")" = 404
  done
  curl -fsS --max-time 5 "$url/api/" | jq -e '.status=="online"'
}
hpa() {
  local state
  state=$(k get hpa frontend -o json)
  cpu=$(jq -r '.status.currentMetrics[0].containerResource.current.averageUtilization // -1' <<<"$state")
  desired=$(jq -r '.status.desiredReplicas // -1' <<<"$state")
  count=$(ready | wc -l)
  echo "$(stamp) $1 cpu=$cpu desired=$desired ready=$count" | tee -a evidence/hpa.log
}
cleanup() {
  if [[ -n "${load:-}" ]]; then kill "$load" 2>/dev/null || true; fi
  k get events --sort-by=.metadata.creationTimestamp > evidence/events.txt
  k describe hpa frontend > evidence/scaling.txt
}
trap cleanup EXIT
stamp
ready > evidence/before.txt
test "$(wc -l <evidence/before.txt)" -eq 2
victim=$(pods | jq -r '.items[] | select(.metadata.deletionTimestamp==null) | .metadata.name' | head -1)
k delete pod "$victim" --wait=false
for _ in {1..45}; do
  ready > evidence/after.txt
  if [[ $(wc -l <evidence/after.txt) == 2 && -n $(comm -13 evidence/before.txt evidence/after.txt) ]]; then break; fi
  sleep 2
done
stamp
comm -13 evidence/before.txt evidence/after.txt | grep .
test "$(wc -l <evidence/after.txt)" -eq 2
k wait --for=delete "pod/$victim" --timeout=60s
stamp
node scripts/operations/stage-assets.mjs "$PREVIOUS" "$FRONTEND" > "$RUNNER_TEMP/assets.json"
k patch deployment frontend --patch-file "$RUNNER_TEMP/assets.json"
rollout "$PREVIOUS"
previous_id=$(image_id)
node frontend/scripts/transition.mjs forward
rollout "$FRONTEND"
candidate_id=$(image_id)
[[ "$candidate_id" != "$previous_id" ]]
stamp
node frontend/scripts/transition.mjs undo
rollout "$PREVIOUS"
[[ "$(image_id)" == "$previous_id" ]]
stamp
node frontend/scripts/transition.mjs restore
rollout "$FRONTEND"
[[ "$(image_id)" == "$candidate_id" ]]
stamp
stable=0
for _ in {1..40}; do
  hpa baseline
  if (( cpu>=0 && cpu<60 && desired==2 && count==2 )); then
    stable=$((stable+1))
  else stable=0; fi
  if (( stable>=3 )); then break; fi
  sleep 6
done
(( stable>=3 ))
k top pods
observe() {
  local password
  password=$(k get secret grafana -o jsonpath='{.data.password}' | base64 -d)
  GRAFANA_PASSWORD="$password" node frontend/scripts/observe.mjs "$1"
}
sleep 25
observe baseline
go build -o "$RUNNER_TEMP/pf-load" scripts/operations/load.go
"$RUNNER_TEMP/pf-load" > evidence/load.log &
load=$!
touch evidence/loading
node frontend/scripts/transition.mjs traffic &
traffic=$!
(sleep 95 && observe load) &
capture=$!
crossed=0
scaled=0
while kill -0 "$load" 2>/dev/null; do
  hpa load
  if (( cpu>60 )); then crossed=1; fi
  if (( crossed && count>2 && desired>2 && desired<=6 )); then scaled=1; fi
  sleep 5
done
wait "$load"
unset load
rm evidence/loading
wait "$traffic"
wait "$capture"
cat evidence/load.log
(( crossed && scaled ))
for _ in {1..50}; do
  hpa recovery
  if (( cpu>=0 && cpu<60 && desired==2 && count==2 )); then break; fi
  sleep 6
done
(( cpu>=0 && cpu<60 && desired==2 && count==2 ))
# Allow terminating exporters to leave discovery and two fresh scrapes to arrive.
for _ in {1..30}; do
  if [[ $(pods | jq '.items | length') == 2 ]]; then break; fi
  sleep 2
done
test "$(pods | jq '.items | length')" = 2
sleep 35
observe recovery
