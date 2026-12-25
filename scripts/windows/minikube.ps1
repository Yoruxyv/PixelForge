#requires -Version 7.3
# Run in a new pwsh -NoProfile -File process. No changes to the default kubeconfig.
[CmdletBinding(DefaultParameterSetName='Verify')]
param(
    [Parameter(ParameterSetName='Cleanup', Mandatory)][switch]$Cleanup,
    [Parameter(ParameterSetName='Access', Mandatory)][switch]$Access,
    [Parameter(ParameterSetName='Verify')][string]$PreviousRevision = 'HEAD^1',
    [Parameter(ParameterSetName='Verify')][switch]$NoBrowser
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$profileName = 'pixelforge-uas'
$stateDir = Join-Path $env:LOCALAPPDATA 'PixelForge\pixelforge-uas'
$owner = Join-Path $stateDir 'owner.txt'
$env:KUBECONFIG = Join-Path $stateDir 'config'
$env:PF_CONTEXT = $profileName
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$ports = @{backend='18082:8000'; grafana='13000:3000'; prometheus='19090:9090'}
$forwarders = @()
function Invoke-Cluster {
    & kubectl --context $profileName -n pixelforge @args
    if ($LASTEXITCODE) { throw "kubectl failed ($LASTEXITCODE)" }
}
function Invoke-Profile {
    & minikube -p $profileName @args
    if ($LASTEXITCODE) { throw "minikube failed ($LASTEXITCODE)" }
}
function New-Password {
    $bytes = [byte[]]::new(24)
    [Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
    return [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
}
function Start-Forwards {
    foreach ($name in $ports.Keys) {
        $port = [int]$ports[$name].Split(':')[0]
        if ($Access -and (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue)) {
            throw "Local port $port is already in use. Check the running forwards before using -Access."
        }
        $process = Start-Process kubectl -ArgumentList @('--context',$profileName,'-n','pixelforge',
            'port-forward','--address=127.0.0.1',"deployment/$name",$ports[$name]) -PassThru -WindowStyle Hidden
        $script:forwarders += $process
        for ($i = 0; $i -lt 30; $i++) {
            if ($process.HasExited) { throw "Port forward failed for $name" }
            if (Get-NetTCPConnection -LocalPort $port -State Listen -OwningProcess $process.Id -ErrorAction SilentlyContinue) { break }
            Start-Sleep 1
        }
        if ($i -eq 30) { throw "Port $port unavailable" }
    }
}
function Open-Dashboards {
    foreach ($url in 'http://127.0.0.1:18081/', 'http://127.0.0.1:19090/targets',
        'http://127.0.0.1:13000/d/pixelforge/pixelforge-operations') {
        Write-Host $url
        if (!$NoBrowser) { Start-Process $url }
    }
    Write-Host 'Grafana login is admin. See docs/MINIKUBE.md for private password retrieval.'
}
function Get-Frontend {
    (Invoke-Cluster get pods -l app=frontend -o json | ConvertFrom-Json).items | Where-Object {
        !$_.metadata.deletionTimestamp -and ($_.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' })
    }
}
function Get-Scaling([string]$phase) {
    $h = (Invoke-Cluster get hpa frontend -o json | ConvertFrom-Json).status
    $cpu = $h.currentMetrics.containerResource.current.averageUtilization
    $count = @(Get-Frontend).Count
    $desired = $h.desiredReplicas
    "$(Get-Date -Format o) $phase cpu=$cpu desired=$desired ready=$count" | Tee-Object -FilePath evidence/hpa.log -Append | Out-Host
    if ($desired -gt 6 -or $count -gt 6) { throw 'Unexpected replica count' }
    return @{Stable=($null -ne $cpu -and $cpu -lt 60 -and $count -eq 2 -and $desired -eq 2)
             Crossed=($cpu -gt 60); Scaled=($count -gt 2 -and $desired -gt 2)}
}
function Wait-Baseline([string]$phase) {
    $stable = 0
    for ($i = 0; $i -lt 60; $i++) {
        if ((Get-Scaling $phase).Stable) { $stable++ } else { $stable = 0 }
        if ($stable -ge 3) { return }
        Start-Sleep 6
    }
    throw "No stable two-replica $phase"
}
function Save-Dashboard([string]$phase) {
    $env:GRAFANA_PASSWORD = $grafana
    try { node frontend/scripts/observe.mjs $phase }
    finally { Remove-Item Env:GRAFANA_PASSWORD -ErrorAction SilentlyContinue }
}
function Get-Binding {
    $pvc = Invoke-Cluster get pvc data-db-0 -o json | ConvertFrom-Json
    if ($pvc.status.phase -ne 'Bound') { throw 'Claim is not bound' }
    return "$($pvc.metadata.uid)/$($pvc.spec.volumeName)"
}
function Wait-Deployment([string]$resource) {
    Invoke-Cluster rollout status $resource --timeout=300s
}
if (!$IsWindows -or $PSVersionTable.PSVersion -lt [version]'7.3') { throw 'Use Windows PowerShell Core 7.3 or newer' }
foreach ($cmd in 'docker','kubectl','minikube') { Get-Command $cmd -ErrorAction Stop | Out-Null }
if ([int64](docker info --format '{{.MemTotal}}') -lt 6442450944 -or [int](docker info --format '{{.NCPU}}') -lt 4) {
    if (!$Cleanup -and !$Access) { throw 'Allocate at least 4 CPUs and more than 6 GiB to Docker Desktop' }
}
if ((docker info --format '{{.OSType}}') -ne 'linux') { throw 'Start Docker Desktop with Linux containers' }
if ($env:MINIKUBE_HOME -or $env:MINIKUBE_ACTIVE_DOCKERD) { throw 'Use a fresh shell with the standard Minikube home and host Docker daemon' }
if ($Cleanup -or $Access) {
    if (!(Test-Path $owner) -or !(Test-Path $env:KUBECONFIG)) { throw 'Missing private profile ownership record' }
    $uid = Invoke-Cluster get namespace kube-system -o 'jsonpath={.metadata.uid}'
    if (!$uid -or $uid -ne (Get-Content $owner -Raw).Trim()) { throw 'Cluster identity mismatch' }
    if ($Cleanup) {
        Invoke-Profile delete
        Remove-Item -LiteralPath $owner,$env:KUBECONFIG -ErrorAction SilentlyContinue
    } else {
        Start-Forwards
        Open-Dashboards
    }
    return
}
foreach ($cmd in 'git','tar','node','npm.cmd') { Get-Command $cmd -ErrorAction Stop | Out-Null }
if ([version](node -p 'process.versions.node') -lt [version]'22.12.0') { throw 'Install Node 22.12+ or 24' }
if ((Test-Path $owner) -or (Test-Path $env:KUBECONFIG) -or (Test-Path "$HOME/.minikube/profiles/$profileName") -or
    (docker ps -aq --filter "name=^/$profileName$")) { throw 'Refusing to reuse an existing profile. Check docs/MINIKUBE.md.' }
foreach ($port in 18081,18082,13000,19090) {
    $socket = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $port)
    try { $socket.Start() } finally { $socket.Stop() }
}
$work = Join-Path $stateDir ([datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ'))
New-Item -ItemType Directory "$work/evidence" -Force | Out-Null
$env:ASSET_REVISION = git -C $root rev-parse HEAD
$old = git -C $root rev-parse --verify --end-of-options "$PreviousRevision^{commit}"
if ($old -eq $env:ASSET_REVISION) { throw 'Choose a different previous revision' }
$env:FRONTEND = "pixelforge/frontend:$env:ASSET_REVISION"
$env:BACKEND = "pixelforge/backend:$env:ASSET_REVISION"
$env:PREVIOUS = "pixelforge/frontend:$old"
Push-Location $work
Start-Transcript -Path evidence/session.log
try {
    git -C $root archive --format=tar --output="$work/current.tar" HEAD
    git -C $root archive --format=tar --output="$work/old.tar" $old frontend
    tar -xf current.tar
    New-Item -ItemType Directory previous | Out-Null
    tar -xf old.tar -C previous
    Remove-Item current.tar,old.tar
    Copy-Item frontend/Dockerfile,frontend/nginx.conf previous/frontend -Force
    "$env:PREVIOUS`n$env:FRONTEND`n$env:BACKEND" | Set-Content evidence/references.txt
    $env:ASSET_REVISION | Set-Content evidence/revision.txt
    if (!(Test-Path frontend/package-lock.json) -or !(Test-Path previous/frontend/package-lock.json)) {
        throw 'Missing frontend build inputs in current or prior revision'
    }
    npm.cmd --prefix frontend ci --no-audit --no-fund
    node frontend/node_modules/playwright/cli.js install chromium
    Invoke-Profile start --driver=docker --cpus=4 --memory=6144 --ports=127.0.0.1:18081:30081 --addons=metrics-server
    Invoke-Cluster get namespace kube-system -o 'jsonpath={.metadata.uid}' | Set-Content $owner
    Invoke-Cluster get storageclass
    Invoke-Cluster get nodes
    foreach ($dir in 'previous/frontend','frontend') {
        $revision = if ($dir -eq 'frontend') { $env:ASSET_REVISION } else { $old }
        (Get-Content "$dir/Dockerfile" -Raw).Replace('ARG ASSET_REVISION=',"ARG ASSET_REVISION=$revision") |
            Set-Content "$dir/Dockerfile" -NoNewline
        Invoke-Profile image build -t "pixelforge/frontend:$revision" $dir
    }
    Invoke-Profile image build -t $env:BACKEND backend
    Copy-Item scripts/operations/load.Dockerfile scripts/operations/Dockerfile
    Invoke-Profile image build -t pixelforge/load:local scripts/operations
    Invoke-Cluster apply -f deploy/kubernetes/namespace.yaml
    Stop-Transcript
    $appPassword = New-Password
    $grafana = New-Password
    $secrets = @{
        database=@{admin=(New-Password); app=$appPassword}
        'api-db'=@{url="postgresql://pixelforge:$appPassword@db:5432/pixelforge"}
        grafana=@{password=$grafana}
    }
    foreach ($name in $secrets.Keys) {
        @{apiVersion='v1';kind='Secret';metadata=@{name=$name};stringData=$secrets[$name]} |
            ConvertTo-Json -Depth 5 -Compress | kubectl --context $profileName -n pixelforge create -f -
    }
    Start-Transcript -Path evidence/session.log -Append
    # The loopback-only lab has a self-signed kubelet certificate.
    (Get-Content deploy/monitoring/prometheus.yml -Raw) -replace 'ca_file: .*','insecure_skip_verify: true' |
        Set-Content deploy/monitoring/prometheus.yml
    $manifest = (Invoke-Cluster kustomize deploy/monitoring) -join "`n"
    $manifest.Replace('pixelforge/frontend:local',$env:PREVIOUS).Replace('pixelforge/backend:local',$env:BACKEND) |
        Set-Content rendered.yaml
    Invoke-Cluster apply --dry-run=server --validate=strict -f rendered.yaml
    Invoke-Cluster apply -f rendered.yaml
    '{"spec":{"type":"NodePort","ports":[{"port":8080,"nodePort":30081}]}}' | Set-Content service.json
    Invoke-Cluster patch service frontend --type=merge --patch-file service.json
    foreach ($item in 'statefulset/db','deploy/backend','deploy/frontend','deploy/state','deploy/prometheus','deploy/grafana') {
        Wait-Deployment $item
    }
    Invoke-Cluster wait deploy/frontend '--for=jsonpath={.status.availableReplicas}=2' --timeout=180s
    Start-Forwards
    Open-Dashboards
    $binding = Get-Binding
    $db = Invoke-Cluster get pod db-0 -o 'jsonpath={.metadata.uid}'
    Get-Content scripts/operations/usage.py -Raw | kubectl --context $profileName -n pixelforge exec -i deploy/backend -- python - write 127.0.0.1:upscale
    $monitor = Start-Process node -ArgumentList 'scripts/operations/probe.mjs' -WindowStyle Hidden -PassThru -RedirectStandardOutput evidence/probe.log -RedirectStandardError evidence/probe-errors.log
    for ($i=0; $i -lt 250 -and !(Test-Path evidence/recovered.txt); $i++) {
        if ($monitor.HasExited) { throw 'Recovery probe failed. Inspect probe-errors.log.' }
        Start-Sleep 1
    }
    $newDb = Invoke-Cluster get pod db-0 -o 'jsonpath={.metadata.uid}'
    if (!(Test-Path evidence/recovered.txt) -or $newDb -eq $db -or (Get-Binding) -ne $binding) { throw 'Database persistence verification failed' }
    "DB $db -> $newDb claim/PV $binding" | Tee-Object evidence/storage.txt
    Get-Content scripts/operations/usage.py -Raw | kubectl --context $profileName -n pixelforge exec -i deploy/backend -- python - read 127.0.0.1:upscale
    Wait-Baseline baseline
    $before = @(Get-Frontend)
    $before.metadata.uid | Set-Content evidence/before.txt
    Invoke-Cluster delete pod $before[0].metadata.name --timeout=90s
    Wait-Deployment deploy/frontend
    $after = @(Get-Frontend)
    $after.metadata.uid | Set-Content evidence/after.txt
    if ($after.Count -ne 2 -or !($after.metadata.uid | Where-Object { $_ -notin $before.metadata.uid })) { throw 'No replacement Pod' }
    node scripts/operations/stage-assets.mjs $env:PREVIOUS $env:FRONTEND | Set-Content patch.json
    Invoke-Cluster patch deploy frontend --patch-file patch.json
    Wait-Deployment deploy/frontend
    foreach ($step in 'forward','undo','restore') {
        node frontend/scripts/transition.mjs $step
        Invoke-Cluster get pods -l app=frontend -o 'custom-columns=NAME:.metadata.name,ID:.status.containerStatuses[*].imageID' |
            Tee-Object "evidence/$step.txt"
    }
    Wait-Baseline baseline
    Start-Sleep 25
    Save-Dashboard baseline
    Invoke-Cluster create -f scripts/operations/minikube-load.yaml
    New-Item evidence/loading -ItemType File | Out-Null
    $traffic = Start-Process node -ArgumentList 'frontend/scripts/transition.mjs traffic' -WindowStyle Hidden -PassThru -RedirectStandardOutput evidence/traffic.log -RedirectStandardError evidence/traffic-errors.log
    $crossed = $scaled = $captured = $false
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt 260) {
        $sample = Get-Scaling load
        if ($sample.Crossed) { $crossed = $true }
        if ($crossed -and $sample.Scaled) { $scaled = $true }
        if (!$captured -and $watch.Elapsed.TotalSeconds -gt 95) {
            Save-Dashboard load
            $captured = $true
        }
        $job = (Invoke-Cluster get job frontend-load -o json | ConvertFrom-Json).status
        if ($job.failed -or $job.succeeded) { break }
        Start-Sleep 5
    }
    Remove-Item evidence/loading
    Invoke-Cluster logs job/frontend-load | Tee-Object evidence/load.log
    if (!$job.succeeded -or !$scaled -or !$captured) { throw 'Missing automatic CPU crossing, scale-up or successful load' }
    if (!$traffic.WaitForExit(45000) -or $traffic.ExitCode) { throw 'Browser workload failed' }
    Wait-Baseline recovery
    Start-Sleep 35
    Save-Dashboard recovery
    New-Item evidence/stop -ItemType File | Out-Null
    if (!$monitor.WaitForExit(20000) -or $monitor.ExitCode) { throw 'Availability gates failed' }
    Invoke-Cluster describe hpa frontend | Set-Content evidence/scaling.txt
    Invoke-Cluster top pods | Set-Content evidence/resources.txt
    Write-Host 'Acceptance passed. Keep the profile for inspection or use -Cleanup.'
} finally {
    if ($monitor -and !$monitor.HasExited) { New-Item evidence/stop -ItemType File -Force | Out-Null }
    if ($traffic -and !$traffic.HasExited) { $traffic.Kill() }
    if (Test-Path $owner) {
        try {
            Invoke-Cluster get pods,pvc,pv,svc,hpa -o wide | Set-Content evidence/status.txt
            Invoke-Cluster get events --sort-by=.metadata.creationTimestamp | Set-Content evidence/events.txt
        } catch { Write-Warning 'Could not capture final Kubernetes status' }
    }
    Write-Host "Review $work\evidence before sharing. Keep the private kubeconfig outside all archives."
    Stop-Transcript -ErrorAction SilentlyContinue
    Pop-Location
}
