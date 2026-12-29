<#
.SYNOPSIS
    Removes every Microsoft Visual C++ Redistributable installed on Windows 10 / 11.

.DESCRIPTION
    Scans the 32-bit and 64-bit "Uninstall" registry keys for Microsoft Visual C++
    Redistributable packages and runtimes (2005 to v14 / 2015 and later, x86 and x64)
    and uninstalls them silently: setup bundles first, then the MSI packages.
    Debug runtimes installed by Visual Studio and hidden components owned by a
    setup bundle are left alone. Writes a log and a CSV report.

    It is normally started by remove-vcredist.bat, which handles the administrator
    elevation and the user confirmation.

.PARAMETER DryRun
    Lists the packages and the commands that would be run, and changes nothing.
    Does not require administrator privileges.

.PARAMETER Reinstall
    After the removal, installs the latest Visual C++ v14 Redistributable
    (x64 and x86 on 64-bit Windows) with winget.

.PARAMETER Force
    Skips the confirmation prompt.

.PARAMETER OutputDir
    Folder for the log and the CSV report. Default: the script folder, or %TEMP%
    when it is not writable.

.EXAMPLE
    .\remove-vcredist.ps1 -DryRun

.EXAMPLE
    .\remove-vcredist.ps1 -Force -Reinstall

.NOTES
    Exit codes: 0 completed, 2 fatal error (nothing was changed), 10 completed
    with warnings. PowerShell itself returns 1 when it cannot run the script.
#>
#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Reinstall,
    [switch]$Force,
    [string]$OutputDir
)

if (-not $OutputDir) { $OutputDir = $PSScriptRoot }

$ErrorActionPreference = 'Continue'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$script:LogFile = $null
$script:LogDir = $null
$script:WarningCount = 0

$UninstallTimeoutSeconds = 600
$InstallerBusyTimeoutSeconds = 120
$InstallerBusyAttempts = 3

# --- Detection rules ------------------------------------------

$UninstallRegistryPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)

$VCRedistNamePattern = '^Microsoft Visual C\+\+ .*\b(Redistributable|Runtime)\b'
$ExcludedNamePattern = '\bDebug Runtime\b'
$GuidPattern = '\{[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\}'

$WingetPackageIds = [ordered]@{ x64 = 'Microsoft.VCRedist.2015+.x64'; x86 = 'Microsoft.VCRedist.2015+.x86' }
$WingetNoUpgradeExitCode = -1978335189
$ProgressBarPattern = '[{0}{1}{2}]' -f [char]0x2588, [char]0x2592, [char]0x2591

$ExitCodeResults = @{
    0    = @{ Result = 'Removed'; Success = $true; Reboot = $false }
    3010 = @{ Result = 'Removed (restart required)'; Success = $true; Reboot = $true }
    1641 = @{ Result = 'Removed (restart started)'; Success = $true; Reboot = $true }
    1605 = @{ Result = 'Already removed'; Success = $true; Reboot = $false }
    1614 = @{ Result = 'Already removed'; Success = $true; Reboot = $false }
    1602 = @{ Result = 'Failed (cancelled)'; Success = $false; Reboot = $false }
    1618 = @{ Result = 'Failed (another installation is in progress)'; Success = $false; Reboot = $false }
}

# --- Logging --------------------------------------------------

function Out-Log {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
    param([string]$Text, [string]$Color = 'Gray')

    Write-Host $Text -ForegroundColor $Color
    if ($script:LogFile) {
        try {
            $line = '{0:HH:mm:ss} {1}{2}' -f (Get-Date), $Text, [Environment]::NewLine
            [IO.File]::AppendAllText($script:LogFile, $line, $Utf8NoBom)
        }
        catch { $script:LogFile = $null }
    }
}

function Write-Status {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERR', 'SKIP', 'DRY')][string]$Level = 'INFO'
    )
    $colors = @{ INFO = 'Gray'; OK = 'Green'; WARN = 'Yellow'; ERR = 'Red'; SKIP = 'DarkGray'; DRY = 'Cyan' }
    if ($Level -eq 'WARN') { $script:WarningCount++ }
    Out-Log ('[{0,-4}] {1}' -f $Level, $Message) $colors[$Level]
}

function Write-NativeOutput {
    param([string]$Text)

    foreach ($line in ($Text -split '\r\n|\r|\n')) {
        $line = $line.Trim()
        if ($line -and $line -notmatch '^[-\\|/]$' -and $line -notmatch $ProgressBarPattern) {
            Out-Log ('       ' + $line) 'DarkGray'
        }
    }
}

function Initialize-Log {
    param([string]$Directory)

    foreach ($dir in @($Directory, $env:TEMP)) {
        if (-not $dir) { continue }
        try {
            $dir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($dir)
            $path = Join-Path $dir 'remove-vcredist-log.txt'
            [IO.File]::WriteAllText($path, '', $Utf8NoBom)
            $script:LogFile = $path
            $script:LogDir = $dir
            return
        }
        catch { continue }
    }
    $script:LogDir = $env:TEMP
}

# --- Helpers --------------------------------------------------

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Split-CommandLine {
    param([string]$CommandLine)

    $text = $CommandLine.Trim()
    if ($text -match '^"([^"]+)"\s*(.*)$') {
        return [pscustomobject]@{ FilePath = $Matches[1]; Arguments = $Matches[2].Trim() }
    }
    if ($text -match '^(.+?\.(?:exe|bat|cmd))(?:\s+(.*))?$') {
        return [pscustomobject]@{ FilePath = $Matches[1]; Arguments = ([string]$Matches[2]).Trim() }
    }
    return [pscustomobject]@{ FilePath = $text; Arguments = '' }
}

function Invoke-ExternalProcess {
    param([string]$FilePath, [string]$Arguments)

    $startArgs = @{ FilePath = $FilePath; PassThru = $true; WindowStyle = 'Hidden'; ErrorAction = 'Stop' }
    if ($Arguments) { $startArgs.ArgumentList = $Arguments }
    $process = Start-Process @startArgs
    $null = $process.Handle
    if (-not $process.WaitForExit($UninstallTimeoutSeconds * 1000)) {
        $null = & "$env:SystemRoot\System32\taskkill.exe" /PID $process.Id /T /F 2>&1
        throw "timed out after $UninstallTimeoutSeconds seconds"
    }
    return $process.ExitCode
}

function Invoke-CapturedProcess {
    param([string]$FilePath, [string]$Arguments, [int]$TimeoutSeconds)

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo $FilePath, $Arguments
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.StandardOutputEncoding = $Utf8NoBom
    $process = [System.Diagnostics.Process]::Start($startInfo)
    $output = $process.StandardOutput.ReadToEndAsync()
    if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
        $null = & "$env:SystemRoot\System32\taskkill.exe" /PID $process.Id /T /F 2>&1
        throw "timed out after $TimeoutSeconds seconds"
    }
    $text = if ($output.Wait(5000)) { $output.Result } else { '' }
    return [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $text }
}

function Wait-WindowsInstaller {
    $deadline = (Get-Date).AddSeconds($InstallerBusyTimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $mutex = $null
        try { $busy = [Threading.Mutex]::TryOpenExisting('Global\_MSIExecute', [ref]$mutex) }
        catch { $busy = $true }
        if ($mutex) { $mutex.Dispose() }
        if (-not $busy) { return }
        Start-Sleep -Seconds 5
    }
}

# --- Package detection ----------------------------------------

function Test-VCRedistEntry {
    param([string]$Name, $SystemComponent)

    if ($Name -notmatch $VCRedistNamePattern) { return $false }
    if ($Name -match $ExcludedNamePattern) { return $false }
    return ($SystemComponent -ne 1)
}

function Add-BundleSwitch {
    param([string]$Arguments)

    $result = ([string]$Arguments).Trim()
    if ($result -notmatch '(^|\s)[/-]uninstall\b') { $result += ' /uninstall' }
    if ($result -notmatch '(^|\s)[/-](quiet|q|silent|s|passive)\b') { $result += ' /quiet' }
    if ($result -notmatch '(^|\s)[/-]norestart\b') { $result += ' /norestart' }
    return $result.Trim()
}

function Get-UninstallCommand {
    param($Package)

    if (($Package.WindowsInstaller -eq 1) -or ($Package.Uninstall -match '^\s*"?msiexec')) {
        $guid = $null
        if ($Package.Key -match ('^' + $GuidPattern + '$')) { $guid = $Package.Key }
        elseif ($Package.Uninstall -match ('(' + $GuidPattern + ')')) { $guid = $Matches[1] }
        if ($guid) {
            return [pscustomobject]@{ Kind = 'MSI'; FilePath = 'msiexec.exe'; Arguments = "/x $guid /qn /norestart MSIRESTARTMANAGERCONTROL=Disable" }
        }
    }

    $commandLine = if ($Package.QuietUninstall) { $Package.QuietUninstall } else { $Package.Uninstall }
    if (-not $commandLine) { return $null }

    $command = Split-CommandLine $commandLine
    return [pscustomobject]@{ Kind = 'Bundle'; FilePath = $command.FilePath; Arguments = (Add-BundleSwitch $command.Arguments) }
}

function Get-RegistryValue {
    param([Microsoft.Win32.RegistryKey]$Key, [string]$Name)

    try { return $Key.GetValue($Name) } catch { return $null }
}

function Get-VCRedistEntry {
    $seen = @{}
    foreach ($entry in @(Get-Item -Path $UninstallRegistryPaths -ErrorAction SilentlyContinue)) {
        $name = ([string](Get-RegistryValue $entry 'DisplayName')).Trim()
        if (-not (Test-VCRedistEntry $name $null)) { continue }
        if ($seen.ContainsKey($entry.PSChildName)) { continue }
        $seen[$entry.PSChildName] = $true

        [pscustomobject]@{
            Name             = $name
            Version          = [string](Get-RegistryValue $entry 'DisplayVersion')
            Key              = $entry.PSChildName
            RegistryPath     = $entry.PSPath
            Uninstall        = [string](Get-RegistryValue $entry 'UninstallString')
            QuietUninstall   = [string](Get-RegistryValue $entry 'QuietUninstallString')
            WindowsInstaller = Get-RegistryValue $entry 'WindowsInstaller'
            SystemComponent  = Get-RegistryValue $entry 'SystemComponent'
            Command          = $null
        }
    }
}

function Get-VCRedistPackage {
    $packages = foreach ($package in @(Get-VCRedistEntry)) {
        if (-not (Test-VCRedistEntry $package.Name $package.SystemComponent)) { continue }
        $package.Command = Get-UninstallCommand $package
        $package
    }
    return @($packages | Sort-Object @{ Expression = { $_.Command.Kind -eq 'MSI' } }, Name)
}

function Get-HiddenRuntime {
    return @(Get-VCRedistEntry | Where-Object { $_.SystemComponent -eq 1 } | Sort-Object Name)
}

function Get-ExitCodeResult {
    param([int]$ExitCode)

    if ($ExitCodeResults.ContainsKey($ExitCode)) {
        $known = $ExitCodeResults[$ExitCode]
        return [pscustomobject]@{ Result = $known.Result; Success = $known.Success; Reboot = $known.Reboot }
    }
    return [pscustomobject]@{ Result = "Failed (exit code $ExitCode)"; Success = $false; Reboot = $false }
}

# --- Removal --------------------------------------------------

function Invoke-UninstallCommand {
    param($Command)

    for ($attempt = 1; ; $attempt++) {
        $exitCode = Invoke-ExternalProcess $Command.FilePath $Command.Arguments
        if ($exitCode -ne 1618 -or $attempt -ge $InstallerBusyAttempts) { return $exitCode }
        Write-Status 'Another installation is in progress: waiting for it to finish'
        Wait-WindowsInstaller
    }
}

function Uninstall-VCRedistPackage {
    param($Package)

    $row = [pscustomobject]@{
        Package     = $Package.Name
        Version     = $Package.Version
        ProductCode = $Package.Key
        Type        = [string]$Package.Command.Kind
        Result      = ''
        Reboot      = $false
    }

    Out-Log ''
    Out-Log $Package.Name 'White'

    $command = $Package.Command
    if (-not $command) {
        Write-Status 'No uninstall command in the registry' 'WARN'
        $row.Result = 'Failed (no uninstall command)'
        return $row
    }

    $display = '"{0}" {1}' -f $command.FilePath, $command.Arguments
    if ($DryRun) {
        Write-Status "Would run: $display" 'DRY'
        $row.Result = 'Dry run'
        return $row
    }

    if (-not (Test-Path -LiteralPath $Package.RegistryPath)) {
        Write-Status 'Already removed together with its setup bundle' 'SKIP'
        $row.Result = 'Already removed'
        return $row
    }

    Write-Status "Running: $display"
    try {
        $exitCode = Invoke-UninstallCommand $command
    }
    catch {
        Write-Status "Failed: $($_.Exception.Message)" 'WARN'
        $row.Result = "Failed ($($_.Exception.Message))"
        return $row
    }

    $outcome = Get-ExitCodeResult $exitCode
    $row.Result = $outcome.Result
    $row.Reboot = $outcome.Reboot
    if ($outcome.Success) { Write-Status $outcome.Result 'OK' }
    else { Write-Status $outcome.Result 'WARN' }
    return $row
}

function Get-WingetPath {
    return [string](Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
}

function Test-Winget {
    param([string]$Path)

    if (-not $Path) { return $false }
    try { return (Invoke-CapturedProcess $Path '--version' 60).ExitCode -eq 0 } catch { return $false }
}

function Install-LatestVCRedist {
    Out-Log ''
    Out-Log 'Reinstalling the latest Visual C++ v14 Redistributable (winget)' 'White'

    $architectures = if ([Environment]::Is64BitOperatingSystem) { 'x64', 'x86' } else { 'x86' }
    $winget = Get-WingetPath

    foreach ($arch in $architectures) {
        $id = $WingetPackageIds[$arch]
        $wingetArgs = "install --id $id --exact --source winget --silent --disable-interactivity --accept-package-agreements --accept-source-agreements"
        $row = [pscustomobject]@{ Package = $id; Version = ''; ProductCode = ''; Type = 'winget'; Result = ''; Reboot = $false }

        if ($DryRun) {
            Write-Status "Would run: winget $wingetArgs" 'DRY'
            $row.Result = 'Dry run'
        }
        else {
            Write-Status "Running: winget $wingetArgs"
            try {
                $run = Invoke-CapturedProcess $winget $wingetArgs $UninstallTimeoutSeconds
                Write-NativeOutput $run.Output
                if ($run.ExitCode -notin 0, $WingetNoUpgradeExitCode) { throw ('winget exit code 0x{0:X8}' -f $run.ExitCode) }
                Write-Status 'Installed' 'OK'
                $row.Result = 'Installed'
            }
            catch {
                Write-Status "Failed: $($_.Exception.Message). Install it manually from https://aka.ms/vc14/vc_redist.$arch.exe" 'WARN'
                $row.Result = "Failed ($($_.Exception.Message))"
            }
        }
        $row
    }
}

# --- MAIN ---

if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    Write-Status 'This is the 32-bit PowerShell, which cannot see the 64-bit packages: run remove-vcredist.bat or the 64-bit PowerShell. Nothing has been changed.' 'ERR'
    exit 2
}
if (-not $DryRun -and -not (Test-IsAdministrator)) {
    Write-Status 'Administrator privileges are required: run remove-vcredist.bat or an elevated PowerShell. Nothing has been changed.' 'ERR'
    exit 2
}

Initialize-Log $OutputDir
$reportFile = Join-Path $script:LogDir 'remove-vcredist-report.csv'
Remove-Item -LiteralPath $reportFile -Force -ErrorAction SilentlyContinue

$modeName = if ($DryRun) { 'DRY RUN - nothing will be changed' } else { 'removal' }
Out-Log '============================================================' 'White'
Out-Log " Microsoft Visual C++ Redistributable remover ($modeName)" 'White'
Out-Log '============================================================' 'White'
if ($script:LogFile) { Write-Status "Log: $script:LogFile" }
else { Write-Status 'The log file could not be created: messages are shown on screen only' 'WARN' }

if ($Reinstall -and -not (Test-Winget (Get-WingetPath))) {
    $advice = 'winget is missing or does not work for this account, so the latest runtime cannot be reinstalled'
    if ($DryRun) { Write-Status $advice 'WARN' }
    else {
        Write-Status "$advice. Nothing has been changed: remove without reinstalling, or install winget first." 'ERR'
        exit 2
    }
}

$packages = @(Get-VCRedistPackage)
$results = New-Object System.Collections.Generic.List[object]

Out-Log ''
if ($packages.Count -eq 0) {
    Write-Status 'No Visual C++ Redistributable found: nothing to remove' 'OK'
}
else {
    Write-Status "Found $($packages.Count) package(s):"
    for ($i = 0; $i -lt $packages.Count; $i++) {
        Out-Log ('       {0,2}. {1}  [{2}]' -f ($i + 1), $packages[$i].Name, $packages[$i].Key)
    }

    if (-not $DryRun -and -not $Force) {
        Out-Log ''
        $answer = Read-Host 'Uninstall ALL the packages listed above? (Y/N)'
        if ($answer -notmatch '^[Yy]') {
            Write-Status 'Cancelled by the user. Nothing has been changed.' 'SKIP'
            exit 0
        }
    }

    foreach ($package in $packages) {
        $results.Add((Uninstall-VCRedistPackage $package))
    }

    if (-not $DryRun) {
        Out-Log ''
        Out-Log 'Verification' 'White'
        $remaining = @(Get-VCRedistPackage)
        $hidden = @(Get-HiddenRuntime)
        foreach ($package in $remaining) {
            $row = $results | Where-Object { $_.ProductCode -eq $package.Key } | Select-Object -First 1
            if ($row -and $row.Result -like 'Failed*') {
                Write-Status "Still installed: $($package.Name) ($($row.Result))" 'WARN'
                continue
            }
            Write-Status "Still installed: $($package.Name) (it may be required by another product, e.g. Visual Studio)" 'WARN'
            if ($row) { $row.Result = 'Still installed' }
        }
        if ($hidden.Count -gt 0) {
            $level = if ($remaining.Count -eq 0) { 'WARN' } else { 'INFO' }
            Write-Status "$($hidden.Count) hidden runtime(s) still installed: used by another product (e.g. Visual Studio) or left by a damaged setup" $level
            foreach ($runtime in $hidden) { Out-Log "       $($runtime.Name)  [$($runtime.Key)]" }
        }
        elseif ($remaining.Count -eq 0) {
            Write-Status 'No Visual C++ Redistributable is left on the system' 'OK'
        }
    }
}

if ($Reinstall) {
    foreach ($row in @(Install-LatestVCRedist)) { $results.Add($row) }
}

# --- Summary --------------------------------------------------

Out-Log ''
Out-Log '============================================================' 'White'
if ($results.Count -gt 0) {
    try {
        $results | Select-Object Package, Version, ProductCode, Type, Result |
            Export-Csv -LiteralPath $reportFile -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
        Write-Status "Report: $reportFile"
    }
    catch { Write-Status "The CSV report could not be written: $($_.Exception.Message)" 'WARN' }
}

if ($DryRun) {
    Write-Status 'Dry run completed: nothing has been changed' 'DRY'
}
else {
    $removed = @($results | Where-Object { $_.Type -ne 'winget' -and ($_.Result -like 'Removed*' -or $_.Result -eq 'Already removed') }).Count
    $failed = @($results | Where-Object { $_.Result -like 'Failed*' -or $_.Result -eq 'Still installed' }).Count
    Write-Status "Removed: $removed | Failed: $failed | Warnings: $script:WarningCount"
    if (@($results | Where-Object { $_.Reboot }).Count -gt 0) {
        Out-Log '[INFO] Restart the PC to complete the removal' 'Yellow'
    }
}

if ($script:WarningCount -gt 0) { exit 10 }
exit 0
