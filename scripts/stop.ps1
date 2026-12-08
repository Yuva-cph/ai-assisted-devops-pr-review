#requires -Version 5.1

[CmdletBinding()]
param(
    [ValidateRange(1, 60)]
    [int]$StopTimeoutSeconds = 10
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Waitress.Common.ps1')

$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$paths = Get-WaitressPaths -ProjectRoot $projectRoot
$lock = $null
$exitCode = 0

try {
    $lock = Enter-WaitressManagementLock -LockFile $paths.LockFile -LogsDirectory $paths.LogsDirectory
    $metadata = Read-WaitressMetadata -MetadataFile $paths.MetadataFile
    if ($null -eq $metadata) {
        Write-Output 'No managed Waitress instance is recorded; nothing to stop.'
    }
    else {
        $verification = Get-WaitressProcessStatus -Metadata $metadata -Paths $paths
        if ($verification.State -ne 'running') {
            throw "Waitress metadata is $($verification.State): $($verification.Reason) No process was stopped. Inspect '$($paths.MetadataFile)' and remove it only after confirming the recorded process is gone."
        }

        Stop-VerifiedWaitressProcess -Verification $verification -TimeoutSeconds $StopTimeoutSeconds
        Remove-Item -LiteralPath $paths.MetadataFile -Force
        Write-Output "Stopped the verified Waitress instance (PID $($metadata.ProcessId))."
    }
}
catch {
    [Console]::Error.WriteLine("Stop failed: $($_.Exception.Message)")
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
