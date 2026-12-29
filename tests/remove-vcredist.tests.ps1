# --- Tests for remove-vcredist.ps1 ---
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
param()

$ErrorActionPreference = 'Stop'

$scriptPath = Join-Path $PSScriptRoot '..\remove-vcredist.ps1'
$source = Get-Content -LiteralPath $scriptPath -Raw
$marker = $source.IndexOf('# --- MAIN ---')
if ($marker -lt 0) { throw 'Main marker not found in remove-vcredist.ps1' }
. ([scriptblock]::Create($source.Substring(0, $marker)))
$ErrorActionPreference = 'Stop'

# --- Relative output folder ---
$logRoot = Join-Path $env:TEMP ('script-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path "$logRoot\out" -Force
Push-Location $logRoot
try { Initialize-Log '.\out' } finally { Pop-Location }
$relativeLogFound = Test-Path -LiteralPath "$logRoot\out\remove-vcredist-log.txt"
$script:LogFile = $null
$script:LogDir = $null
Remove-Item -LiteralPath $logRoot -Recurse -Force

$script:Failures = 0
$script:Checks = 0

function Assert-Equal {
    param($Actual, $Expected, [string]$Name)
    $script:Checks++
    if ("$Actual" -ceq "$Expected") { return }
    $script:Failures++
    Write-Host "FAIL: $Name`n      expected: $Expected`n      actual:   $Actual" -ForegroundColor Red
}

Assert-Equal $relativeLogFound $true 'relative output folder follows the PowerShell location'

# --- Package detection ---
$included = @(
    'Microsoft Visual C++ 2005 Redistributable',
    'Microsoft Visual C++ 2005 Redistributable (x64)',
    'Microsoft Visual C++ 2008 Redistributable - x86 9.0.30729.6161',
    'Microsoft Visual C++ 2010  x64 Redistributable - 10.0.40219',
    'Microsoft Visual C++ 2012 Redistributable (x64) - 11.0.61030',
    'Microsoft Visual C++ 2012 x86 Minimum Runtime - 11.0.61135',
    'Microsoft Visual C++ 2013 x64 Additional Runtime - 12.0.40664',
    'Microsoft Visual C++ 2015-2022 Redistributable (x64) - 14.40.33810',
    'Microsoft Visual C++ v14 Redistributable (x86) - 14.51.36247'
)
foreach ($name in $included) {
    Assert-Equal (Test-VCRedistEntry $name $null) $true "detected: $name"
}

$excluded = @(
    'Microsoft Visual C++ 2022 X64 Debug Runtime - 14.51.36247',
    'Microsoft Visual C++ 2022 X86 Debug Runtime - 14.51.36247',
    'Microsoft Visual Studio 2010 Tools for Office Runtime (x64)',
    'Microsoft Visual C++ Compiler Package for Python 2.7',
    'Microsoft .NET Runtime - 8.0.10 (x64)',
    'Microsoft Edge WebView2 Runtime',
    'Visual C++ Redistributable Runtimes All-in-One'
)
foreach ($name in $excluded) {
    Assert-Equal (Test-VCRedistEntry $name $null) $false "ignored: $name"
}

Assert-Equal (Test-VCRedistEntry 'Microsoft Visual C++ 2022 X64 Minimum Runtime - 14.51.36247' 1) $false 'hidden bundle component ignored'
Assert-Equal (Test-VCRedistEntry 'Microsoft Visual C++ 2013 x64 Minimum Runtime - 12.0.40664' 0) $true 'visible component detected'

# --- Registry scan ---
$testKeyPath = 'Software\RemoveVCRedistTest-' + [guid]::NewGuid().ToString('N')
$regFile = Join-Path $env:TEMP ('remove-vcredist-test-' + [guid]::NewGuid().ToString('N') + '.reg')
$realUninstallPaths = $UninstallRegistryPaths
try {
    [IO.File]::WriteAllText($regFile, @"
Windows Registry Editor Version 5.00

[HKEY_CURRENT_USER\$testKeyPath\A-Damaged]
"DisplayName"="Other program"
"NoModify"=hex(4):01,00,00,00,00,00,00,00,00

[HKEY_CURRENT_USER\$testKeyPath\B-Package]
"DisplayName"="Microsoft Visual C++ 2013 Redistributable (x64) - 12.0.40664"
"UninstallString"="C:\\Cache\\vcredist_x64.exe /uninstall"

[HKEY_CURRENT_USER\$testKeyPath\C-Hidden]
"DisplayName"="Microsoft Visual C++ 2022 X64 Minimum Runtime - 14.51.36247"
"UninstallString"="MsiExec.exe /X{1D8E6291-B0D5-35EC-8441-6616F567A0F7}"
"SystemComponent"=dword:00000001

[HKEY_CURRENT_USER\$testKeyPath\D-HiddenDebug]
"DisplayName"="Microsoft Visual C++ 2022 X64 Debug Runtime - 14.51.36247"
"SystemComponent"=dword:00000001
"@, [Text.Encoding]::Unicode)
    Start-Process -FilePath reg.exe -ArgumentList "import `"$regFile`"" -WindowStyle Hidden -Wait
    Set-Variable -Name UninstallRegistryPaths -Value "HKCU:\$testKeyPath\*"
    $found = @(Get-VCRedistPackage)
    Assert-Equal $found.Count 1 'package found next to a damaged entry'
    Assert-Equal $found[0].Key 'B-Package' 'key of the package'
    Assert-Equal ((@(Get-HiddenRuntime) | ForEach-Object { $_.Name }) -join ',') 'Microsoft Visual C++ 2022 X64 Minimum Runtime - 14.51.36247' 'hidden runtimes, debug excluded'
}
finally {
    Set-Variable -Name UninstallRegistryPaths -Value $realUninstallPaths
    Remove-Item -LiteralPath $regFile -Force -ErrorAction SilentlyContinue
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($testKeyPath, $false)
}

# --- Command line parsing ---
$quoted = Split-CommandLine '"C:\ProgramData\Package Cache\{0e3bb569-69d6-4c34-bff9-c2f81db5e5f0}\VC_redist.x64.exe"  /uninstall'
Assert-Equal $quoted.FilePath 'C:\ProgramData\Package Cache\{0e3bb569-69d6-4c34-bff9-c2f81db5e5f0}\VC_redist.x64.exe' 'quoted path'
Assert-Equal $quoted.Arguments '/uninstall' 'quoted arguments'

$unquoted = Split-CommandLine 'C:\Program Files\App\uninstall.exe /remove'
Assert-Equal $unquoted.FilePath 'C:\Program Files\App\uninstall.exe' 'unquoted path with spaces'
Assert-Equal $unquoted.Arguments '/remove' 'unquoted arguments'

Assert-Equal (Add-BundleSwitch '/uninstall') '/uninstall /quiet /norestart' 'bundle switches added'
Assert-Equal (Add-BundleSwitch '/uninstall /quiet') '/uninstall /quiet /norestart' 'norestart added'
Assert-Equal (Add-BundleSwitch '/uninstall /passive /norestart') '/uninstall /passive /norestart' 'existing switches kept'
Assert-Equal (Add-BundleSwitch '') '/uninstall /quiet /norestart' 'empty arguments'

# --- Uninstall commands ---
$guid = '{1D8E6291-B0D5-35EC-8441-6616F567A0F7}'
$msi = Get-UninstallCommand ([pscustomobject]@{ Key = $guid; Uninstall = "MsiExec.exe /X$guid"; QuietUninstall = ''; WindowsInstaller = 1 })
Assert-Equal $msi.Kind 'MSI' 'msi kind'
Assert-Equal $msi.FilePath 'msiexec.exe' 'msi file'
Assert-Equal $msi.Arguments "/x $guid /qn /norestart MSIRESTARTMANAGERCONTROL=Disable" 'msi arguments'

$msiModify = Get-UninstallCommand ([pscustomobject]@{ Key = $guid; Uninstall = "MsiExec.exe /I$guid"; QuietUninstall = ''; WindowsInstaller = $null })
Assert-Equal $msiModify.Arguments "/x $guid /qn /norestart MSIRESTARTMANAGERCONTROL=Disable" 'msi /I entry is uninstalled with /x'

$bundleKey = '{0e3bb569-69d6-4c34-bff9-c2f81db5e5f0}'
$bundleExe = "C:\ProgramData\Package Cache\$bundleKey\VC_redist.x64.exe"
$bundle = Get-UninstallCommand ([pscustomobject]@{
        Key              = $bundleKey
        Uninstall        = "`"$bundleExe`"  /uninstall"
        QuietUninstall   = "`"$bundleExe`" /uninstall /quiet"
        WindowsInstaller = $null
    })
Assert-Equal $bundle.Kind 'Bundle' 'bundle with GUID in its path is not treated as MSI'
Assert-Equal $bundle.FilePath $bundleExe 'bundle file'
Assert-Equal $bundle.Arguments '/uninstall /quiet /norestart' 'bundle quiet arguments'

$bundleNoQuiet = Get-UninstallCommand ([pscustomobject]@{ Key = $bundleKey; Uninstall = "`"$bundleExe`"  /uninstall"; QuietUninstall = ''; WindowsInstaller = $null })
Assert-Equal $bundleNoQuiet.Arguments '/uninstall /quiet /norestart' 'bundle without quiet command'

$none = Get-UninstallCommand ([pscustomobject]@{ Key = 'Something'; Uninstall = ''; QuietUninstall = ''; WindowsInstaller = $null })
Assert-Equal ($null -eq $none) $true 'no uninstall command'

# --- winget ---
$captured = Invoke-CapturedProcess -FilePath "$env:SystemRoot\System32\cmd.exe" -Arguments '/c echo hello& exit 5' -TimeoutSeconds 30
Assert-Equal $captured.ExitCode 5 'captured exit code'
Assert-Equal $captured.Output.Trim() 'hello' 'captured output'
$timeoutMessage = ''
try { $null = Invoke-CapturedProcess -FilePath "$env:SystemRoot\System32\ping.exe" -Arguments '-n 30 127.0.0.1' -TimeoutSeconds 1 }
catch { $timeoutMessage = $_.Exception.Message }
Assert-Equal $timeoutMessage 'timed out after 1 seconds' 'stuck process is stopped'
Assert-Equal (Test-Winget "$env:SystemRoot\System32\whoami.exe") $false 'winget that does not answer is rejected'
Assert-Equal (Test-Winget '') $false 'missing winget is rejected'

# --- Another installation in progress ---
$script:FakeExitCodes = New-Object System.Collections.Generic.Queue[int]
$script:Waits = 0
function Invoke-ExternalProcess { return $script:FakeExitCodes.Dequeue() }
function Wait-WindowsInstaller { $script:Waits++ }
1618, 1618, 0 | ForEach-Object { $script:FakeExitCodes.Enqueue($_) }
Assert-Equal (Invoke-UninstallCommand $msi) 0 'uninstall retried while another installation is running'
Assert-Equal $script:Waits 2 'waits before each new attempt'
1618, 1618, 1618, 0 | ForEach-Object { $script:FakeExitCodes.Enqueue($_) }
Assert-Equal (Invoke-UninstallCommand $msi) 1618 'gives up after three attempts'

# --- Exit codes ---
Assert-Equal (Get-ExitCodeResult 0).Success $true 'exit 0 succeeds'
Assert-Equal (Get-ExitCodeResult 3010).Reboot $true 'exit 3010 requires a restart'
Assert-Equal (Get-ExitCodeResult 1605).Result 'Already removed' 'exit 1605 already removed'
Assert-Equal (Get-ExitCodeResult 1618).Success $false 'exit 1618 fails'
Assert-Equal (Get-ExitCodeResult 1603).Result 'Failed (exit code 1603)' 'unknown exit code'

# --- Result ---
if ($script:Failures -gt 0) {
    Write-Host "$script:Failures of $script:Checks checks failed" -ForegroundColor Red
    exit 1
}
Write-Host "All $script:Checks checks passed" -ForegroundColor Green
exit 0
