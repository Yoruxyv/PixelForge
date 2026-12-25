# Proyek UAS • requirements and acceptance evidence

The Pengembangan dan Operasi RPS (FM-FKT-20-01, revision 0) assigns the UAS project to weeks 9–15, due week 16 via Teams. The course table assigns 30% to the UAS. Pages 18–21 specify the project scope for SUBCPMK-10-2-6, 7 and 8. Each rubric group below carries 20% of the project assessment. The separate quizzes and UTS, including its shorter video, have their own deliverables. The UAS permits a different web application. OpenShift, Podman, ELK and tracing are course topics or alternatives. The UAS implementation steps require Compose, Kubernetes, Prometheus and Grafana. Minikube is optional.

## How to verify

Start with [the checks for PR 227](https://github.com/Yoruxyv/PixelForge/pull/227/checks). Use the **latest successful Quality** run at the exact head for acceptance. The following historical records support the individual checks in this ledger.

- [Run 51711736111](https://github.com/Yoruxyv/PixelForge/actions/runs/51711736111), validation artifact 17819458461, merge `14d3d943654c`, passed the original rehearsal including dashboard captures and PDF.
- [Run 51759658404](https://github.com/Yoruxyv/PixelForge/actions/runs/51759658404), validation artifact 17838038813, merge `a2442e635fe1`, passed the application gates, Compose, scan, archive check, browser transitions and HPA. The final dashboard assertion failed. The baseline and load queries are usable, but both dashboard captures were blank below the toolbar. Exclude those images. The follow-up scopes exporter health to current Pods, saves queries before checking them and verifies captured pixels across all ten panels. Use the new run for the updated dashboard and generated PDF.

Paths below are relative to the repository or the validation artifact for that run. A VERIFIED result is scoped to the cited execution. A later revision must pass its own checks. Use revision.txt to identify the tested synthetic merge, run.txt for the workflow URL, and the PR for the branch head. Preserve the original archive privately before the 30-day expiry. Do not mix samples from different runs.

| Group and requirement | Implementation | Execution evidence or outstanding proof | Status |
|---|---|---|---|
| 1 • Browser-based application with stored reads and writes | frontend/src/app/routing/smartEdit.routes.js, backend/repository/usage_repo.py | app-baseline.png, traffic.json, cluster.log write/read and seeded API response in probes.jsonl | VERIFIED |
| 1 • Multi-container web, API and database, environment and volume | compose.yaml, both Dockerfiles, scripts/operations/compose.sh | compose.log service startup, changed database container ID, same volume and matching row | VERIFIED |
| 1 • Confidential backup and restore | scripts/operations/compose.sh, docs/OPERATIONS.md | compose.log comparison after isolated restore. The dump stays in private temporary storage | VERIFIED |
| 2 • Kubernetes Deployment, StatefulSet, Service, ConfigMap, Secret and health probes | deploy/kubernetes, scripts/operations/bootstrap.sh | cluster.log server validation and rollouts, status.txt, probes.jsonl | VERIFIED |
| 2 • Browser access, at least two web Pods | deploy/kubernetes/frontend.yaml, frontend/scripts/observe.mjs | app-baseline.png, before.txt, hpa.log and browser video | VERIFIED |
| 2 • Dynamic PV and PVC persist data across PostgreSQL Pod deletion | deploy/kubernetes/database.yaml, scripts/operations/usage.py | volumes.txt, status.txt, cluster.log changed Pod UID, unchanged binding and count, recovered.txt | VERIFIED |
| 2 • Diagnose symptoms, identify cause, repair and retest | scripts/operations/cluster.sh diagnose, docs/OPERATIONS.md | fault.log failed HTTP and empty endpoints, selector repair, populated endpoints and successful read | VERIFIED |
| 3 • Controller replaces deleted application Pod | scripts/operations/reliability.sh | before.txt vs after.txt, events.txt, readiness and HTTP samples | VERIFIED |
| 3 • HPA minimum two, maximum six, CPU request, limit, target and automatic rise and fall | deploy/kubernetes/frontend.yaml, scripts/operations/load.go | hpa.log, scaling.txt, load.log and dashboard captures. No manual replica changes | VERIFIED |
| 3 • Distinct images, rolling update, undo and restore | scripts/operations/stage-assets.mjs, frontend/scripts/transition.mjs | references.txt, cluster.log runtime IDs, forward.json, undo.json and restore.json with editor exports | VERIFIED |
| 3 • Web access through disruptions | scripts/operations/probe.mjs | http.log, availability.json, replacement.json. Frontend success is separate from temporary API failures | VERIFIED |
| 4 • Code change, tests, build, image tags, scan and archive integrity | .github/workflows/quality.yml, scripts/operations/scan.sh | Quality job results, images.txt, archive.txt, frontend.txt, backend.txt | VERIFIED |
| 4 • Push to registry and give accessible image links | publish job, docs/DELIVERY.md | Needs authorized master, package access, both version pages and matching pulled digests | BLOCKED |
| 4 • Deploy published images and verify complete CD pipeline | deploy job, scripts/operations/cluster.sh | Needs successful publication, fresh-node digest pull and delivery artifact. Local images used for PR | IMPLEMENTED BUT UNVERIFIED |
| 4 • Protect credentials | bootstrap.sh, cluster.sh, scoped workflow permissions | No registry token on PR. Trusted login, pull-secret lifecycle and log review remain pending | IMPLEMENTED BUT UNVERIFIED |
| 4 • Prometheus scrapes, PromQL, Grafana datasource and at least four useful panels | deploy/monitoring, frontend/scripts/observe.mjs | targets-*.json and queries-*.json via Grafana, dashboard-*.png for Pod readiness, CPU, memory, request rate, error rate, latency and health | VERIFIED |
| 4 • Interpret results | docs/OPERATIONS.md and report.html | Compare queries-baseline.json, queries-load.json and queries-recovery.json with hpa.log and client counts below | VERIFIED |
| 5 • Source, container definitions, configuration, README and repository link | [PixelForge](https://github.com/Yoruxyv/PixelForge), README.md, docs/OPERATIONS.md, workflow and deploy directories | Links workflow and execution of the referenced images and manifests | VERIFIED |
| 5 • PDF and test evidence including dashboard, healing and HPA | docs/uas/report.html, frontend/scripts/report.mjs | PixelForge-UAS.pdf, raw logs, screenshots and short browser recordings in validation artifact | VERIFIED |
| 5 • Optional local Windows reproduction | scripts/windows/minikube.ps1, docs/MINIKUBE.md | Requires the owner's Windows 11 execution in pixelforge-uas. Parsing alone cannot confirm execution | IMPLEMENTED BUT UNVERIFIED |
| 5 • Team of 3–4, identity, roles and individual understanding | docs/uas/walkthrough.md | Confirm real members, record actual contributions and demonstrate personal understanding | REQUIRES HUMAN ACTION |
| 5 • Clear narrated public 12–15 minute video, readable application and terminal | walkthrough.md covers all eleven required segments | Record, narrate, upload, test lecturer access and add public URL to report | REQUIRES HUMAN ACTION |
| 5 • Submit through UAS channel and meet assessment threshold | Teams, week 16 | Add confirmed registry links and successful CD proof, submit the final materials. The lecturer determines the minimum overall mark of 50 and any remediation | REQUIRES HUMAN ACTION |

## Observations

During the first hardening run 1,352 homepage and 675 direct API liveness samples succeeded. The Service returned 15 HTTP 502s on API health and three on usage during database replacement. Direct readiness returned 503 twelve times and the seeded usage endpoint returned 503 six times. Recovery from the first failed API health sample took 7.531 s. All probes had observed success 9.588 s after deletion began, with unchanged API identity and usage. There was a real interruption in database-backed service.

All three transitions exercised both image versions. Twelve additional browser sessions under load completed 12 documents, 144 scripts, 24 stylesheets and 12 editor exports. The manifest client separately completed 1,077,543 reads without errors. CPU reached 426% of the Nginx request and the HPA observed 2 → 6 → 4 → 2. Grafana reported 6,075.2 Nginx requests/s during load, including monitoring traffic. These are single-run observations, not service-level guarantees.

The [earlier run](https://github.com/Yoruxyv/PixelForge/actions/runs/51711736111) recorded 1,110 successful homepage samples and 1,078,806 successful manifest reads. Two HTTP 502 responses were logged on retries after database replacement. It did not continuously sample API availability or exercise old browser tabs, so its counts cannot quantify a change in outage duration.

## Assemble a submission

Use [the runbook](../OPERATIONS.md), [delivery checklist](../DELIVERY.md), [Windows guide](../MINIKUBE.md) and [Indonesian narration](walkthrough.md). Preserve the ZIP for the reviewed run. With its files extracted into a clean evidence directory and locked frontend dependencies and Chromium installed, run `node frontend/scripts/report.mjs` from the root. This produces a PDF and editable HTML with the same measurements. Update [report.html](report.html) with confirmed human details before rendering the submission. Export reviewed sources with `git archive --format=zip --output=../PixelForge-source.zip HEAD`. Include the two Dockerfiles, Compose, manifests, CI, monitoring, README, PDF, matched logs, links, screenshots and recordings. Review every archive for private files.
