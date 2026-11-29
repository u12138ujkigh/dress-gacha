# 启动装扮抽卡 WebUI
$ErrorActionPreference = 'SilentlyContinue'
$APP   = Split-Path -Parent $MyInvocation.MyCommand.Path
$DATA  = Join-Path $APP 'data'
$LOG   = Join-Path $DATA 'server.log'
$PIDF  = Join-Path $DATA 'server.pid'
$LTRACE= Join-Path $DATA 'launch.log'
$URL   = 'http://127.0.0.1:8770'

function Trace([string]$m) {
    try { Add-Content -Path $LTRACE -Value ("{0} {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) -Encoding utf8 } catch {}
}
Trace '==== launch begin ===='

# ---- 环境变量大小写去重 ----
# Windows 系统代理（Clash 等）常同时注入 http_proxy/HTTP_PROXY 这类大小写不同的键。
# PowerShell 7 的 Start-Process 在构造子进程环境字典时会因大小写冲突抛
# ArgumentException（"字典中已添加关键字"），导致 server 与窗口都起不来 —— 这是
# "打不开"的根因。这里按大小写不敏感去重：保留首次出现的键，删除后出现的重复键，
# 值不变，因此代理仍然有效，只是不再有大小写重复的键。
try {
    $seen = @{}
    $dups = @()
    foreach ($k in @([System.Environment]::GetEnvironmentVariables('Process').Keys)) {
        $lo = $k.ToLowerInvariant()
        if ($seen.ContainsKey($lo)) { $dups += $k } else { $seen[$lo] = $k }
    }
    foreach ($k in $dups) {
        try { [System.Environment]::SetEnvironmentVariable($k, $null, 'Process') } catch {}
    }
    if ($dups.Count) { Trace ("env dedup removed: " + ($dups -join ', ')) }
} catch {}

if (-not (Test-Path $DATA)) { New-Item -ItemType Directory -Path $DATA | Out-Null }

# 原生窗口启动器：直接用无控制台的 pythonw。
# 注意：不要用 "& pythonw -c 'import webview'" 探测再读 $LASTEXITCODE —— 在
# 隐藏窗口/无控制台的 PowerShell 里 $LASTEXITCODE 有时是空的，会把可用的
# pythonw 误判成不可用，导致窗口起不来（打不开）。venv 存在就直接用。
$DESKTOP = Join-Path $APP 'desktop_window.py'
$VENV_PYW = 'C:\Users\ximu\.workbuddy\binaries\python\envs\default\Scripts\pythonw.exe'
$WEBVIEW_PY = $null
$WEBVIEW_IS_PYLAUNCHER = $false
if ((Test-Path $DESKTOP) -and (Test-Path $VENV_PYW)) {
    $WEBVIEW_PY = $VENV_PYW
} elseif (Test-Path $DESKTOP) {
    $WEBVIEW_PY = 'pyw'
    $WEBVIEW_IS_PYLAUNCHER = $true
}
Trace "desktop=$(Test-Path $DESKTOP) webview_py=$WEBVIEW_PY"

# 回退：Edge --app 模式，仅当没有原生窗口启动器时用
$EDGE = (Get-Command msedge.exe -ErrorAction SilentlyContinue).Source
if (-not $EDGE) {
    $candidates = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    )
    $EDGE = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
}

function Open-AppWindow {
    param([string]$Target)
    if ($WEBVIEW_PY) {
        if ($WEBVIEW_IS_PYLAUNCHER) {
            Start-Process -FilePath $WEBVIEW_PY -ArgumentList @('-3.13', "`"$DESKTOP`"") `
                -WorkingDirectory $APP -WindowStyle Hidden
        } else {
            Start-Process -FilePath $WEBVIEW_PY -ArgumentList @("`"$DESKTOP`"") `
                -WorkingDirectory $APP -WindowStyle Hidden
        }
        Trace 'opened native pywebview window'
        return
    }
    if ($EDGE) {
        Start-Process -FilePath $EDGE -ArgumentList @(
            "--app=$Target", '--no-first-run', '--no-default-browser-check',
            '--window-size=1280,900')
        Trace 'opened Edge app window (fallback)'
    } else {
        Start-Process $Target
    }
}

function Get-Listener {
    (Get-NetTCPConnection -LocalPort 8770 -State Listen -ErrorAction SilentlyContinue |
        Select-Object -First 1).OwningProcess
}

# ---------------------------------------------------------------------------
# 确保 ComfyUI 后端在线（出图依赖 127.0.0.1:8188）
# 抽卡只抽词不需要 ComfyUI，但出图会 POST /prompt 到 8188；如果 ComfyUI 没开，
# 点出图只会报 ConnectionRefusedError，看起来像"运行无效"。这里按需拉起后端，
# 参数与 Comfy Desktop 注入的一致。放在"already running"分支之前调用，确保
# 即使抽卡服务已在跑、只是 ComfyUI 关了，重新双击启动也能把它带起来。
# ---------------------------------------------------------------------------
function Ensure-Comfy {
    $install = 'E:\Comfy-Desktop\ComfyUI-Installs\ComfyUI'
    $py      = Join-Path $install 'ComfyUI\.venv\Scripts\python.exe'
    $yaml    = 'C:\Users\ximu\AppData\Roaming\Comfy Desktop\instance-model-paths\inst-1795255477536.yaml'
    $inDir   = 'E:\Comfy-Desktop\ComfyUI-Shared\input'
    $outDir  = 'E:\Comfy-Desktop\ComfyUI-Shared\output'
    $clog    = Join-Path $DATA 'comfy_backend.log'
    $url     = 'http://127.0.0.1:8188/system_stats'

    function Probe {
        # 绕过系统代理直连本机，避免 Clash 把 127.0.0.1 请求拦成 502。
        try {
            $req = [System.Net.HttpWebRequest]::Create($url)
            $req.Timeout = 2500
            $req.Proxy = $null
            $resp = $req.GetResponse()
            $code = [int]$resp.StatusCode
            $resp.Close()
            return ($code -eq 200)
        } catch { return $false }
    }

    if (Probe) { Trace 'comfy 8188 already online, skip'; return }
    Trace 'comfy 8188 offline, starting backend'
    if (-not (Test-Path $py)) { Trace "comfy python NOT FOUND: $py (出图将不可用)"; return }
    foreach ($envKey in @('HTTP_PROXY','HTTPS_PROXY','http_proxy','https_proxy')) {
        try { Remove-Item "env:$envKey" -ErrorAction SilentlyContinue } catch {}
    }
    # Start-Process -ArgumentList 传数组时会用空格拼接；含空格的路径（yaml 在
    # "Comfy Desktop"、input/output 在 "ComfyUI-Shared"）会被截断。必须手工拼成
    # 一个完整命令行字符串，用双引号包裹每个路径，才能正确传给 python.exe。
    $mainPy = Join-Path $install 'ComfyUI\main.py'
    $argStr = '-s "' + $mainPy + '" --enable-assets --enable-manager' +
              ' --extra-model-paths-config "' + $yaml + '"' +
              ' --input-directory "' + $inDir + '"' +
              ' --output-directory "' + $outDir + '"'
    try {
        Start-Process -FilePath $py -ArgumentList $argStr `
            -WorkingDirectory $install -WindowStyle Hidden `
            -RedirectStandardOutput $clog -RedirectStandardError "$clog.err"
        Trace 'comfy backend spawned'
    } catch {
        Trace ("comfy spawn FAILED: " + $_.Exception.Message); return
    }
    $comfyUp = $false
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Seconds 5
        if (Probe) {
            $comfyUp = $true
            Trace "comfy 8188 online after $((($i+1)*5))s"
            break
        }
    }
    if (-not $comfyUp) { Trace "comfy TIMEOUT, see $clog (出图将不可用)" }
}

# 无论抽卡服务是否已在跑，都先确保 ComfyUI 在线。
Ensure-Comfy

$existing = Get-Listener
if ($existing) {
    Trace "already running, listener=$existing"
    Open-AppWindow -Target $URL
    Start-Sleep -Seconds 2
    exit 0
}

Trace 'starting server.py'
# Hidden 避免 py.exe 弹出控制台黑框；stdout/stderr 重定向到日志便于诊断。
# 注意：PowerShell 7 下若环境变量存在大小写重复（如 http_proxy/HTTP_PROXY），
# Start-Process 会抛 ArgumentException 而静默失败 —— 脚本开头已做去重处理。
Start-Process -FilePath 'py' -ArgumentList '-3.13', 'server.py' `
    -WorkingDirectory $APP -WindowStyle Hidden `
    -RedirectStandardOutput $LOG -RedirectStandardError "$LOG.err"

# Wait for the port, then record the pid so the stop script targets this exact
# process rather than any python that happens to hold the port later.
$up = $false
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Milliseconds 500
    $p = Get-Listener
    if ($p) { $p | Out-File -FilePath $PIDF -Encoding ascii -NoNewline; $up = $true; break }
}
Trace "server up=$up pid=$(Get-Content $PIDF -Raw -ErrorAction SilentlyContinue)"

if ($up) {
    Open-AppWindow -Target $URL
} else {
    Trace "TIMEOUT, see $LOG"
}
Start-Sleep -Seconds 2
