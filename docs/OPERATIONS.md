# Running and recovering PixelForge

For normal use, follow [native or Compose setup](../README.md). Neither path depends on Kubernetes, telemetry or a registry account. Use the optional profile to exercise upgrades, storage and load response. Run commands from the repository root with Bash. The hosted path needs only a browser.

## What runs where

```mermaid
flowchart TD
    B[Browser] --> F[Frontend Service]
    F --> N[React and Nginx · 2 to 6 Pods]
    N -->|/api/| S[Backend Service]
    S --> A[FastAPI · 1 process]
    A --> D[PostgreSQL StatefulSet]
    D --> V[Claim and dynamic volume]
    M[Metrics Server] --> H[CPU HPA]
    H --> N
    N -->|Loopback status| X[Nginx exporter]
    X --> P[Prometheus]
    A -->|Private metrics| P
    K[Kubelet and kube-state-metrics] --> P
    P --> G[Grafana]
```

The browser still processes local edits. External AI jobs still require provider credentials. The acceptance profile leaves them empty, does not bypass Turnstile and never calls paid inference. Nginx strips the API prefix and resolves the existing backend name. Keep that Service stable. If its ClusterIP changes, restart the frontend to refresh DNS. Proxy trust stays off. A proxy can pool users under one rate-limit key or split quota across Pod addresses. Before exposing the API, enforce your trusted edge, strip incoming spoofed forwarding headers, configure exact proxy CIDRs and retest quota identity.

One API process owns the active job set, pending count, locks, limiter and janitor. Recreate prevents overlapping Deployment revisions. Drain active jobs before replacing it. The API and single database can each cause downtime. A frontend rollback does not roll back schema changes or provider work. Use the staged rollout below for changed assets. On Windows use the [isolated Minikube script](MINIKUBE.md).

## Recovery first

Compose waits for PostgreSQL, then a live query against the usage table, then Nginx. For an isolated rehearsal run `bash scripts/operations/compose.sh` with Docker Compose v2, OpenSSL, jq, curl and port 18080 free. It creates its own random project and password, compares the original ID and volume against the replacement, reads the fixture through UsageRepository, restores into a new database, compares sorted rows and deletes only the disposable project. Do not set COMPOSE_FILE overrides or target a production daemon for rehearsals.

For an operator backup, confirm the Compose project with `docker compose ps`. Use an access-controlled directory outside the checkout. This example uses the root Compose environment and refuses to overwrite a file. Use Bash for binary redirection.

```bash
set -euo pipefail
umask 077
backup=$(mktemp "$HOME/pixelforge.XXXXXXXX")
docker compose exec -T db sh -ec 'pg_dump -Fc -U "$POSTGRES_USER" "$POSTGRES_DB"' > "$backup"
docker compose exec -T db pg_restore --list < "$backup" > /dev/null
printf 'Backup file %s\n' "$backup"
```

Encrypt off-host backups and limit retention. Usage keys may contain personal data. Verify only trusted dumps in a separate disposable PostgreSQL instance of a compatible major version. In this example `PGSERVICE` selects a previously configured **isolated** recovery server. Confirm the displayed identity and host before creating a fresh database. Use a role with permission to create a database and a private password file.

```bash
export PGSERVICE=pixelforge_recovery
psql -X -d postgres -c 'SELECT inet_server_addr(),current_user,current_database()'
```

```bash
set -euo pipefail
target=pf_restore_$(openssl rand -hex 8)
createdb "$target"
pg_restore --exit-on-error --single-transaction --no-owner --no-acl -d "$target" "$backup"
psql -X -d "$target" -c 'SELECT count(*), sum(usage_count) FROM ip_usage_hourly'
```

Compare with a snapshot from the same write-free interval. Validate grants and application reads before any planned cutover. Keep the original intact and retain the verified dump until recovery is approved. For Kubernetes, substitute `kubectl -n pixelforge exec db-0 -- pg_dump -U postgres -Fc pixelforge` as the dump source.

## Hosted demonstration

1. Open the draft PR's Checks tab, select Quality and inspect the gate, Compose and kind steps. GitHub runs them automatically on changes against master. The workflow also accepts manual dispatch once present on the default branch. No installation on a teammate's laptop is required.
2. Download the matching validation artifact. Record its run URL and tested SHA. A PR normally checks out a synthetic merge commit. Inspect the PR head separately. Read compose.log, cluster.log, fault.log, events.txt, references.txt and the browser captures. A partial artifact records a failure, not acceptance.
3. Only trusted master push or dispatch on the upstream repository can pass scanned images to the package writer. The publisher does not check out or run project code. It tags each image with SHA, run and attempt, pushes to GHCR, then passes digest references to an isolated read-only deployment job. A fresh kind node pulls those references with a short-lived pull secret. Check delivery artifacts, pull events and the job summary. For private packages grant the repository package access. Failed publishers can reuse the original artifact ID until it expires. See the [post-merge checklist](DELIVERY.md). Evidence retention is 30 days. Archive a verified copy before expiry.
4. The PR path loads local images. Both paths also build the first parent as a rollback candidate. Neither creates persistent hosting. On ephemeral runner termination the node and its data disappear.

## Optional kind installation

Prerequisites for this path only are Docker, kubectl with Kustomize, kind v0.30.0, curl and OpenSSL. Choose an unused cluster name and verify your context. The following example targets a single-node disposable cluster with its default StorageClass.

```bash
set -euo pipefail
kind create cluster --name pf-demo --wait 120s
test "$(kubectl config current-context)" = kind-pf-demo
docker build -t pixelforge/frontend:local frontend
docker build -t pixelforge/backend:local backend
kind load docker-image --name pf-demo pixelforge/frontend:local pixelforge/backend:local
bash scripts/operations/bootstrap.sh
kubectl apply -k deploy/kubernetes
kubectl -n pixelforge rollout status statefulset/db --timeout=240s
kubectl -n pixelforge rollout status deploy/backend --timeout=240s
kubectl get pv
kubectl -n pixelforge get pvc,pods,svc
```

The bootstrap generates separate admin and application passwords through stdin. Never regenerate them over a bound claim. PostgreSQL initializes the non-superuser only on an empty volume. The default provisioner creates a PV for the 2 GiB ReadWriteOnce claim data-db-0. Check that it is Bound before testing. The claim survives Pod replacement, not necessarily cluster or namespace deletion.

Install Metrics Server only if your demo lacks it. This exception for the self-signed kubelet serving certificate belongs only in isolated kind.

```bash
test "$(kubectl config current-context)" = kind-pf-demo
file=$(mktemp)
curl -fsSL https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.8.0/components.yaml -o "$file"
echo "ff64d1a13b9ac3b0635f0dd985815fb44c23eed4706c04e5db1daadf6bc0a83b  $file" | sha256sum -c -
sed '/- --metric-resolution=15s/a\        - --kubelet-insecure-tls' "$file" | kubectl apply -f -
rm "$file"
kubectl -n pixelforge wait deploy/frontend --for=jsonpath='{.status.availableReplicas}'=2 --timeout=180s
kubectl -n pixelforge port-forward svc/frontend 8080:8080
```

Open `http://localhost:8080` and `http://localhost:8080/api/`. This browser forward follows one Pod. Use the hosted loopback NodePort test for continuity. For Minikube use a fresh profile, load the same images with `minikube image load` and enable its metrics-server addon instead of installing the kind components. Check the StorageClass and current context before bootstrap.

## Updating the UI without stranding browser tabs

Build each release with `--build-arg ASSET_REVISION=<git-sha>` and the same runtime layout. Vite references that directory from HTML and dynamically imported modules. Never reuse a revision for different public build settings. A Service can send each connection to a different Pod. Stage both images on every Pod before changing HTML. This example requires Node and kubectl. Check the context and set CURRENT and NEXT to the reviewed image references, preferably digests.

```bash
set -euo pipefail
k() { kubectl -n pixelforge "$@"; }
test "$(k get deploy frontend -o jsonpath='{.spec.template.spec.containers[?(@.name=="frontend")].image}')" = "$CURRENT"
patch=$(mktemp)
trap 'rm -f "$patch"' EXIT
node scripts/operations/stage-assets.mjs "$CURRENT" "$NEXT" > "$patch"
k patch deployment frontend --patch-file "$patch"
k rollout status deploy/frontend --timeout=180s
k set image deploy/frontend frontend="$NEXT"
k rollout status deploy/frontend --timeout=180s
# If the new UI fails, undo only this last image change.
# k rollout undo deployment/frontend
# k rollout status deployment/frontend --timeout=180s
```

Each restricted init container copies its own assets into a bounded Pod-local volume. The worker mounts it read-only. A failed copy blocks readiness and keeps old capacity available. Undo targets the prepared template which can still serve the new chunks. Keep that template until the next release. Tabs older than this two-release window may require saving work and refreshing. Root-level public files must remain backward compatible. Do not apply a competing template change between staging, promotion and undo. On an interrupted update inspect rollout history and image references before choosing a revision.

## Monitoring and scaling

In the new demo cluster, provision Grafana once. Save the generated password privately for the admin login. Skip the sed substitution on a cluster with trusted kubelet certificates.

```bash
test "$(kubectl config current-context)" = kind-pf-demo
password=$(openssl rand -hex 24)
printf 'password=%s\n' "$password" | kubectl -n pixelforge create secret generic grafana --from-env-file=/dev/stdin
work=$(mktemp -d)
cp -r deploy "$work/"
sed -i 's@ca_file: .*@insecure_skip_verify: true@' "$work/deploy/monitoring/prometheus.yml"
kubectl apply -k "$work/deploy/monitoring"
kubectl -n pixelforge port-forward svc/grafana 3000:3000
```

Use a second terminal for `kubectl -n pixelforge port-forward svc/prometheus 9090:9090`. Open Grafana on localhost port 3000 and find **PixelForge operations**. Use Prometheus on port 9090 to inspect Targets and run the queries in [pixel.json](../deploy/monitoring/pixel.json). Verify status with `up` and `nginx_up`. Pod readiness and current replicas come from kube-state-metrics. CPU and working memory come from the kubelet resource endpoint. Prometheus needs cluster-wide node discovery and metrics read access. Its retention is six hours or 256 MB on scratch storage. Grafana state is ephemeral. Restrict access to trusted cluster users and isolate collectors with a supported network policy before sharing a cluster. ClusterIP alone does not authorize callers.

Nginx total requests include probes and exporter reads. Compare the rate against baseline. It is neither unique visitors nor successful edits. Read failure counts from HTTP sampling and the load client. The dashboard CPU panel sums containers in cores. HPA uses Metrics Server for the frontend container alone. A 50m request and 60% target start scaling around 30m per replica. The 500m ceiling allows short bursts. These are starting budgets for an inexpensive static server. Validate on your hardware and check throttling before increasing limits. A 90-second scale-down window filters short pauses.

The hosted run removes one Pod, checks replacement UIDs, rolls forward, undoes and restores the candidate. It samples the Service about every 400 ms plus response time. Next it checks a two-replica baseline, requests the real manifest for three minutes at up to 6,000 requests/s across 24 connections and waits for automatic recovery. Review hpa.log, scaling.txt, load.log and http.log together. An unknown metric or a missing target crossing is a failure. Never patch replicas to complete the demonstration.

Read **availability.json** for status histograms, request counts, rates and latency in milliseconds. **replacement.json** isolates the database disruption. Recovery is measured from the first failed sample to completion of the first success after the last failure, with each probe's own cadence. A null duration means no observed failure or no subsequent success. Inspect raw samples and final job status. Only 502/503 at the proxy and explicit 503 for direct database-dependent endpoints are accepted during replacement. All are counted. A valid backend process must continue serving its direct liveness endpoint. The seeded caller is the direct loopback peer, distinct from the Nginx proxy peers. The test compares the remaining allowance as well as the stored count. Quota checks and job reservations fail closed. A failed job refunds its original hourly bucket. Reconcile ambiguous commits and failed refunds manually before retrying a charge.

**traffic.json** measures 12 cold-browser workflows during manifest traffic. Compare its document, JavaScript, stylesheet and edit/export p50 and p95 values separately with **api-load.json** for health and usage. The JSON includes requested asset paths, per-session revision and errors. Throughput covers the observation interval, including pacing. Editor operations are workflows, not HTTP requests. The one-minute API p95 estimates time to response headers excluding probes. The API 5xx counter excludes proxy-generated errors. Both use fixed series without IP, path or job labels. Database readiness reflects the last API probe. Missing data requires checking scrape health and discovery first. Scrapes may miss a short outage. Use client samples to reconstruct it. Only the monitoring overlay binds the private Pod listener on 9101. No Service or public API route exposes it.

## Diagnosis and cleanup

- **API online, quota unreliable.** The native outage rehearsal stopped PostgreSQL. The root still returned 200 and readiness changed from 204 to 503. Check `docker compose ps`, `docker compose logs --tail=40 db` and `docker compose exec db pg_isready`. Restore database connectivity and check the usage row. The API recovered to 204 without restarting. Direct usage returns 503 when storage is unavailable. Through the Service, Nginx can return 502 after readiness removes the sole backend. Compare probes.jsonl with endpoints.jsonl before diagnosing a process crash.
- **Service refuses traffic.** The disposable probe Service initially selects app=probe. Compare `kubectl -n pixelforge get svc probe -o yaml`, Pod labels and EndpointSlices. No backend addresses should match. The test corrects the selector to app=backend, requires a real HTTP read and deletes the probe. Use fault.log to confirm each observation.
- **Scaling stalls.** Check `kubectl -n pixelforge describe hpa frontend`, `kubectl -n pixelforge top pods --containers` and the metrics APIService. Inspect scrape certificates and request values. If CPU stays below target, record that outcome.
- **Registry or scan fails.** Inspect image names, package grants, Trivy reports and advisory fixes. Rebuild with patched inputs and rerun. Do not bypass checks or embed a personal token.

For persistent operation, use a dedicated namespace and reviewed RBAC, managed secrets and encryption at rest, tested off-cluster backups, a suitable StorageClass, signed kubelet certificates, authenticated TLS ingress, hardened network boundaries and independently sized resources. Pin both application images by verified digest in a Kustomize overlay. Supply read-only pull credentials from your deployment platform. Configure provider secrets and trusted origins separately. Test restores and coordinate API drain before traffic cutover. The profile makes no multi-node or high-availability guarantee.

Stop port forwards with Ctrl+C. Back up anything valuable before deleting the disposable cluster with `kind delete cluster --name pf-demo`. Confirm using `kind get clusters`. For the Windows profile use the ownership-checked cleanup in [the Minikube guide](MINIKUBE.md). Do not delete a shared namespace or run global Docker cleanup. No local cleanup is needed for hosted runs.

### Rollback image cannot start

In the first rehearsal (run 51707127584), the frontend Pods each had one of two containers ready. Events showed the frontend restarting while the exporter remained alive. The API, database and claim were healthy. Replaying the previous revision extraction under the harness's private umask produced mode 0600 for nginx.conf. Docker copied it as root, so the unprivileged Nginx process could not read it. Inspect configuration access before waiting on an HPA with missing CPU data.

```bash
kubectl -n pixelforge get pods,pvc
kubectl -n pixelforge get events --sort-by=.metadata.creationTimestamp
kubectl -n pixelforge logs -l app=frontend -c frontend --previous --tail=15
docker run --rm --entrypoint sh "$PREVIOUS" -c 'id && ls -l /etc/nginx/nginx.conf && test -r /etc/nginx/nginx.conf'
```

Use the rollback reference from references.txt for PREVIOUS. The build now explicitly sets 0644 for this public configuration, scopes umask 022 to source extraction and tests readability as the image user. Secrets still use restrictive permissions. Both frontend Pods served requests in the next rehearsal (run 51708665043). The rehearsal now copies the current Nginx configuration onto the prior UI and verifies the private routes across revisions.
