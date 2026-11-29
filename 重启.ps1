# 一键重启装扮抽卡（加载最新代码 + 自动拉起 ComfyUI）
$ErrorActionPreference = 'SilentlyContinue'
$APP  = Split-Path -Parent $MyInvocation.MyCommand.Path
$PIDF = Join-Path $APP 'data\server.pid'
$LOG  = Join-Path $APP 'data\restart.log'

function Trace([string]$m) {
    try { Add-Content -Path $LOG -Value ("{0} {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) -Encoding utf8 } catch {}
}
Trace '==== restart begin ===='

# 关掉旧服务（若在运行）
$old = $null
if (Test-Path $PIDF) {
    $t = (Get-Content $PIDF -Raw).Trim()
    if ($t -match '^\d+$') { $old = [int]$t }
}
if (-not $old) {
    $old = (Get-NetTCPConnection -LocalPort 8770 -State Listen -ErrorAction SilentlyContinue |
        Select-Object -First 1).OwningProcess
}
if ($old) {
    $proc = Get-Process -Id $old -ErrorAction SilentlyContinue
    if ($proc -and $proc.ProcessName -like 'python*') {
        Stop-Process -Id $old -Force -ErrorAction SilentlyContinue
        Trace "stopped old server pid=$old"
    }
}
Remove-Item $PIDF -Force -ErrorAction SilentlyContinue

# 等端口释放
for ($i = 0; $i -lt 20; $i++) {
    if (-not (Get-NetTCPConnection -LocalPort 8770 -State Listen -ErrorAction SilentlyContinue)) { break }
    Start-Sleep -Milliseconds 500
}

# 重新走启动脚本（内含 Ensure-Comfy：会拉起 ComfyUI 再启动服务与窗口）
Trace 'relaunching via 启动.ps1'
$startPs1 = Join-Path $APP '启动.ps1'
& powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $startPs1
Trace 'restart done'
Start-Sleep -Seconds 2
