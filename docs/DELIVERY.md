# Verifying PixelForge delivery

The [Quality workflow](../.github/workflows/quality.yml) separates four outcomes. A merged code change can trigger publication automatically. Obtain package-owner approval **before merging**. A green PR does not exercise a registry or authorize production.

| Path | Trigger and authority | What a successful run establishes |
|---|---|---|
| PR acceptance | PR to master, or manual Quality run from a non-master ref. Read-only contents token | Local image builds, Compose, scan, archive round trip, private pull configuration dry run and kind acceptance without registry login |
| Publication | Upstream `Yoruxyv/PixelForge` push to master or dispatch on master. Job `publish` has contents read and packages write | The scanned configurations reached both GHCR packages. Both digest pulls matched the expected image IDs on the publishing runner |
| Registry deployment | `deploy` depends on successful publication. Contents and packages read only | A fresh kind node pulled and ran the digest references, exercised browser rollback, HPA, DB recovery and dashboards |
| Persistent production | Outside this workflow | Requires a separate approved target, durable data recovery, secrets, TLS, network access controls and an operator-owned rollout |

## First authorized master run

1. Confirm the repository allows GitHub Actions and the pinned actions. Check package creation rights for the owner, workflow token restrictions and any existing packages' **Manage Actions access**. Grant this repository write access to publish both packages and read access to pull them. Existing unlinked packages may need an explicit grant. Keep visibility unchanged. No personal access token in workflow inputs or repository files.
2. Record the actual master commit, then inspect **Actions → Quality** for the push to that SHA. Dispatching Quality with **master** selected also publishes. Avoid concurrent dispatches as a new run for the same ref cancels an older one. Confirm **Links** separately.
3. Require **Frontend quality**, **Frontend E2E (Chromium)**, **Frontend Lighthouse Budget**, **Backend quality**, **Backend typing**, all three **Backend compatibility** jobs (3.11, 3.12, 3.13) and **Quality gate**. In **Verify container recovery and delivery** check Compose recreation, restore, both Trivy reports for fixable critical findings, the local save/load ID comparison and the uploaded image archive. The master run skips the local-image kind rehearsal and runs kind in deploy instead.
4. In **publish**, check the download used the originating artifact ID, SHA-256 validation and both config ID checks before login. Verify two successful pushes and digest pulls. Record the job summary mapping from immutable deployment reference to tag. Tags have the form `<master-sha>-<run-id>-<publish-attempt>`. Archive hashes, Docker config IDs, registry digests and runtime image IDs are different identifiers.
5. Inspect these **expected** destinations with the authorized account. Do not report a package URL as evidence until it actually resolves and the tag and digest are present.

| Package page | Reference format |
|---|---|
| `https://github.com/users/Yoruxyv/packages/container/package/pixelforge-frontend` | `ghcr.io/yoruxyv/pixelforge-frontend@sha256:<64 hex>` |
| `https://github.com/users/Yoruxyv/packages/container/package/pixelforge-backend` | `ghcr.io/yoruxyv/pixelforge-backend@sha256:<64 hex>` |

6. In **deploy** check **Pull published digests in a fresh ephemeral cluster**. The previous UI is built from the first parent with the current runtime. Only the two app Pod templates receive the namespaced pull secret. Match references.txt with the two published digests. Check events for pulls, cluster.log for Ready replicas and image identity changes, and both app and data checks in the [runbook](OPERATIONS.md). The deployment ends when the job deletes its kind cluster.
7. Save the master SHA, run and attempt URLs, two package version pages, tag/digest pairs, job summary and the matching `validation-<sha>-<attempt>` and `delivery-<sha>-<attempt>` artifacts. Attempts may differ after a partial rerun. Keep these for longer than the 30-day retention if needed. Keep the one-day images archive private to the workflow. Exclude credentials, registry configs, kubeconfig, database backups and raw secrets from shared evidence.

## Failure handling

- Stop on scan, transfer, checksum or config mismatch. Correct the cause and rebuild. Never substitute a locally rebuilt image in the publisher.
- For 403 or denied pushes, confirm the exact owner, repository package grant, job token permission and package association. A partial push can leave one tag. Do not promote or delete it automatically. Rerun failed jobs within one day using the original archive ID. After artifact expiry rerun all jobs on the approved revision.
- For a digest mismatch, stop delivery and compare the summary with registry metadata. For ImagePullBackOff check the read grant, exact digest and pull events. Rerun deploy if the published pair is already verified. The new job receives a fresh token and new cluster.
- On failed readiness or rollback, preserve the failed artifact and compare Pod events, availability timelines and the two asset trees. Rehearse the prior known-good digest using the staged procedure. A frontend undo only changes the Pod template. Coordinate any API, storage or schema recovery separately.
