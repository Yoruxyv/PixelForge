# UAS acceptance and evidence ledger

Baseline on master `aae9a190` • RPS Pengembangan dan Operasi, Proyek UAS, five equally weighted criteria. Evidence paths refer to the matching Actions run artifact. A test definition alone cannot establish a pass.

| Requirement | Baseline and gap | Change | Verification and evidence | Status |
|---|---|---|---|---|
| 1. Web, Compose, environment, durable read/write | React/Nginx, API and PostgreSQL 17 with named volume. Root health and quota fallback can mask DB loss | Probe an actual DB connection and exercise UsageRepository | Browser, API, replacement container ID, same volume and row in compose.log | BLOCKED |
| 1. Recovery | No restore test | Custom dump and isolated restore | Compare all usage rows in compose.log | BLOCKED |
| 2. Workloads, network, config, secrets, probes, resources | Compose only | Kustomize, frontend replicas, single API, StatefulSet | Server validation, Ready counts, browser and API in cluster.log and app.png | BLOCKED |
| 2. PV/PVC and database replacement | No cluster storage | Dynamic claim | Compare Pod UID, PV binding and usage after deletion in cluster.log | BLOCKED |
| 2. Troubleshooting | No cluster exercise | Controlled fault, diagnosis and repair | Check endpoint recovery in fault.log | BLOCKED |
| 3. Healing and availability | No controller test | Delete one frontend | Replacement UID, readiness, events and HTTP samples | BLOCKED |
| 3. CPU HPA 2–6 | API jobs and locks local to process | Scale Nginx with real HTTP reads | Check target crossing, up and down, HPA events and request counts | BLOCKED |
| 3. Update and rollback | No revision test | Rolling frontend replacement | Verify both images and HTTP during transitions | BLOCKED |
| 4. Test, build, tag, scan | Quality gate covers lint, tests, build, E2E, typing and Lighthouse | Reuse gate and build both images | Quality summary, image IDs and scans | BLOCKED |
| 4. Push, deploy, verify | No authorized publication path | Trusted master to GHCR and ephemeral kind | Published digests, successful pipeline URL and smoke test | BLOCKED |
| 4. Monitoring | No cluster telemetry | Prometheus, Grafana and provisioned panels | Targets, PromQL, dashboard and load comparison | BLOCKED |
| 5. Sources and operational guide | Native and Compose documented | Add deployment, security, clean-up and troubleshooting | README, repository and runbook | BLOCKED |
| 5. PDF, diagrams and evidence | No UAS package | Report source, render and evidence archive | Review PDF with matching revision and links | BLOCKED |
| 5. Narrated video and team | Requires 3–4 students | Storyboard and speaking notes | Each member explains work, public 12–15 minute link and Teams submission | BLOCKED |

Status vocabulary: IMPLEMENTED AND VERIFIED, IMPLEMENTED BUT UNVERIFIED, BLOCKED, NOT APPLICABLE.
