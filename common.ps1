# common.ps1 - агульныя налады і дапаможныя функцыі для праекта BelarusianLatinKeyboard.
# Гэты файл падключаецца праз dot-source з build.ps1 / install.ps1 / uninstall.ps1 / verify.ps1.

$script:ProjectRoot = $PSScriptRoot

# Каб беларускія паведамленні карэктна адлюстроўваліся пры перанакіраванні вываду і ў Windows Terminal.
try {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [Console]::OutputEncoding = $utf8NoBom
    $OutputEncoding = $utf8NoBom
}
catch {
    # У некаторых убудаваных хостах няма консолі - гэта не крытычна.
}

$script:BelLat = [pscustomobject]@{
    Version        = '2.1.0'
    KbdName        = 'kbdblat'
    DllName        = 'kbdblat.dll'
    DisplayName    = 'БЛР ЛАЦ'
    LanguageName   = 'Беларуская (Беларусь)'
    LanguageTag    = 'be'
    LangId         = '0423'
    Klid           = 'a0000423'
    LayoutId       = '0A23'
    ProductCode    = '{6E2D9A7C-4B1F-4C8E-9D3A-7F5B2C1E8A90}'
    SourceKlcRel   = 'src\kbdblat.klc'
    BuildRootRel   = 'build'
    BuildX64Rel    = 'build\x64'
    BuildWow64Rel  = 'build\wow64'
    MsklcRootRel   = 'tools\msklc'
    MsklcCacheRel  = 'tools\cache\MSKLC.exe'
    MsklcUrl       = 'https://download.microsoft.com/download/6/f/5/6f5ce43a-e892-4fd1-b9a6-1a0cbb64e6e2/MSKLC.exe'
    MsklcSha256    = 'CD12A6B08066133DC4AD71BDCACCF1492E3D9A1DE93CF84B7B2824309F0D7255'
    LayoutsRegPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts'
}

function Get-ProjectPath {
    param([Parameter(Mandatory = $true)][string]$RelativePath)
    return (Join-Path $script:ProjectRoot $RelativePath)
}

function Write-Step {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Write-Ok {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "  [OK] $Message" -ForegroundColor Green
}

function Write-Info {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "  [i] $Message" -ForegroundColor Gray
}

function Write-WarnLine {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "  [!] $Message" -ForegroundColor Yellow
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-64BitHost {
    if (-not [Environment]::Is64BitOperatingSystem) {
        throw 'Падтрымліваецца толькі 64-бітная Windows 10/11.'
    }
    if (-not [Environment]::Is64BitProcess) {
        throw 'Запусціце 64-бітны PowerShell: C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe.'
    }
}

function Get-LayoutRegistryPath {
    return ($script:BelLat.LayoutsRegPath + '\' + $script:BelLat.Klid)
}

function Get-LayoutTip {
    return ($script:BelLat.LangId + ':' + $script:BelLat.Klid)
}

function Format-ProcessArgument {
    param([AllowEmptyString()][string]$Value = '')
    if ($null -eq $Value) { $Value = '' }
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') {
        return $Value
    }
    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Invoke-ProcessCapture {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [string]$WorkingDirectory = $script:ProjectRoot
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.WorkingDirectory = $WorkingDirectory
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.Arguments = (@($ArgumentList | ForEach-Object { Format-ProcessArgument ([string]$_) }) -join ' ')

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    $stdout = $outTask.GetAwaiter().GetResult()
    $stderr = $errTask.GetAwaiter().GetResult()
    return [pscustomobject]@{
        ExitCode = [int]$proc.ExitCode
        StdOut   = [string]$stdout
        StdErr   = [string]$stderr
    }
}

function Get-PeMachine {
    param([Parameter(Mandatory = $true)][string]$Path)
    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    try {
        $reader = New-Object System.IO.BinaryReader($stream)
        $stream.Position = 0x3C
        $peOffset = $reader.ReadInt32()
        $stream.Position = $peOffset
        $signature = $reader.ReadUInt32()
        if ($signature -ne 0x00004550) {
            throw "Файл не з'яўляецца PE-вобразам: $Path"
        }
        return [int]$reader.ReadUInt16()
    }
    finally {
        $stream.Dispose()
    }
}

function Get-FileSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToUpperInvariant()
}

function Invoke-ElevatedPowerShell {
    param(
        [Parameter(Mandatory = $true)][string]$ScriptPath,
        [string[]]$Arguments = @()
    )
    $powershellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $powershellExe)) {
        $powershellExe = 'powershell.exe'
    }
    $allArguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Format-ProcessArgument $ScriptPath))
    foreach ($argument in $Arguments) {
        $allArguments += (Format-ProcessArgument ([string]$argument))
    }
    $argumentString = $allArguments -join ' '
    $proc = Start-Process -FilePath $powershellExe -ArgumentList $argumentString -WorkingDirectory $script:ProjectRoot -Verb RunAs -Wait -PassThru
    return [int]$proc.ExitCode
}

function Show-LogTail {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [int]$Lines = 25
    )
    if (Test-Path -LiteralPath $Path) {
        Write-Host "--- Апошнія радкі лога: $Path ---" -ForegroundColor DarkGray
        Get-Content -LiteralPath $Path -Tail $Lines -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_ }
    }
}
