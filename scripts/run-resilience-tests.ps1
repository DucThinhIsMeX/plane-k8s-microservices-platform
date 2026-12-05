<#
.SYNOPSIS
    Chay kiem thu chiu tai k6 (de chung minh HPA Auto-scaling) va Chaos Self-healing Test.
#>
param(
    [string]$Namespace = "plane"
)

$ErrorActionPreference = "Stop"

$NlbHost = kubectl get ingress plane-ingress -n $Namespace -o jsonpath="{.status.loadBalancer.ingress[0].hostname}"
if (-not $NlbHost) {
    throw "Khong tim thay NLB Hostname cua plane-ingress!"
}
$TargetUrl = "http://$NlbHost"
Write-Host ">>> Target URL: $TargetUrl" -ForegroundColor Cyan

# Pull k6 image truoc de Docker khong ghi stderr khi chay Job
docker pull grafana/k6:latest 2>&1 | Out-Null

Write-Host "`n=== TRANG THAI HPA & PODS TRUOC TEST ===" -ForegroundColor Yellow
kubectl get hpa,pods -n $Namespace

Write-Host "`n=== 1. CHAY K6 LOAD TEST (90 giay, toi da 80 VUs) ===" -ForegroundColor Cyan
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Job = Start-Job -ScriptBlock {
    param($dir, $url)
    docker run --rm -e "TARGET_URL=$url" -v "${dir}:/scripts" grafana/k6:latest run /scripts/load-test-k6.js 2>&1
} -ArgumentList $ScriptDir, $TargetUrl

while ($Job.State -eq "Running") {
    Start-Sleep -Seconds 15
    Write-Host "`n--- Snapshot HPA luc $(Get-Date -Format 'HH:mm:ss') ---" -ForegroundColor DarkCyan
    kubectl get hpa -n $Namespace
}

$k6Out = Receive-Job -Job $Job -Wait
Remove-Job -Job $Job
$k6Out | ForEach-Object { Write-Host $_ }

Write-Host "`n=== TRANG THAI HPA & PODS SAU LOAD TEST ===" -ForegroundColor Yellow
kubectl get hpa -n $Namespace
kubectl get pods -n $Namespace -l 'app in (plane-api,plane-frontend)'
kubectl get events -n $Namespace --field-selector reason=SuccessfulRescale --sort-by='.lastTimestamp'

Write-Host "`n=== 2. CHAOS SELF-HEALING & ZERO-DOWNTIME TEST ===" -ForegroundColor Cyan
$victimPod = kubectl get pods -n $Namespace -l app=plane-api -o jsonpath="{.items[0].metadata.name}"
Write-Host ">>> Muc tieu xoa nong (Chaos Victim): $victimPod" -ForegroundColor Magenta

$probeJob = Start-Job -ScriptBlock {
    param($url)
    $ok = 0
    $fail = 0
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 30) {
        $code = curl.exe -s -o NUL -w "%{http_code}" --max-time 3 "$url/api/instances/"
        if ($code -eq "200") { $ok++ } else { $fail++ }
        Start-Sleep -Seconds 1
    }
    return [PSCustomObject]@{ Total = ($ok + $fail); HTTP200 = $ok; Failed = $fail }
} -ArgumentList $TargetUrl

Start-Sleep -Seconds 3
$delStart = Get-Date
Write-Host ">>> Dang xoa dot ngot pod $victimPod luc $($delStart.ToString('HH:mm:ss'))..." -ForegroundColor Red
kubectl delete pod $victimPod -n $Namespace --wait=false
kubectl rollout status deployment/plane-api -n $Namespace --timeout=120s
$delEnd = Get-Date
$recoverySec = [math]::Round(($delEnd - $delStart).TotalSeconds, 1)

$probeRes = Receive-Job -Job $probeJob -Wait
Remove-Job -Job $probeJob

Write-Host "`n=== KET QUA CHAOS SELF-HEALING TEST ===" -ForegroundColor Green
Write-Host ("Thoi gian Kubernetes tu tao & Ready lai Pod moi: {0}s" -f $recoverySec)
Write-Host ("Tong request ban lien tuc trong luc xoa Pod: {0} | Thanh cong (HTTP 200): {1} | Loi: {2}" -f $probeRes.Total, $probeRes.HTTP200, $probeRes.Failed)
