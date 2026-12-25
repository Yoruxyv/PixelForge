# Windows acceptance with Minikube

This optional rehearsal runs on Windows 11 with PowerShell Core 7.3+, Git, tar, kubectl, Minikube, Node 22.12+ (24 recommended), npm and Docker Desktop in Linux container mode. Allocate at least four CPUs and more than 6 GiB of memory to Docker, with disk space for builds. Keep ports 18081, 18082, 19090 and 13000 free. Use a private machine and a trusted checkout with its parent commit. Start Docker Desktop first. The first run needs internet access for pinned npm packages, Chromium and container images. No Go installation is required.

From the repository root in a new PowerShell session, check the commit and start the script. It uses Git archives, so working-tree edits and ignored secrets stay out of the images. The default comparison is the first parent. To compare with a particular earlier application, add `-PreviousRevision <commit>` using a trusted ancestor with a compatible frontend build.

```powershell
git log -2 --oneline
pwsh -NoProfile -File .\scripts\windows\minikube.ps1
```

The script reserves **pixelforge-uas** and refuses to take over an existing profile. It writes a private kubeconfig and the cluster UID to `%LOCALAPPDATA%\PixelForge\pixelforge-uas`. It creates a separate UTC-stamped work directory with an **evidence** subdirectory. A new attempt needs a clean profile. The default kubeconfig stays untouched. All commands below target the dedicated lab.

## Watch the rehearsal

The browser opens PixelForge on `http://127.0.0.1:18081/` through a Docker loopback mapping to the NodePort, Prometheus on `http://127.0.0.1:19090/targets` and Grafana on `http://127.0.0.1:13000/d/pixelforge/pixelforge-operations`. Port 18082 is a direct API diagnostic forward. Avoid sending extra API requests until the test finishes. Use `-NoBrowser` to skip opening tabs while retaining headless verification. For Grafana sign in as **admin**. In another private terminal outside any recording, copy the password and paste it only into the local login. Disable clipboard syncing/history before using these commands.

```powershell
$lab = Join-Path $env:LOCALAPPDATA 'PixelForge\pixelforge-uas'
$config = Join-Path $lab 'config'
$encoded = kubectl --kubeconfig $config --context pixelforge-uas -n pixelforge get secret grafana -o 'jsonpath={.data.password}'
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded)) | Set-Clipboard
Remove-Variable encoded
# After sign-in
Set-Clipboard -Value ' '
kubectl --kubeconfig $config --context pixelforge-uas -n pixelforge get pods,pvc,hpa -w=false
```

1. Follow **storage.txt** and **replacement.json**. The database Pod UID must change, the claim and volume stay bound, and the count stay one. Direct usage must show two remaining or an explicit outage. The public API may return 502 while it has no ready endpoint.
2. Compare **before.txt** and **after.txt**. A replacement frontend UID must appear automatically.
3. Check **forward.json**, **undo.json** and **restore.json**. Watch two image revisions and actual editor exports across each transition.
4. Check **hpa.log**, **scaling.txt** and **load.log**. A disposable Job runs the same bounded manifest client used on kind for three minutes. The HPA must exceed 60%, scale above two and return to two by itself. The upper bound is six. **traffic.json**, **api-load.json** and the three dashboard captures cover representative requests.
5. Review **session.log**, **probes.jsonl**, **availability.json**, events and status. Share only the reviewed evidence directory. Never include the kubeconfig, credentials, raw database dumps, node certificates or the work directory. Windows execution remains unverified until you run it and review the outputs.

A failure leaves the profile available for inspection. Check the Docker allocation, default StorageClass, `kubectl top pods`, APIService readiness, image pull events and port conflicts. If all three forwards closed, use `pwsh -NoProfile -File .\scripts\windows\minikube.ps1 -Access`. The isolated lab permits self-signed kubelet TLS for the local collector. Keep that exception out of shared clusters.

## Cleanup

This permanently removes only the lab profile and its data. Copy reviewed evidence first. The script compares the live kube-system UID with the recorded one and refuses a missing or different identity. The recorded work directories remain for review.

```powershell
pwsh -NoProfile -File .\scripts\windows\minikube.ps1 -Cleanup
```

After deletion the dedicated forwards exit when the cluster disconnects. If startup failed before ownership was recorded, inspect `minikube profile list` and Docker Desktop manually. Never force a cleanup of an unrecognized profile or use a global prune. For another attempt, resolve any conflict first.
