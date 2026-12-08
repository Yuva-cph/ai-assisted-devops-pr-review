#requires -Version 5.1

$ErrorActionPreference = 'Stop'
$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$scriptRoot = Join-Path $projectRoot 'scripts'
$metadataFile = Join-Path $projectRoot 'logs\waitress-instance.json'
$serverStarted = $false
$ownsMetadata = $false
$busyListener = $null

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

function ConvertTo-WindowsCommandLineArgument {
    param(
        [AllowEmptyString()]
        [string]$Argument
    )

    $builder = [System.Text.StringBuilder]::new()
    [void]$builder.Append('"')
    $backslashCount = 0

    foreach ($character in $Argument.ToCharArray()) {
        if ($character -eq [char]'\') {
            $backslashCount++
            continue
        }

        if ($character -eq [char]'"') {
            for ($index = 0; $index -lt (2 * $backslashCount) + 1; $index++) {
                [void]$builder.Append('\')
            }
            [void]$builder.Append('"')
        }
        else {
            for ($index = 0; $index -lt $backslashCount; $index++) {
                [void]$builder.Append('\')
            }
            [void]$builder.Append($character)
        }
        $backslashCount = 0
    }

    for ($index = 0; $index -lt 2 * $backslashCount; $index++) {
        [void]$builder.Append('\')
    }
    [void]$builder.Append('"')
    $builder.ToString()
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
    $processArguments = @(
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        $scriptPath
    ) + $Arguments
    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = 'powershell.exe'
    $startInfo.Arguments = (@($processArguments | ForEach-Object {
        ConvertTo-WindowsCommandLineArgument -Argument ([string]$_)
    }) -join ' ')
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    try {
        $null = $process.Start()
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()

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
            $process.WaitForExit()
            $exitCode = $process.ExitCode
        }

        $outputParts = @()
        if ($stdoutTask.IsCompleted) {
            $outputParts += $stdoutTask.GetAwaiter().GetResult()
        }
        if ($stderrTask.IsCompleted) {
            $outputParts += $stderrTask.GetAwaiter().GetResult()
        }
        if ($outputParts.Count -gt 0) {
            $capturedOutput = @($outputParts | Where-Object { -not [string]::IsNullOrEmpty($_) }) -join [Environment]::NewLine
            if ($exitCode -eq 124) {
                $output += [Environment]::NewLine + $capturedOutput
            }
            else {
                $output = $capturedOutput
            }
        }
    }
    finally {
        $process.Dispose()
    }
    if ($Name -eq 'start.ps1' -and (Test-Path -LiteralPath $metadataFile -PathType Leaf)) {
        $script:serverStarted = $true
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

    $duplicate = Invoke-ControlScript -Name 'start.ps1' -Arguments $startArguments
    Assert-Scenario ($duplicate.ExitCode -ne 0) 'A duplicate start unexpectedly succeeded.'

    $status = Invoke-ControlScript -Name 'status.ps1'
    Assert-Scenario ($status.ExitCode -eq 0) "Healthy status check failed: $($status.Output)"

    $stop = Invoke-ControlScript -Name 'stop.ps1'
    Assert-Scenario ($stop.ExitCode -eq 0) "Stop failed: $($stop.Output)"
    Assert-Scenario (-not (Test-Path -LiteralPath $metadataFile -PathType Leaf)) 'Stop did not remove the verified process metadata.'
    $serverStarted = $false

    $stoppedStatus = Invoke-ControlScript -Name 'status.ps1'
    Assert-Scenario ($stoppedStatus.ExitCode -eq 0) "Stopped status check failed: $($stoppedStatus.Output)"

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
        $timeoutWatch = [System.Diagnostics.Stopwatch]::StartNew()
        $timeoutStart = Invoke-ControlScript -Name 'start.ps1' -ScriptPathOverride $timeoutStartScript -Arguments @(
            '-BindAddress', '127.0.0.1',
            '-Port', [string]$timeoutPort,
            '-StartupTimeoutSeconds', '5'
        )
        $timeoutWatch.Stop()
        $serverStarted = Test-Path -LiteralPath $metadataFile -PathType Leaf
        Assert-Scenario ($timeoutStart.ExitCode -ne 0) 'Start unexpectedly succeeded when the health endpoint never became ready.'
        Assert-Scenario ($timeoutWatch.Elapsed.TotalSeconds -ge 5 -and $timeoutWatch.Elapsed.TotalSeconds -lt 30) 'Health-check startup did not respect its bounded 5-second timeout.'
        Assert-Scenario (-not (Test-Path -LiteralPath $metadataFile -PathType Leaf)) 'Failed-start cleanup left process metadata behind.'
        $timeoutPortAvailable = $false
        $timeoutListener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $timeoutPort)
        try {
            $timeoutListener.Server.ExclusiveAddressUse = $true
            $timeoutListener.Start()
            $timeoutPortAvailable = $true
        }
        catch [System.Net.Sockets.SocketException] {
            $timeoutPortAvailable = $false
        }
        finally {
            $timeoutListener.Stop()
        }
        Assert-Scenario $timeoutPortAvailable 'Failed-start cleanup left the configured port bound.'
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
}
