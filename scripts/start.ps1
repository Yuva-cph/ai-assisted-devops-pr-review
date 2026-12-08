#requires -Version 5.1

[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z0-9.:-]+$')]
    [string]$BindAddress = '127.0.0.1',

    [ValidateRange(1, 65535)]
    [int]$Port = 8000,

    [ValidateRange(5, 120)]
    [int]$StartupTimeoutSeconds = 30
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Waitress.Common.ps1')

$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$paths = Get-WaitressPaths -ProjectRoot $projectRoot
$lock = $null
$process = $null
$metadata = $null
$metadataWritten = $false
$stdoutLog = $null
$stderrLog = $null
$exitCode = 0

try {
    if (-not (Test-Path -LiteralPath $paths.WaitressExecutable -PathType Leaf)) {
        throw "Waitress is not installed at '$($paths.WaitressExecutable)'. Create .venv and install requirements.txt first."
    }
    if (-not (Test-Path -LiteralPath $paths.ApplicationFile -PathType Leaf) -or
        -not (Test-Path -LiteralPath $paths.TemplateFile -PathType Leaf)) {
        throw "The Flask application files were not found under '$projectRoot'."
    }

    $lock = Enter-WaitressManagementLock -LockFile $paths.LockFile -LogsDirectory $paths.LogsDirectory
    $existingMetadata = Read-WaitressMetadata -MetadataFile $paths.MetadataFile
    if ($null -ne $existingMetadata) {
        $existing = Get-WaitressProcessStatus -Metadata $existingMetadata -Paths $paths
        if ($existing.State -eq 'running') {
            throw "Waitress is already running with PID $($existingMetadata.ProcessId) at $($existingMetadata.BindAddress):$($existingMetadata.Port)."
        }
        throw "Existing Waitress metadata is $($existing.State): $($existing.Reason) Inspect '$($paths.MetadataFile)' and remove it only after confirming the recorded process is gone."
    }

    Assert-WaitressPortAvailable -BindAddress $BindAddress -Port $Port
    $listenArgument = Get-WaitressListenArgument -BindAddress $BindAddress -Port $Port
    $healthUri = Get-WaitressHealthUri -BindAddress $BindAddress -Port $Port
    $logStamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
    $stdoutLog = Join-Path $paths.LogsDirectory "waitress-$logStamp.stdout.log"
    $stderrLog = Join-Path $paths.LogsDirectory "waitress-$logStamp.stderr.log"

    $process = Start-Process `
        -FilePath $paths.WaitressExecutable `
        -ArgumentList @($listenArgument, 'app.web:app') `
        -WorkingDirectory $paths.ProjectRoot `
        -RedirectStandardOutput $stdoutLog `
        -RedirectStandardError $stderrLog `
        -WindowStyle Hidden `
        -PassThru

    $null = $process.Handle
    if ($process.HasExited) {
        throw "Waitress exited during startup. Stderr: $(Get-WaitressLogExcerpt -LogFile $stderrLog)"
    }

    $metadata = [pscustomobject]@{
        Version = 1
        ProcessId = $process.Id
        ProcessStartTimeUtc = $process.StartTime.ToUniversalTime().ToString('o')
        ProjectRoot = $paths.ProjectRoot
        ExecutablePath = [System.IO.Path]::GetFullPath($paths.WaitressExecutable)
        BindAddress = $BindAddress
        Port = $Port
        ListenArgument = $listenArgument
    }
    Write-WaitressMetadata -MetadataFile $paths.MetadataFile -Metadata $metadata
    $metadataWritten = $true

    $deadline = [DateTime]::UtcNow.AddSeconds($StartupTimeoutSeconds)
    $lastHealthMessage = 'The health endpoint has not responded yet.'
    $ready = $false
    while ([DateTime]::UtcNow -lt $deadline) {
        $process.Refresh()
        if ($process.HasExited) {
            throw "Waitress exited before becoming healthy. Stderr: $(Get-WaitressLogExcerpt -LogFile $stderrLog)"
        }

        $health = Test-WaitressHealth -HealthUri $healthUri
        if ($health.Healthy) {
            $verification = Get-WaitressProcessStatus -Metadata $metadata -Paths $paths
            if ($verification.State -eq 'running') {
                $ready = $true
                break
            }
            $lastHealthMessage = "Health responded, but the tracked process could not be verified: $($verification.Reason)"
        }
        else {
            $lastHealthMessage = $health.Message
        }

        Start-Sleep -Milliseconds 500
    }

    if (-not $ready) {
        throw "Waitress did not become healthy within $StartupTimeoutSeconds seconds. Last health check: $lastHealthMessage. Stderr: $(Get-WaitressLogExcerpt -LogFile $stderrLog)"
    }

    $healthUri = Get-WaitressHealthUri -BindAddress $BindAddress -Port $Port
    Write-Output "Waitress is ready at $($healthUri -replace '/healthz$', '/') (PID $($process.Id))."
    Write-Output "Logs: $stdoutLog and $stderrLog"
}
catch {
    $message = $_.Exception.Message
    if ($null -ne $process -and $null -ne $metadata) {
        try {
            $verification = Get-WaitressProcessStatus -Metadata $metadata -Paths $paths
            if ($verification.State -eq 'running') {
                Stop-VerifiedWaitressProcess -Verification $verification -TimeoutSeconds 10
                if ($metadataWritten -and (Test-Path -LiteralPath $paths.MetadataFile -PathType Leaf)) {
                    Remove-Item -LiteralPath $paths.MetadataFile -Force
                }
                $message += ' The failed startup process was stopped after its identity was verified.'
            }
            elseif ($verification.State -eq 'missing' -and $metadataWritten) {
                Remove-Item -LiteralPath $paths.MetadataFile -Force
                $message += ' The startup process exited; its metadata was cleared.'
            }
            else {
                $message += ' Safe cleanup was refused because the process identity could not be verified; metadata was retained.'
            }
        }
        catch {
            $message += " Safe cleanup failed: $($_.Exception.Message) Metadata was retained."
        }
    }
    elseif ($null -ne $process) {
        $message += ' A Waitress process may have started, but its identity was not recorded. No process was terminated; inspect the process and logs before retrying.'
    }

    [Console]::Error.WriteLine("Start failed: $message")
    $exitCode = 1
}
finally {
    if ($null -ne $lock) {
        $lock.Dispose()
    }
}

if ($exitCode -ne 0) {
    exit $exitCode
}
