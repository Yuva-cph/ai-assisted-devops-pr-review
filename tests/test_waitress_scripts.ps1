#requires -Version 5.1

$ErrorActionPreference = 'Stop'
$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$scriptRoot = Join-Path $projectRoot 'scripts'
$metadataFile = Join-Path $projectRoot 'logs\waitress-instance.json'
$serverStarted = $false
$ownsMetadata = $false
$busyListener = $null
$controlLogFiles = @()

function Assert-Scenario {
    param(
        [Parameter(Mandatory)]
        [bool]$Condition,
        [Parameter(Mandatory)]
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Invoke-ControlScript {
    param(
        [Parameter(Mandatory)]
        [string]$Name,
        [string[]]$Arguments = @(),
        [string]$ScriptPathOverride
    )

    $scriptPath = if ([string]::IsNullOrWhiteSpace($ScriptPathOverride)) {
        Join-Path $scriptRoot $Name
    }
    else {
        $ScriptPathOverride
    }
    $quotedPath = "'" + $scriptPath.Replace("'", "''") + "'"
    $quotedArguments = @($Arguments | ForEach-Object {
        if ($_ -match '^-[A-Za-z][A-Za-z0-9]*$') {
            $_
        }
        else {
            "'" + $_.Replace("'", "''") + "'"
        }
    })
    $command = "& $quotedPath $($quotedArguments -join ' ')"
    $encodedCommand = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))
    $stdoutFile = Join-Path $env:TEMP ('issue10-control-' + [guid]::NewGuid().ToString('N') + '.stdout.log')
    $stderrFile = Join-Path $env:TEMP ('issue10-control-' + [guid]::NewGuid().ToString('N') + '.stderr.log')
    $script:controlLogFiles += @($stdoutFile, $stderrFile)
    $process = $null
    $process = Start-Process `
        -FilePath 'powershell.exe' `
        -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encodedCommand) `
        -RedirectStandardOutput $stdoutFile `
        -RedirectStandardError $stderrFile `
        -PassThru

    if (-not $process.WaitForExit(90000)) {
        if (-not $process.HasExited) {
            $process.Kill()
        }
        $null = $process.WaitForExit(5000)
        if ($Name -eq 'start.ps1' -and (Test-Path -LiteralPath $metadataFile -PathType Leaf)) {
            $script:serverStarted = $true
        }
        $exitCode = 124
        $output = "Control script exceeded the 90-second test limit."
    }
    else {
        $exitCode = $process.ExitCode
        $stdout = if (Test-Path -LiteralPath $stdoutFile -PathType Leaf) {
            [System.IO.File]::ReadAllText($stdoutFile)
        }
        else {
            ''
        }
        $stderr = if (Test-Path -LiteralPath $stderrFile -PathType Leaf) {
            [System.IO.File]::ReadAllText($stderrFile)
        }
        else {
            ''
        }
        $output = @($stdout, $stderr | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join [Environment]::NewLine
    }

    [pscustomobject]@{
        ExitCode = $exitCode
        Output = ($output | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
    }
}

function Get-FreePort {
    $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    try {
        $probe.Start()
        [int]$probe.LocalEndpoint.Port
    }
    finally {
        $probe.Stop()
    }
}

function Write-TestMetadata {
    param(
        [Parameter(Mandatory)]
        [object]$Metadata
    )

    if (-not (Test-Path -LiteralPath (Split-Path -Parent $metadataFile) -PathType Container)) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $metadataFile) -Force | Out-Null
    }
    $Metadata | ConvertTo-Json | Set-Content -LiteralPath $metadataFile -Encoding UTF8
    $script:ownsMetadata = $true
}

if (Test-Path -LiteralPath $metadataFile -PathType Leaf) {
    throw "Refusing to run integration scenarios with existing metadata at '$metadataFile'."
}

$port = Get-FreePort
$startArguments = @('-BindAddress', '127.0.0.1', '-Port', [string]$port)

try {
    Write-Output 'Running start/readiness, duplicate-start, status, and stop scenarios.'
    $start = Invoke-ControlScript -Name 'start.ps1' -Arguments $startArguments
    Assert-Scenario ($start.ExitCode -eq 0) "Start failed: $($start.Output)"
    $serverStarted = $true
    Assert-Scenario ($start.Output -match 'is ready') "Start did not report readiness: $($start.Output)"

    $duplicate = Invoke-ControlScript -Name 'start.ps1' -Arguments $startArguments
    Assert-Scenario ($duplicate.ExitCode -ne 0) 'A duplicate start unexpectedly succeeded.'
    Assert-Scenario ($duplicate.Output -match 'already running') "Duplicate start had no useful diagnostic: $($duplicate.Output)"

    $status = Invoke-ControlScript -Name 'status.ps1'
    Assert-Scenario ($status.ExitCode -eq 0) "Healthy status check failed: $($status.Output)"
    Assert-Scenario ($status.Output -match 'running and healthy') "Status did not report process and health: $($status.Output)"

    $stop = Invoke-ControlScript -Name 'stop.ps1'
    Assert-Scenario ($stop.ExitCode -eq 0) "Stop failed: $($stop.Output)"
    Assert-Scenario (-not (Test-Path -LiteralPath $metadataFile -PathType Leaf)) 'Stop did not remove the verified process metadata.'
    $serverStarted = $false

    $stoppedStatus = Invoke-ControlScript -Name 'status.ps1'
    Assert-Scenario ($stoppedStatus.ExitCode -eq 0) "Stopped status check failed: $($stoppedStatus.Output)"
    Assert-Scenario ($stoppedStatus.Output -match 'is stopped') "Status did not report the stopped state: $($stoppedStatus.Output)"

    Write-Output 'Running custom bind-address scenario.'
    $customHostPort = Get-FreePort
    $customHostStart = Invoke-ControlScript -Name 'start.ps1' -Arguments @(
        '-BindAddress', 'localhost', '-Port', [string]$customHostPort
    )
    Assert-Scenario ($customHostStart.ExitCode -eq 0) "Start with a non-default bind address failed: $($customHostStart.Output)"
    $serverStarted = $true
    $customHostMetadata = Get-Content -LiteralPath $metadataFile -Raw | ConvertFrom-Json
    Assert-Scenario ($customHostMetadata.BindAddress -eq 'localhost') 'Start did not record the configured non-default bind address.'
    $customHostStatus = Invoke-ControlScript -Name 'status.ps1'
    Assert-Scenario ($customHostStatus.ExitCode -eq 0) "Status failed for a non-default bind address: $($customHostStatus.Output)"
    $customHostStop = Invoke-ControlScript -Name 'stop.ps1'
    Assert-Scenario ($customHostStop.ExitCode -eq 0) "Stop failed for a non-default bind address: $($customHostStop.Output)"
    Assert-Scenario (-not (Test-Path -LiteralPath $metadataFile -PathType Leaf)) 'Stop did not remove custom bind address metadata.'
    $serverStarted = $false

    Write-Output 'Running health-timeout and failed-start cleanup scenario.'
    $timeoutFixtureRoot = Join-Path $env:TEMP ('issue10-health-timeout-' + [guid]::NewGuid().ToString('N'))
    $timeoutFixtureScripts = Join-Path $timeoutFixtureRoot 'scripts'
    $timeoutFixtureApp = Join-Path $timeoutFixtureRoot 'app'
    $timeoutStartScript = Join-Path $timeoutFixtureScripts 'start.ps1'
    $originalProjectRoot = $env:WAITRESS_TEST_PROJECT_ROOT
    $originalAppRoot = $env:WAITRESS_TEST_APP_ROOT
    $originalPythonPath = $env:PYTHONPATH
    try {
        New-Item -ItemType Directory -Path $timeoutFixtureScripts, $timeoutFixtureApp -Force | Out-Null
        $startSource = Get-Content -LiteralPath (Join-Path $scriptRoot 'start.ps1') -Raw
        $rootLine = '$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot ''..''))'
        $workingDirectoryLine = '        -WorkingDirectory $paths.ProjectRoot'
        $startSource = $startSource.Replace($rootLine, '$projectRoot = $env:WAITRESS_TEST_PROJECT_ROOT')
        $startSource = $startSource.Replace($workingDirectoryLine, '        -WorkingDirectory $env:WAITRESS_TEST_APP_ROOT')
        if ($startSource -notmatch '\$env:WAITRESS_TEST_PROJECT_ROOT' -or
            $startSource -notmatch '\$env:WAITRESS_TEST_APP_ROOT') {
            throw 'Could not prepare the isolated health-timeout start fixture.'
        }

        [System.IO.File]::WriteAllText(
            $timeoutStartScript,
            $startSource,
            [System.Text.UTF8Encoding]::new($false)
        )
        Copy-Item -LiteralPath (Join-Path $scriptRoot 'Waitress.Common.ps1') -Destination $timeoutFixtureScripts
        [System.IO.File]::WriteAllText(
            (Join-Path $timeoutFixtureApp '__init__.py'),
            '',
            [System.Text.UTF8Encoding]::new($false)
        )
        [System.IO.File]::WriteAllText(
            (Join-Path $timeoutFixtureApp 'web.py'),
            @'
from flask import Flask, jsonify

app = Flask(__name__)


@app.get("/healthz")
def healthz():
    return jsonify(status="not-ready")
'@,
            [System.Text.UTF8Encoding]::new($false)
        )

        $env:WAITRESS_TEST_PROJECT_ROOT = $projectRoot
        $env:WAITRESS_TEST_APP_ROOT = $timeoutFixtureRoot
        if ([string]::IsNullOrWhiteSpace($originalPythonPath)) {
            $env:PYTHONPATH = $timeoutFixtureRoot
        }
        else {
            $env:PYTHONPATH = "$timeoutFixtureRoot;$originalPythonPath"
        }

        $timeoutPort = Get-FreePort
        $timeoutStart = Invoke-ControlScript -Name 'start.ps1' -ScriptPathOverride $timeoutStartScript -Arguments @(
            '-BindAddress', '127.0.0.1',
            '-Port', [string]$timeoutPort,
            '-StartupTimeoutSeconds', '5'
        )
        $serverStarted = Test-Path -LiteralPath $metadataFile -PathType Leaf
        Assert-Scenario ($timeoutStart.ExitCode -ne 0) 'Start unexpectedly succeeded when the health endpoint never became ready.'
        Assert-Scenario ($timeoutStart.Output -match 'did not become healthy within 5 seconds') "Health timeout was not reported: $($timeoutStart.Output)"
        Assert-Scenario ($timeoutStart.Output -match 'stopped after its identity was verified') "Failed-start cleanup was not confirmed: $($timeoutStart.Output)"
        Assert-Scenario (-not (Test-Path -LiteralPath $metadataFile -PathType Leaf)) 'Failed-start cleanup left process metadata behind.'
        $serverStarted = $false
    }
    finally {
        if ($null -eq $originalPythonPath) {
            Remove-Item Env:PYTHONPATH -ErrorAction SilentlyContinue
        }
        else {
            $env:PYTHONPATH = $originalPythonPath
        }
        if ($null -eq $originalProjectRoot) {
            Remove-Item Env:WAITRESS_TEST_PROJECT_ROOT -ErrorAction SilentlyContinue
        }
        else {
            $env:WAITRESS_TEST_PROJECT_ROOT = $originalProjectRoot
        }
        if ($null -eq $originalAppRoot) {
            Remove-Item Env:WAITRESS_TEST_APP_ROOT -ErrorAction SilentlyContinue
        }
        else {
            $env:WAITRESS_TEST_APP_ROOT = $originalAppRoot
        }
        if (Test-Path -LiteralPath $timeoutFixtureRoot) {
            Remove-Item -LiteralPath $timeoutFixtureRoot -Recurse -Force
        }
    }

    Write-Output 'Running port-conflict scenario.'
    $busyPort = Get-FreePort
    $busyListener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $busyPort)
    $busyListener.Server.ExclusiveAddressUse = $true
    $busyListener.Start()
    $conflict = Invoke-ControlScript -Name 'start.ps1' -Arguments @(
        '-BindAddress', '127.0.0.1', '-Port', [string]$busyPort
    )
    Assert-Scenario ($conflict.ExitCode -ne 0) 'Start unexpectedly succeeded on an occupied port.'
    Assert-Scenario ($conflict.Output -match 'already in use') "Port conflict had no useful diagnostic: $($conflict.Output)"
    $busyListener.Stop()
    $busyListener = $null

    Write-Output 'Running stale and invalid metadata scenarios.'
    $executable = Join-Path $projectRoot '.venv\Scripts\waitress-serve.exe'
    $staleMetadata = [pscustomobject]@{
        Version = 1
        ProcessId = 2147483647
        ProcessStartTimeUtc = [DateTime]::UtcNow.ToString('o')
        ProjectRoot = $projectRoot
        ExecutablePath = $executable
        BindAddress = '127.0.0.1'
        Port = $port
        ListenArgument = "--listen=127.0.0.1:$port"
    }
    Write-TestMetadata -Metadata $staleMetadata
    $staleStop = Invoke-ControlScript -Name 'stop.ps1'
    Assert-Scenario ($staleStop.ExitCode -ne 0) 'Stop unexpectedly accepted stale process metadata.'
    Assert-Scenario ($staleStop.Output -match 'No process was stopped') "Stale metadata was not reported safely: $($staleStop.Output)"
    Assert-Scenario (Test-Path -LiteralPath $metadataFile -PathType Leaf) 'Stop removed stale metadata automatically.'
    $staleStart = Invoke-ControlScript -Name 'start.ps1' -Arguments $startArguments
    Assert-Scenario ($staleStart.ExitCode -ne 0) 'Start unexpectedly overwrote stale process metadata.'
    Assert-Scenario (Test-Path -LiteralPath $metadataFile -PathType Leaf) 'Start removed stale metadata automatically.'
    Remove-Item -LiteralPath $metadataFile -Force
    $ownsMetadata = $false

    $invalidMetadata = $staleMetadata | Select-Object *
    $invalidMetadata.ProcessId = 'not-a-pid'
    Write-TestMetadata -Metadata $invalidMetadata
    $invalidStop = Invoke-ControlScript -Name 'stop.ps1'
    Assert-Scenario ($invalidStop.ExitCode -ne 0) 'Stop unexpectedly accepted an invalid PID.'
    Assert-Scenario ($invalidStop.Output -match 'Recorded process ID is invalid') "Invalid PID was not reported: $($invalidStop.Output)"
    Assert-Scenario (Test-Path -LiteralPath $metadataFile -PathType Leaf) 'Stop removed invalid metadata automatically.'
    Remove-Item -LiteralPath $metadataFile -Force
    $ownsMetadata = $false

    Write-Output 'Running unrelated-process protection scenario.'
    $testProcess = Get-Process -Id $PID
    $unrelatedMetadata = [pscustomobject]@{
        Version = 1
        ProcessId = $PID
        ProcessStartTimeUtc = $testProcess.StartTime.ToUniversalTime().ToString('o')
        ProjectRoot = $projectRoot
        ExecutablePath = $executable
        BindAddress = '127.0.0.1'
        Port = $port
        ListenArgument = "--listen=127.0.0.1:$port"
    }
    Write-TestMetadata -Metadata $unrelatedMetadata
    $unrelatedStop = Invoke-ControlScript -Name 'stop.ps1'
    Assert-Scenario ($unrelatedStop.ExitCode -ne 0) 'Stop unexpectedly accepted an unrelated process.'
    Assert-Scenario ($unrelatedStop.Output -match 'does not match the recorded Waitress instance') "Unrelated process identity was not rejected: $($unrelatedStop.Output)"
    Assert-Scenario ($null -ne (Get-Process -Id $PID -ErrorAction SilentlyContinue)) 'Stop terminated the unrelated test process.'

    Write-Output 'Waitress script scenarios passed: start/readiness, duplicate start, healthy status, stop, custom bind address, health timeout cleanup, port conflict, stale/invalid metadata, and unrelated-process protection.'
}
finally {
    if ($null -ne $busyListener) {
        $busyListener.Stop()
    }
    if ($serverStarted) {
        $cleanup = Invoke-ControlScript -Name 'stop.ps1'
        if ($cleanup.ExitCode -ne 0) {
            Write-Warning "Safe cleanup did not stop the test server: $($cleanup.Output)"
        }
    }
    if ($ownsMetadata -and (Test-Path -LiteralPath $metadataFile -PathType Leaf)) {
        Remove-Item -LiteralPath $metadataFile -Force
    }
    foreach ($logFile in $controlLogFiles) {
        if (Test-Path -LiteralPath $logFile -PathType Leaf) {
            try {
                $capturedOutput = [System.IO.File]::ReadAllText($logFile)
                if (-not [string]::IsNullOrWhiteSpace($capturedOutput)) {
                    Write-Output "Captured control-script output from '$logFile':`n$capturedOutput"
                }
                Remove-Item -LiteralPath $logFile -Force
            }
            catch {
                Write-Warning "Could not clean up temporary control-script output '$logFile': $($_.Exception.Message)"
            }
        }
    }
}
