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
  # Only the candidate contains the private readiness location.
  if [[ "$1" == "$FRONTEND" ]]; then
    test "$(curl --max-time 5 -s -o /dev/null -w '%{http_code}' "$url/api/readyz")" = 404
  fi
  curl -fsS --max-time 5 "$url/api/" | jq -e '.status=="online"'
}
sample() {
  while :; do
    code=$(curl -s --max-time 3 -o /dev/null -w '%{http_code}' "$url/") || code=failed
    echo "$(stamp) $code"
    sleep 0.4
  done
}
hpa() {
  local state
  state=$(k get hpa frontend -o json)
  cpu=$(jq -r '.status.currentMetrics[0].containerResource.current.averageUtilization // -1' <<<"$state")
  desired=$(jq -r '.status.desiredReplicas // -1' <<<"$state")
  count=$(ready | wc -l)
  echo "$(stamp) $1 cpu=$cpu desired=$desired ready=$count" | tee -a evidence/hpa.log
}
# A port-forward to one Pod would die with the victim. Sample the actual Service.
sample > evidence/http.log &
monitor=$!
cleanup() {
  kill "$monitor" 2>/dev/null || true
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
previous_id=$(image_id)
k set image deployment/frontend frontend="$FRONTEND"
rollout "$FRONTEND"
candidate_id=$(image_id)
[[ "$candidate_id" != "$previous_id" ]]
stamp
k rollout undo deployment/frontend
rollout "$PREVIOUS"
[[ "$(image_id)" == "$previous_id" ]]
stamp
k set image deployment/frontend frontend="$FRONTEND"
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
wait "$capture"
cat evidence/load.log
(( crossed && scaled ))
for _ in {1..50}; do
  hpa recovery
  if (( cpu>=0 && cpu<60 && desired==2 && count==2 )); then break; fi
  sleep 6
done
(( cpu>=0 && cpu<60 && desired==2 && count==2 ))
sleep 20
observe recovery
kill "$monitor"
wait "$monitor" || true
awk '$2!=200{print;bad++} END{print NR,"HTTP samples,",bad+0,"failures"; exit (NR<100 || bad>0)}' evidence/http.log
