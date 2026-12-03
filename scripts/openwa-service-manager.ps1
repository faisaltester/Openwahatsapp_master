# OpenWA Background Service Manager
# Cleanly handles background start, stop, restart, and status reporting
param (
    [Parameter(Position = 0)]
    [ValidateSet("start", "stop", "status", "restart")]
    [string]$Action = "status"
)

# Resolve project root dynamically so this works on any computer / any folder path
if ($PSScriptRoot) {
    $RootDir = Split-Path -Parent $PSScriptRoot
} else {
    $RootDir = (Get-Item -Path $MyInvocation.MyCommand.Definition).Directory.Parent.FullName
}
$DataDir = Join-Path $RootDir "data"
$ApiLog = Join-Path $DataDir "service-api.log"
$ApiErr = Join-Path $DataDir "service-api-err.log"
$DashLog = Join-Path $DataDir "service-dashboard.log"
$DashErr = Join-Path $DataDir "service-dashboard-err.log"

# Ensure data directory exists
if (-not (Test-Path $DataDir)) {
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
}

function Test-PortListening ([int]$Port) {
    try {
        $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
        if ($null -ne $conn) { return $true }
    } catch {}
    # The Windows TCP table does not always list a live listener; confirm with a real connect.
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync('127.0.0.1', $Port)
        return ($task.Wait(1000) -and $client.Connected)
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-ProcessByPort ([int]$Port) {
    try {
        $conns = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
        if ($conns.Count -gt 0) {
            $targetPid = $conns[0].OwningProcess
            return Get-Process -Id $targetPid -ErrorAction SilentlyContinue
        }
    } catch {}
    return $null
}

function Start-Services {
    Write-Host ""
    Write-Host "==================================================" -ForegroundColor Cyan
    Write-Host "          OpenWA Local Service Manager             " -ForegroundColor Cyan
    Write-Host "==================================================" -ForegroundColor Cyan

    # 1. Start OpenWA Backend API (Port 2785)
    if (Test-PortListening 2785) {
        Write-Host " [OK] OpenWA API Gateway already active on port 2785." -ForegroundColor Green
    } else {
        Write-Host " [..] Starting OpenWA API Gateway (Port 2785)..." -ForegroundColor Yellow
        $apiParams = @{
            FilePath = "node.exe"
            ArgumentList = "`"$(Join-Path $RootDir 'dist\main.js')`""
            WorkingDirectory = $RootDir
            RedirectStandardOutput = $ApiLog
            RedirectStandardError = $ApiErr
            WindowStyle = "Hidden"
        }
        $env:NODE_COMPILE_CACHE = Join-Path $DataDir "node-compile-cache"
        $existingApi = Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" |
            Where-Object { $_.CommandLine -like "*$RootDir*dist*main.js*" }
        if (-not $existingApi) { Start-Process @apiParams }

        # Wait for cold module loading before exposing the dashboard.
        $waitCount = 0
        while (-not (Test-PortListening 2785) -and $waitCount -lt 300) {
            Start-Sleep -Seconds 1
            $waitCount++
        }

        if (Test-PortListening 2785) {
            Write-Host " [OK] OpenWA API Gateway is now listening on port 2785." -ForegroundColor Green
        } else {
            Write-Error "API startup timed out. Check data\service-api.log."
            exit 1
        }
    }

    try {
        $health = Invoke-RestMethod -Uri "http://127.0.0.1:2785/api/health/ready" -TimeoutSec 10
        if ($health.status -ne 'ok') { throw 'API health check failed' }
    } catch {
        Write-Error "API is not healthy: $_"
        exit 1
    }

    # 2. Serve the prebuilt Dashboard and embedded Bulk workspace (Port 2886)
    if (Test-PortListening 2886) {
        Write-Host " [OK] Core Dashboard already active on port 2886." -ForegroundColor Green
    } else {
        Write-Host " [..] Starting Core Dashboard (Port 2886)..." -ForegroundColor Yellow
        $viteBin = Join-Path $RootDir "dashboard\node_modules\vite\bin\vite.js"
        $dashDir = Join-Path $RootDir "dashboard"
        
        if (-not (Test-Path (Join-Path $dashDir 'dist\index.html'))) {
            Write-Error "Dashboard build missing. Run npm run dashboard:build."
            exit 1
        }
        $dashParams = @{
            FilePath = "node.exe"
            ArgumentList = "`"$viteBin`" preview --host 127.0.0.1 --port 2886 --strictPort"
            WorkingDirectory = $dashDir
            RedirectStandardOutput = $DashLog
            RedirectStandardError = $DashErr
            WindowStyle = "Hidden"
        }
        Start-Process @dashParams
        # Vite preview can take several seconds on a cold start; poll instead of a fixed 2s sleep.
        $dashWait = 0
        while (-not (Test-PortListening 2886) -and $dashWait -lt 60) {
            Start-Sleep -Seconds 1
            $dashWait++
        }
        if (Test-PortListening 2886) {
            Write-Host " [OK] Core Dashboard live on http://127.0.0.1:2886/" -ForegroundColor Green
        } else {
            Write-Error "Dashboard failed to start. Check data\service-dashboard-err.log."
            exit 1
        }
    }

    Write-Host ""
    Write-Host "All OpenWA components are ready!" -ForegroundColor Cyan
    Write-Host " -> OpenWA Core Dashboard:   http://127.0.0.1:2886/" -ForegroundColor White
    Write-Host " -> Bulk Campaign Workspace: http://127.0.0.1:2886/bulk/" -ForegroundColor White
    Write-Host " -> OpenWA API Gateway Docs: http://127.0.0.1:2785/api/docs" -ForegroundColor White
    Write-Host "==================================================" -ForegroundColor Cyan
    Write-Host ""
}

function Stop-Services {
    Write-Host ""
    Write-Host "[OpenWA Service Manager] Stopping background services..." -ForegroundColor Yellow

    $ports = @(2886, 2785)
    foreach ($p in $ports) {
        $proc = Get-ProcessByPort $p
        if ($proc) {
            Write-Host " Stopping process PID $($proc.Id) (Port $p)..." -ForegroundColor Gray
            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        }
    }

    # Also stop OpenWA node processes that are alive but no longer own their port
    # (otherwise Start-Services sees them as "existing" and never relaunches).
    Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" |
        Where-Object { $_.CommandLine -like "*$RootDir*dist*main.js*" -or $_.CommandLine -like "*$RootDir*vite*preview*2886*" } |
        ForEach-Object {
            Write-Host " Stopping orphaned process PID $($_.ProcessId)..." -ForegroundColor Gray
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        }

    Start-Sleep -Seconds 1
    Write-Host "[OK] All OpenWA services stopped." -ForegroundColor Green
    Write-Host ""
}

function Get-ServiceStatus {
    Write-Host ""
    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host "              OpenWA Services Status                      " -ForegroundColor Cyan
    Write-Host "==========================================================" -ForegroundColor Cyan

    $services = @(
        @{ Name = "OpenWA API Gateway"; Port = 2785; Url = "http://127.0.0.1:2785/api/docs" },
        @{ Name = "OpenWA Dashboard + Bulk Workspace"; Port = 2886; Url = "http://127.0.0.1:2886/" }
    )

    foreach ($s in $services) {
        $isListening = Test-PortListening $s.Port
        $proc = Get-ProcessByPort $s.Port

        if ($isListening) {
            $pidStr = if ($proc) { $proc.Id } else { "Active" }
            $memMb = if ($proc) { [math]::Round($proc.WorkingSet64 / 1MB, 1) } else { "N/A" }
            Write-Host (" [ONLINE]  {0,-28} Port: {1,-5} PID: {2,-7} RAM: {3} MB" -f $s.Name, $s.Port, $pidStr, $memMb) -ForegroundColor Green
            Write-Host ("           URL: {0}" -f $s.Url) -ForegroundColor DarkGray
        } else {
            Write-Host (" [OFFLINE] {0,-28} Port: {1,-5} (Not Running)" -f $s.Name, $s.Port) -ForegroundColor Red
        }
    }

    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host ""
}

if ($Action -eq "start") {
    Start-Services
} elseif ($Action -eq "stop") {
    Stop-Services
} elseif ($Action -eq "restart") {
    Stop-Services
    Start-Sleep -Seconds 2
    Start-Services
} else {
    Get-ServiceStatus
}
