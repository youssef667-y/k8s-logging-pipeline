$ErrorActionPreference = 'Stop'

$k8s = Join-Path (Split-Path $PSScriptRoot) 'k8s'
$requiredFiles = @('loki-s3.env', 'grafana-sns.env')
$grafanaPassword = Join-Path $k8s 'secrets\grafana-admin.env'

function Assert-Success($message) {
    if ($LASTEXITCODE -ne 0) { throw $message }
}

Write-Host '1/5 Checking the secret files'
foreach ($name in $requiredFiles) {
    if (-not (Test-Path (Join-Path $k8s "secrets\$name"))) {
        throw "Missing k8s\secrets\$name. The README explains how to create it."
    }
}
if (-not (Test-Path $grafanaPassword)) {
    $bytes = New-Object byte[] 16
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $password = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    Set-Content $grafanaPassword "GRAFANA_ADMIN_PASSWORD=$password" -Encoding ascii
    Write-Host "Created a new Grafana password in $grafanaPassword"
}

Write-Host '2/5 Waiting for Docker'
$deadline = (Get-Date).AddMinutes(3)
while ($true) {
    cmd /c 'docker info >nul 2>&1'
    if ($LASTEXITCODE -eq 0) { break }
    if ((Get-Date) -gt $deadline) { throw 'Docker is not running. Open Docker Desktop and try again.' }
    Start-Sleep -Seconds 5
}

Write-Host '3/5 Starting the cluster'
cmd /c 'minikube status -p logs >nul 2>&1'
if ($LASTEXITCODE -eq 0) {
    Write-Host 'The cluster is already running'
} else {
    minikube start -p logs --nodes 3 --driver docker --container-runtime containerd --cpus 2 --memory 2400 --keep-context
    Assert-Success 'minikube could not start the cluster.'
}
kubectl --context logs wait --for=condition=Ready nodes --all --timeout=5m
Assert-Success 'Some nodes are not ready.'

Write-Host '4/5 Applying the files and waiting for the pods. The first run downloads the images, which can take a while'
kubectl --context logs apply -k $k8s
Assert-Success 'kubectl could not apply the files.'
$workloads = @(
    @('logging', 'statefulset/loki'),
    @('logging', 'daemonset/alloy'),
    @('logging', 'deployment/grafana'),
    @('shop', 'deployment/checkout'),
    @('shop', 'deployment/payment')
)
foreach ($w in $workloads) {
    kubectl --context logs -n $w[0] rollout status $w[1] --timeout=30m
    Assert-Success "$($w[1]) is not ready."
}

Write-Host '5/5 Checking that logs reach Loki'
$query = [uri]::EscapeDataString('sum(count_over_time({namespace="shop"}[1m]))')
$url = "/api/v1/namespaces/logging/services/loki:3100/proxy/loki/api/v1/query?query=$query"
$deadline = (Get-Date).AddMinutes(3)
while ($true) {
    $answer = kubectl --context logs get --raw $url
    if ($LASTEXITCODE -eq 0) {
        $result = ($answer | ConvertFrom-Json).data.result
        if ($result) { break }
    }
    if ((Get-Date) -gt $deadline) { throw 'No logs reached Loki in 3 minutes.' }
    Start-Sleep -Seconds 5
}

Write-Host "Ready: Loki received $($result[0].value[1]) lines in the last minute."
Write-Host 'Open Grafana with: kubectl --context logs -n logging port-forward svc/grafana 3000:3000'
