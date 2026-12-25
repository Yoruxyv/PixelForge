# UAS acceptance and evidence ledger

Baseline on master `aae9a190` • RPS Pengembangan dan Operasi, Proyek UAS, five equally weighted criteria. Evidence paths refer to the matching Actions run artifact. A test definition alone cannot establish a pass.

| Requirement | Baseline and gap | Change | Verification and evidence | Status |
|---|---|---|---|---|
| 1. Web, Compose, environment, durable read/write | React/Nginx, API and PostgreSQL 17 with named volume. Root health and quota fallback can mask DB loss | Probe an actual DB connection and exercise UsageRepository | Browser, API, replacement container ID, same volume and row in compose.log | IMPLEMENTED AND VERIFIED |
| 1. Recovery | No restore test | Custom dump and isolated restore | Compare all usage rows in compose.log | IMPLEMENTED AND VERIFIED |
| 2. Workloads, network, config, secrets, probes, resources | Compose only | Kustomize, frontend replicas, single API, StatefulSet | Server validation, Ready counts, browser and API in cluster.log and app-baseline.png | IMPLEMENTED AND VERIFIED |
| 2. PV/PVC and database replacement | No cluster storage | Dynamic claim | Compare Pod UID, PV binding and usage after deletion in cluster.log | IMPLEMENTED AND VERIFIED |
| 2. Troubleshooting | No cluster exercise | Controlled fault, diagnosis and repair | Check endpoint recovery in fault.log | IMPLEMENTED AND VERIFIED |
| 3. Healing and availability | No controller test | Delete one frontend | Replacement UID, readiness, events and HTTP samples | IMPLEMENTED AND VERIFIED |
| 3. CPU HPA 2–6 | API jobs and locks local to process | Scale Nginx with real HTTP reads | Check target crossing, up and down, HPA events and request counts | IMPLEMENTED AND VERIFIED |
| 3. Update and rollback | No revision test | Rolling frontend replacement | Verify both images and HTTP during transitions | IMPLEMENTED AND VERIFIED |
| 4. Test, build, tag, scan | Quality gate covers lint, tests, build, E2E, typing and Lighthouse | Reuse gate and build both images | Quality summary, image IDs and scans | IMPLEMENTED AND VERIFIED |
| 4. Push, deploy, verify | No authorized publication path | Trusted master to GHCR and ephemeral kind | Published digests, successful pipeline URL and smoke test | BLOCKED |
| 4. Monitoring | No cluster telemetry | Prometheus, Grafana and provisioned panels | Targets, PromQL, dashboard and load comparison | IMPLEMENTED AND VERIFIED |
| 5. Sources and operational guide | Native and Compose documented | Add deployment, security, clean-up and troubleshooting | README, repository and runbook | IMPLEMENTED AND VERIFIED |
| 5. PDF, diagrams and evidence | No UAS package | Report source, render and evidence archive | Review PDF with matching revision and links | IMPLEMENTED AND VERIFIED |
| 5. Narrated video and team | Requires 3–4 students | Storyboard and speaking notes | Each member explains work, public 12–15 minute link and Teams submission | BLOCKED |

Status vocabulary: IMPLEMENTED AND VERIFIED, IMPLEMENTED BUT UNVERIFIED, BLOCKED, NOT APPLICABLE.

## Assemble the submission

Use the [operator guide](../OPERATIONS.md) and the [Indonesian storyboard](walkthrough.md). The [report source](report.html) prints on A4. From a clean checkout with the frontend lockfile installed and Playwright Chromium available, run `node frontend/scripts/report.mjs` at the repository root. It writes evidence/PixelForge-UAS.pdf and attaches matching dashboard screenshots when present. Only use one run's evidence at a time.

Export the reviewed commit with `git archive --format=zip --output=../PixelForge-source.zip HEAD`. It includes both Dockerfiles and ignore files, Compose, Kubernetes, workflows, telemetry configuration, test scripts, README, report and script. Include the validation and delivery artifacts separately. Confirm the archive excludes local credentials, raw backups and cluster configuration. Complete the names and roles of 3–4 members, verified image references, successful run links, public narrated video link and lecturer access check before submitting through the UAS channel in Teams.

## Measured acceptance

[Hosted run 51709602604](https://github.com/Yoruxyv/PixelForge/actions/runs/51709602604) on PR revision `6345fb67` passed Quality and the kind rehearsal. The tested merge was `a9bcf23fb6bb119c13bc0bf59abafe4ccf128975`. Download its validation artifact and check revision.txt before comparing these measurements. The next revision waits for the homepage hero before capturing screenshots and explicitly compares frontend runtime image IDs across rollback.

- Compose recreated the database and restored one matching usage row. Kubernetes replaced the database Pod while the same PV and claim remained Bound. Two HTTP 502 responses occurred on API retries during database recovery. No zero-downtime database guarantee is implied.
- The probe Service initially had no endpoints. After selector repair the API returned online. One frontend UID changed. The candidate rolled out, reverted and rolled forward. The independent Service sampler saw zero failures in 1,111 requests across the frontend tests.
- CPU peaked at 402% of the 50m request. The HPA event history recorded 2 → 6 → 2 and the load client reported 1,078,417 successes with no failures. Eight scrape targets were healthy under load, with about 5,952 HTTP requests/s from the Grafana query.
- The artifact contains a rendered report, dashboards, raw queries and three short browser recordings. A public narrated walkthrough and trusted registry run are separate deliverables.

## Evidence boundaries

- [First hosted run](https://github.com/Yoruxyv/PixelForge/actions/runs/51707127584) on PR head `74a789ac` passed the full application quality gate and Compose recreation/restore. The image scan failed. This is not a successful delivery run.
- [Second hosted run](https://github.com/Yoruxyv/PixelForge/actions/runs/51708665043) on head `0dfd9d4a` passed the same scan after runtime and dependency updates. Both frontend Pods became Ready and API reads worked. A candidate-only privacy assertion ran too early on the previous revision. Subsequent runs check that rule after each candidate rollout.
- Native rehearsal on the same implementation used PostgreSQL 16.2, Nginx 1.28.3, FastAPI and Chromium. The API stayed live during DB shutdown, readiness changed 204 → 503 → 204 and the restored usage row matched. The nginx exporter, Prometheus and Grafana returned a nonzero request rate and a higher reading after 80 actual manifest requests. These checks did not exercise Kubernetes controllers.
- The hosted workflow records the tested revision, images and run URL in the artifact. Review the latest attempt before promoting a revision. The master-only publisher is NOT APPLICABLE to pull requests. Registry delivery remains BLOCKED until an authorized master run succeeds.
