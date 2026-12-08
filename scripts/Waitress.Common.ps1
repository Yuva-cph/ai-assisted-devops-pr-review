#requires -Version 5.1

function Get-WaitressPaths {
    param(
        [Parameter(Mandatory)]
        [string]$ProjectRoot
    )

    $root = [System.IO.Path]::GetFullPath($ProjectRoot)
    $logs = Join-Path $root 'logs'
    [pscustomobject]@{
        ProjectRoot = $root
        WaitressExecutable = Join-Path $root '.venv\Scripts\waitress-serve.exe'
        ApplicationFile = Join-Path $root 'app\web.py'
        TemplateFile = Join-Path $root 'app\templates\index.html'
        LogsDirectory = $logs
        MetadataFile = Join-Path $logs 'waitress-instance.json'
        LockFile = Join-Path $logs 'waitress-control.lock'
    }
}

function Enter-WaitressManagementLock {
    param(
        [Parameter(Mandatory)]
        [string]$LockFile,
        [Parameter(Mandatory)]
        [string]$LogsDirectory
    )

    if (-not (Test-Path -LiteralPath $LogsDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $LogsDirectory -Force | Out-Null
    }

    try {
        [System.IO.File]::Open(
            $LockFile,
            [System.IO.FileMode]::OpenOrCreate,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
    }
    catch [System.IO.IOException] {
        throw "Another Waitress control operation is in progress. Could not acquire '$LockFile'."
    }
}

function Get-WaitressListenArgument {
    param(
        [Parameter(Mandatory)]
        [string]$BindAddress,
        [Parameter(Mandatory)]
        [int]$Port
    )

    $listenAddress = $BindAddress
    if ($listenAddress.Contains(':')) {
        $listenAddress = "[$listenAddress]"
    }

    "--listen=${listenAddress}:$Port"
}

function Get-WaitressHealthUri {
    param(
        [Parameter(Mandatory)]
        [string]$BindAddress,
        [Parameter(Mandatory)]
        [int]$Port
    )

    $healthAddress = $BindAddress
    if ($healthAddress -eq '0.0.0.0') {
        $healthAddress = '127.0.0.1'
    }
    elseif ($healthAddress -eq '::') {
        $healthAddress = '::1'
    }

    if ($healthAddress.Contains(':')) {
        $healthAddress = "[$healthAddress]"
    }

    "http://${healthAddress}:$Port/healthz"
}

function Assert-WaitressPortAvailable {
    param(
        [Parameter(Mandatory)]
        [string]$BindAddress,
        [Parameter(Mandatory)]
        [int]$Port
    )

    if ($BindAddress -eq '0.0.0.0') {
        $addresses = @([System.Net.IPAddress]::Any)
    }
    elseif ($BindAddress -eq '::') {
        $addresses = @([System.Net.IPAddress]::IPv6Any)
    }
    else {
        try {
            $addresses = [System.Net.Dns]::GetHostAddresses($BindAddress)
        }
        catch {
            throw "Could not resolve bind address '$BindAddress': $($_.Exception.Message)"
        }
    }

    if ($addresses.Count -eq 0) {
        throw "Bind address '$BindAddress' did not resolve to an IP address."
    }

    foreach ($address in $addresses) {
        $listener = $null
        try {
            $listener = [System.Net.Sockets.TcpListener]::new($address, $Port)
            $listener.Server.ExclusiveAddressUse = $true
            $listener.Start()
        }
        catch [System.Net.Sockets.SocketException] {
            throw "Cannot bind '$BindAddress' on port $Port; the port is already in use or unavailable."
        }
        finally {
            if ($null -ne $listener) {
                $listener.Stop()
            }
        }
    }
}

function Read-WaitressMetadata {
    param(
        [Parameter(Mandatory)]
        [string]$MetadataFile
    )

    if (-not (Test-Path -LiteralPath $MetadataFile -PathType Leaf)) {
        return $null
    }

    try {
        $metadata = Get-Content -LiteralPath $MetadataFile -Raw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "Waitress metadata at '$MetadataFile' is invalid: $($_.Exception.Message)"
    }

    $requiredProperties = @(
        'Version',
        'ProcessId',
        'ProcessStartTimeUtc',
        'ProjectRoot',
        'ExecutablePath',
        'BindAddress',
        'Port',
        'ListenArgument'
    )
    foreach ($property in $requiredProperties) {
        if ($null -eq $metadata.PSObject.Properties[$property] -or
            [string]::IsNullOrWhiteSpace([string]$metadata.$property)) {
            throw "Waitress metadata at '$MetadataFile' is missing '$property'. Do not remove it until you verify the recorded process."
        }
    }

    if ([int]$metadata.Version -ne 1) {
        throw "Waitress metadata at '$MetadataFile' has an unsupported version. Do not remove it until you verify the recorded process."
    }

    return $metadata
}

function Write-WaitressMetadata {
    param(
        [Parameter(Mandatory)]
        [string]$MetadataFile,
        [Parameter(Mandatory)]
        [psobject]$Metadata
    )

    $temporaryFile = "$MetadataFile.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        $json = ConvertTo-Json -InputObject $Metadata -Depth 4
        [System.IO.File]::WriteAllText(
            $temporaryFile,
            $json,
            [System.Text.UTF8Encoding]::new($false)
        )
        [System.IO.File]::Move($temporaryFile, $MetadataFile)
    }
    finally {
        if (Test-Path -LiteralPath $temporaryFile -PathType Leaf) {
            Remove-Item -LiteralPath $temporaryFile -Force
        }
    }
}

function Get-WaitressProcessStatus {
    param(
        [Parameter(Mandatory)]
        [psobject]$Metadata,
        [Parameter(Mandatory)]
        [psobject]$Paths
    )

    $processId = 0
    if (-not [int]::TryParse([string]$Metadata.ProcessId, [ref]$processId) -or $processId -le 0) {
        return [pscustomobject]@{
            State = 'invalid'
            Reason = 'Recorded process ID is invalid.'
            Process = $null
        }
    }

    $process = Get-Process -Id $processId -ErrorAction SilentlyContinue
    if ($null -eq $process) {
        return [pscustomobject]@{
            State = 'missing'
            Reason = "Recorded process ID $processId is not running."
            Process = $null
        }
    }

    try {
        $null = $process.Handle
        $processStartTime = $process.StartTime.ToUniversalTime()
        $nativeProcess = Get-CimInstance `
            -ClassName Win32_Process `
            -Filter "ProcessId = $processId" `
            -OperationTimeoutSec 5 `
            -ErrorAction Stop
    }
    catch {
        return [pscustomobject]@{
            State = 'invalid'
            Reason = "Could not verify process ID ${processId}: $($_.Exception.Message)"
            Process = $null
        }
    }

    if ($null -eq $nativeProcess) {
        return [pscustomobject]@{
            State = 'missing'
            Reason = "Recorded process ID $processId is no longer running."
            Process = $null
        }
    }
    if ($process.HasExited) {
        return [pscustomobject]@{
            State = 'missing'
            Reason = "Recorded process ID $processId is no longer running."
            Process = $null
        }
    }

    try {
        $expectedRoot = [System.IO.Path]::GetFullPath($Paths.ProjectRoot)
        $recordedRoot = [System.IO.Path]::GetFullPath([string]$Metadata.ProjectRoot)
        $expectedExecutable = [System.IO.Path]::GetFullPath($Paths.WaitressExecutable)
        $recordedExecutable = [System.IO.Path]::GetFullPath([string]$Metadata.ExecutablePath)
        $actualExecutable = [System.IO.Path]::GetFullPath([string]$nativeProcess.ExecutablePath)
        $recordedStartTime = [DateTimeOffset]::Parse([string]$Metadata.ProcessStartTimeUtc).UtcDateTime
        $expectedListenArgument = Get-WaitressListenArgument -BindAddress ([string]$Metadata.BindAddress) -Port ([int]$Metadata.Port)
    }
    catch {
        return [pscustomobject]@{
            State = 'invalid'
            Reason = "Waitress metadata cannot be verified: $($_.Exception.Message)"
            Process = $null
        }
    }

    $commandLine = [string]$nativeProcess.CommandLine
    $startDifference = [Math]::Abs(($processStartTime - $recordedStartTime).TotalSeconds)
    if ($recordedRoot -ine $expectedRoot -or
        $recordedExecutable -ine $expectedExecutable -or
        $actualExecutable -ine $expectedExecutable -or
        $Metadata.ListenArgument -cne $expectedListenArgument -or
        $startDifference -gt 2 -or
        $commandLine.IndexOf($expectedListenArgument, [StringComparison]::OrdinalIgnoreCase) -lt 0 -or
        $commandLine.IndexOf('app.web:app', [StringComparison]::OrdinalIgnoreCase) -lt 0) {
        return [pscustomobject]@{
            State = 'invalid'
            Reason = "Process ID $processId does not match the recorded Waitress instance. No process was stopped."
            Process = $null
        }
    }

    [pscustomobject]@{
        State = 'running'
        Reason = ''
        Process = $process
    }
}

function Stop-VerifiedWaitressProcess {
    param(
        [Parameter(Mandatory)]
        [psobject]$Verification,
        [Parameter(Mandatory)]
        [int]$TimeoutSeconds
    )

    if ($Verification.State -ne 'running' -or $null -eq $Verification.Process) {
        throw 'Refusing to stop a process whose identity has not been verified.'
    }

    $process = $Verification.Process
    try {
        if (-not $process.HasExited) {
            $process.Kill()
        }
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            throw "Waitress process ID $($process.Id) did not exit within $TimeoutSeconds seconds."
        }
    }
    catch {
        if (-not $process.HasExited) {
            throw "Could not stop verified Waitress process ID $($process.Id): $($_.Exception.Message)"
        }
    }
}

function Test-WaitressHealth {
    param(
        [Parameter(Mandatory)]
        [string]$HealthUri
    )

    try {
        $response = Invoke-RestMethod -Uri $HealthUri -TimeoutSec 2 -ErrorAction Stop
        if ($null -ne $response -and $response.status -eq 'ok') {
            return [pscustomobject]@{
                Healthy = $true
                Message = 'healthy'
            }
        }

        [pscustomobject]@{
            Healthy = $false
            Message = 'The health endpoint did not return status=ok.'
        }
    }
    catch {
        [pscustomobject]@{
            Healthy = $false
            Message = $_.Exception.Message
        }
    }
}

function Get-WaitressLogExcerpt {
    param(
        [Parameter(Mandatory)]
        [string]$LogFile
    )

    if (-not (Test-Path -LiteralPath $LogFile -PathType Leaf)) {
        return 'No stderr log was created.'
    }

    $lines = @(Get-Content -LiteralPath $LogFile -Tail 20 -ErrorAction SilentlyContinue)
    if ($lines.Count -eq 0) {
        return 'The stderr log is empty.'
    }

    $lines -join [Environment]::NewLine
}
