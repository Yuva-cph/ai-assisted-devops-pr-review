#requires -Version 5.1

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Waitress.Common.ps1')

$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$paths = Get-WaitressPaths -ProjectRoot $projectRoot
$exitCode = 0

try {
    $metadata = Read-WaitressMetadata -MetadataFile $paths.MetadataFile
    if ($null -eq $metadata) {
        Write-Output 'Waitress is stopped; no managed instance is recorded.'
    }
    else {
        $verification = Get-WaitressProcessStatus -Metadata $metadata -Paths $paths
        if ($verification.State -ne 'running') {
            throw "Waitress metadata is $($verification.State): $($verification.Reason) No process was stopped. Inspect '$($paths.MetadataFile)' and remove it only after confirming the recorded process is gone."
        }

        $healthUri = Get-WaitressHealthUri -BindAddress ([string]$metadata.BindAddress) -Port ([int]$metadata.Port)
        $health = Test-WaitressHealth -HealthUri $healthUri
        if (-not $health.Healthy) {
            throw "Waitress process $($metadata.ProcessId) is running, but $healthUri is unhealthy: $($health.Message)"
        }

        Write-Output "Waitress is running and healthy at $healthUri (PID $($metadata.ProcessId))."
    }
}
catch {
    [Console]::Error.WriteLine("Status check failed: $($_.Exception.Message)")
    $exitCode = 1
}

if ($exitCode -ne 0) {
    exit $exitCode
}
