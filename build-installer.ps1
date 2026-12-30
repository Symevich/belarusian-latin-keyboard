# build-installer.ps1 - зборка аднаго EXE-інсталятара з убудаванымі KBD DLL.
#
# Вынік: dist\BelarusianLatinKeyboard-Setup.exe
# Патрабуецца .NET Framework 4.x (csc.exe ёсць у Windows 10/11 з пастаўкі).
#
# Параметры:
#   -SkipDllBuild  не перасабіраць kbdblat.dll перад зборкай EXE (узяць гатовыя з build\)

[CmdletBinding()]
param(
    [switch]$SkipDllBuild
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

function Find-Csc {
    $candidates = @(
        (Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
        (Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    throw 'Не знойдзены csc.exe (.NET Framework 4.x). Установіце .NET Framework 4.x або запусціце зборку на Windows 10/11.'
}

try {
    Write-Host ''
    Write-Host '=== Belarusian Latin Keyboard: зборка EXE-інсталятара ===' -ForegroundColor White
    Write-Host ''

    $installerDir = Get-ProjectPath 'installer'
    $distDir = Get-ProjectPath 'dist'
    $logDir = Get-ProjectPath 'build\logs'
    $x64Dll = Get-ProjectPath (Join-Path $BelLat.BuildX64Rel $BelLat.DllName)
    $wow64Dll = Get-ProjectPath (Join-Path $BelLat.BuildWow64Rel $BelLat.DllName)
    $outExe = Join-Path $distDir 'BelarusianLatinKeyboard-Setup.exe'

    if (-not $SkipDllBuild) {
        Write-Step 'Перад зборкай EXE абнаўляем KBD DLL (build.ps1)'
        & (Join-Path $script:ProjectRoot 'build.ps1')
        if ($LASTEXITCODE -ne 0) {
            throw "build.ps1 завяршыўся з кодам $LASTEXITCODE."
        }
    }
    if (-not (Test-Path -LiteralPath $x64Dll -PathType Leaf)) { throw "Не знойдзены $x64Dll. Выканайце build.ps1." }
    if (-not (Test-Path -LiteralPath $wow64Dll -PathType Leaf)) { throw "Не знойдзены $wow64Dll. Выканайце build.ps1." }

    $requiredSources = @(
        'installer\InstallerEngine.cs',
        'installer\SetupForm.cs',
        'installer\Program.cs',
        'installer\app.manifest'
    )
    foreach ($rel in $requiredSources) {
        $full = Get-ProjectPath $rel
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Не знойдзены зыходнік: $full" }
    }

    $csc = Find-Csc
    Write-Info "Кампілятар: $csc"

    New-Item -ItemType Directory -Force -Path $distDir | Out-Null
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null

    $cscArgs = @(
        '/nologo',
        '/codepage:65001',
        '/target:winexe',
        '/platform:x64',
        '/optimize+',
        '/warn:4',
        '/win32manifest:installer\app.manifest',
        ('/resource:build\x64\' + $BelLat.DllName + ',BelLat.kbdblat.x64.dll'),
        ('/resource:build\wow64\' + $BelLat.DllName + ',BelLat.kbdblat.wow64.dll'),
        '/reference:System.dll',
        '/reference:System.Core.dll',
        '/reference:System.Drawing.dll',
        '/reference:System.Windows.Forms.dll',
        ('/out:dist\' + (Split-Path -Leaf $outExe)),
        'installer\InstallerEngine.cs',
        'installer\SetupForm.cs',
        'installer\Program.cs'
    )
    if (Test-Path -LiteralPath (Get-ProjectPath 'installer\app.ico') -PathType Leaf) {
        $cscArgs = @('/win32icon:installer\app.ico') + $cscArgs
    }

    Write-Step 'Кампіляцыя C# (WinForms, x64, убудаваныя рэсурсы DLL)...'
    $result = Invoke-ProcessCapture -FilePath $csc -ArgumentList $cscArgs -WorkingDirectory $script:ProjectRoot
    $compileLog = @()
    if ($result.StdOut.Trim().Length -gt 0) { $compileLog += $result.StdOut.TrimEnd() }
    if ($result.StdErr.Trim().Length -gt 0) { $compileLog += $result.StdErr.TrimEnd() }
    $compileLog += "ExitCode: $($result.ExitCode)"
    $compileLogPath = Join-Path $logDir 'build-installer.log'
    Set-Content -LiteralPath $compileLogPath -Value ($compileLog -join [Environment]::NewLine) -Encoding UTF8

    $combined = ($result.StdOut + "`n" + $result.StdErr).Trim()
    if ($combined.Length -gt 0) {
        foreach ($line in ($combined -split "`r?`n")) {
            if ($line.Trim().Length -gt 0) { Write-Host "  $line" }
        }
    }
    if ($result.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $outExe -PathType Leaf)) {
        throw "csc.exe не сабраў інсталятар (код $($result.ExitCode)). Лог: $compileLogPath"
    }

    $machine = Get-PeMachine $outExe
    if ($machine -ne 0x8664) { throw "EXE мае machine 0x$($machine.ToString('X4')), чакалася 0x8664." }

    $exeInfo = Get-Item -LiteralPath $outExe
    $exeHash = Get-FileSha256 $outExe
    $x64Hash = Get-FileSha256 $x64Dll
    $wowHash = Get-FileSha256 $wow64Dll

    $manifest = [ordered]@{
        generatedAt   = (Get-Date).ToString('o')
        installer     = [ordered]@{
            path   = 'dist\BelarusianLatinKeyboard-Setup.exe'
            size   = [int64]$exeInfo.Length
            sha256 = $exeHash
            machine = ('0x{0:X4}' -f $machine)
        }
        embeddedDlls  = [ordered]@{
            x64   = [ordered]@{ size = (Get-Item -LiteralPath $x64Dll).Length; sha256 = $x64Hash }
            wow64 = [ordered]@{ size = (Get-Item -LiteralPath $wow64Dll).Length; sha256 = $wowHash }
        }
    }
    $manifestPath = Join-Path $distDir 'manifest.json'
    ($manifest | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $manifestPath -Encoding UTF8

    Write-Host ''
    Write-Ok 'EXE-інсталятар сабраны.'
    Write-Host ("  Файл   : {0}" -f $outExe)
    Write-Host ("  Памер  : {0} байт" -f $exeInfo.Length)
    Write-Host ("  SHA-256: {0}" -f $exeHash)
    Write-Host ("  Resource x64/WOW64: {0} / {1}" -f $x64Hash.Substring(0, 16), $wowHash.Substring(0, 16))
    Write-Host ("  Маніфест: {0}" -f $manifestPath)
    Write-Host ''
    Write-Host '  Запуск: dist\BelarusianLatinKeyboard-Setup.exe' -ForegroundColor Gray
    Write-Host ''
    exit 0
}
catch {
    Write-Host ''
    Write-Host "ПАМЫЛКА ЗБОРКІ ІНСТАЛЯТАРА: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
    exit 1
}
