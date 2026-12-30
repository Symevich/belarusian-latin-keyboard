# build.ps1 - зборка kbdblat.dll з дапамогай kbdutool.exe з MSKLC 1.4.
# Стварае:
#   build\x64\kbdblat.dll    - 64-бітная KBD DLL для C:\Windows\System32
#   build\wow64\kbdblat.dll  - 32-бітная WOW64 KBD DLL для C:\Windows\SysWOW64
#
# Калі MSKLC няма ў tools\msklc, скрыпт спампуе афіцыйны MSKLC.exe з сайта Microsoft,
# праверыць SHA-256 і распакуе яго ў tools\msklc (без усталявання ў сістэму).

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$klcSource = Get-ProjectPath $BelLat.SourceKlcRel
$msklcRoot = Get-ProjectPath $BelLat.MsklcRootRel
$msklcCache = Get-ProjectPath $BelLat.MsklcCacheRel
$buildRoot = Get-ProjectPath $BelLat.BuildRootRel
$logDir = Join-Path $buildRoot 'logs'

function Assert-FileExists {
    param([Parameter(Mandatory = $true)][string]$Path, [string]$Hint = '')
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        $message = "Не знойдзены файл: $Path"
        if ($Hint) { $message += " $Hint" }
        throw $message
    }
}

function Install-MsklcPortable {
    Write-Step 'MSKLC 1.4 не знойдзены ў tools\msklc - рыхтуем партатыўную копію'

    $cacheDir = Split-Path -Parent $msklcCache
    New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null

    if (Test-Path -LiteralPath $msklcCache -PathType Leaf) {
        $existingHash = Get-FileSha256 $msklcCache
        if ($existingHash -ne $BelLat.MsklcSha256) {
            Write-WarnLine "Кэш $msklcCache мае няправільны SHA-256 ($existingHash) - спампоўваем нанова."
            Remove-Item -LiteralPath $msklcCache -Force
        }
    }

    if (-not (Test-Path -LiteralPath $msklcCache -PathType Leaf)) {
        Write-Info "Спампоўваем $($BelLat.MsklcUrl)"
        $downloaded = $false
        $curl = Get-Command 'curl.exe' -ErrorAction SilentlyContinue
        if ($curl) {
            $res = Invoke-ProcessCapture -FilePath $curl.Source -ArgumentList @('-fsSL', '--retry', '3', '--max-time', '240', '-o', $msklcCache, $BelLat.MsklcUrl)
            if ($res.ExitCode -eq 0 -and (Test-Path -LiteralPath $msklcCache -PathType Leaf)) {
                $downloaded = $true
            }
            else {
                Write-WarnLine "curl.exe не здолеў спампаваць файл (код $($res.ExitCode)): $($res.StdErr.Trim())"
            }
        }
        if (-not $downloaded) {
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -Uri $BelLat.MsklcUrl -OutFile $msklcCache -UseBasicParsing -ErrorAction Stop
                $downloaded = $true
            }
            catch {
                throw "Не ўдалося спампаваць MSKLC.exe: $($_.Exception.Message)"
            }
        }
    }

    $actualHash = Get-FileSha256 $msklcCache
    if ($actualHash -ne $BelLat.MsklcSha256) {
        throw "SHA-256 файла MSKLC.exe не супадае! Чакалася $($BelLat.MsklcSha256), атрымана $actualHash. Файл: $msklcCache"
    }

    $sfxDir = Join-Path $buildRoot '.msklc-sfx'
    if (Test-Path -LiteralPath $sfxDir) { Remove-Item -LiteralPath $sfxDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $sfxDir | Out-Null

    $tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
    $extracted = $false
    if (Test-Path -LiteralPath $tarExe -PathType Leaf) {
        $res = Invoke-ProcessCapture -FilePath $tarExe -ArgumentList @('-xf', $msklcCache, '-C', $sfxDir)
        if ($res.ExitCode -eq 0) { $extracted = $true }
        else { Write-WarnLine "tar.exe не распакаваў MSKLC.exe (код $($res.ExitCode)): $($res.StdErr.Trim())" }
    }
    if (-not $extracted) {
        $sevenZip = Get-Command '7z.exe' -ErrorAction SilentlyContinue
        if (-not $sevenZip -and (Test-Path -LiteralPath 'C:\ProgramData\chocolatey\tools\7z.exe')) {
            $sevenZip = Get-Item -LiteralPath 'C:\ProgramData\chocolatey\tools\7z.exe'
        }
        if ($sevenZip) {
            $sevenZipPath = if ($sevenZip.Source) { $sevenZip.Source } else { $sevenZip.FullName }
            $res = Invoke-ProcessCapture -FilePath $sevenZipPath -ArgumentList @('x', '-y', "-o$sfxDir", $msklcCache)
            if ($res.ExitCode -eq 0) { $extracted = $true }
        }
    }

    $msiPath = Get-ChildItem -LiteralPath $sfxDir -Recurse -Filter 'MSKLC.msi' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $msiPath) {
        throw "Не ўдалося знайсці MSKLC.msi унуры MSKLC.exe. Распакуйце MSKLC.exe уручную або ўсталюйце MSKLC 1.4 і паўтарыце зборку."
    }

    if (Test-Path -LiteralPath $msklcRoot) { Remove-Item -LiteralPath $msklcRoot -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $msklcRoot | Out-Null
    $msiLog = Join-Path $logDir 'msklc-extract.log'
    Write-Info "Распакоўваем MSKLC.msi (адміністрацыйная ўстаноўка ў $msklcRoot)..."
    $msiArgs = @('/a', $msiPath.FullName, '/qn', "TARGETDIR=$msklcRoot", '/L*v', $msiLog)
    $msiRes = Invoke-ProcessCapture -FilePath 'msiexec.exe' -ArgumentList $msiArgs
    if ($msiRes.ExitCode -ne 0) {
        throw "msiexec /a завяршыўся з кодам $($msiRes.ExitCode). Глядзіце лог: $msiLog"
    }

    Remove-Item -LiteralPath $sfxDir -Recurse -Force -ErrorAction SilentlyContinue

    $required = @(
        'bin\i386\kbdutool.exe',
        'bin\i386\rc.exe',
        'bin\i386\link.exe',
        'bin\i386\amd64\cl.exe',
        'inc\kbd.h',
        'inc\windows.h'
    )
    foreach ($rel in $required) {
        Assert-FileExists -Path (Join-Path $msklcRoot $rel) -Hint 'Распакаванне MSKLC выглядае няпоўным.'
    }
    Write-Ok 'Партатыўная копія MSKLC 1.4 гатовая.'
}

function Assert-KlcSource {
    Assert-FileExists -Path $klcSource -Hint 'Зыходнік .klc павінен ляжаць у src\kbdblat.klc.'
    $bytes = [System.IO.File]::ReadAllBytes($klcSource)
    if ($bytes.Length -lt 4 -or $bytes[0] -ne 0xFF -or $bytes[1] -ne 0xFE) {
        throw "Файл $klcSource павінен быць у кадыроўцы UTF-16 LE з BOM (FF FE)."
    }
}

function Invoke-KbdBuild {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$ArchSwitch,
        [Parameter(Mandatory = $true)][string]$DestinationDir,
        [Parameter(Mandatory = $true)][int]$ExpectedMachine,
        [Parameter(Mandatory = $true)][string]$LogName
    )

    $kbdutool = Join-Path $msklcRoot 'bin\i386\kbdutool.exe'
    $workDir = Join-Path $buildRoot (Join-Path 'work' $Label)
    if (Test-Path -LiteralPath $workDir) { Remove-Item -LiteralPath $workDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $workDir | Out-Null
    $klcFileName = Split-Path -Leaf $klcSource
    Copy-Item -LiteralPath $klcSource -Destination (Join-Path $workDir $klcFileName) -Force

    Write-Step "Зборка ${Label}: kbdutool.exe -n -v -w -u $ArchSwitch $klcFileName"
    $res = Invoke-ProcessCapture -FilePath $kbdutool -ArgumentList @('-n', '-v', '-w', '-u', $ArchSwitch, $klcFileName) -WorkingDirectory $workDir

    $logText = @()
    if ($res.StdOut.Trim().Length -gt 0) { $logText += $res.StdOut.TrimEnd() }
    if ($res.StdErr.Trim().Length -gt 0) { $logText += $res.StdErr.TrimEnd() }
    $logText += "ExitCode: $($res.ExitCode)"
    $logPath = Join-Path $logDir $LogName
    Set-Content -LiteralPath $logPath -Value ($logText -join [Environment]::NewLine) -Encoding UTF8

    $combined = ($res.StdOut + "`n" + $res.StdErr)
    foreach ($line in ($combined -split "`r?`n")) {
        if ($line.Trim().Length -gt 0) { Write-Host "  $line" }
    }

    if ($res.ExitCode -ne 0 -or $combined -match '(?im)^\s*Error\s+\d+') {
        throw "kbdutool не сабраў $Label (код $($res.ExitCode)). Поўны лог: $logPath"
    }

    $producedDll = Join-Path $workDir $BelLat.DllName
    if (-not (Test-Path -LiteralPath $producedDll -PathType Leaf)) {
        $found = Get-ChildItem -LiteralPath $workDir -Filter '*.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) {
            throw "kbdutool стварыў $($found.Name), а чакаўся $($BelLat.DllName). Праверце радок KBD у .klc."
        }
        throw "kbdutool не стварыў DLL у $workDir. Лог: $logPath"
    }

    $actualMachine = Get-PeMachine -Path $producedDll
    if ($actualMachine -ne $ExpectedMachine) {
        throw "Няправільная архітэктура $Label DLL: атрымана 0x$($actualMachine.ToString('X4')), чакалася 0x$($ExpectedMachine.ToString('X4'))."
    }

    New-Item -ItemType Directory -Force -Path $DestinationDir | Out-Null
    $destinationDll = Join-Path $DestinationDir $BelLat.DllName
    Copy-Item -LiteralPath $producedDll -Destination $destinationDll -Force

    $info = Get-Item -LiteralPath $destinationDll
    return [pscustomobject]@{
        Label    = $Label
        Path     = $destinationDll
        Machine  = ('0x{0:X4}' -f $actualMachine)
        Size     = [int64]$info.Length
        Sha256   = (Get-FileSha256 $destinationDll)
        Log      = $logPath
    }
}

function Write-Manifest {
    param([object[]]$Builds)
    $manifest = [ordered]@{
        generatedAt = (Get-Date).ToString('o')
        layout      = [ordered]@{
            name        = $BelLat.DisplayName
            kbdName     = $BelLat.KbdName
            dll         = $BelLat.DllName
            klid        = $BelLat.Klid
            layoutId    = $BelLat.LayoutId
            langId      = $BelLat.LangId
            languageTag = $BelLat.LanguageTag
        }
        source      = [ordered]@{
            path   = $BelLat.SourceKlcRel
            sha256 = (Get-FileSha256 $klcSource)
        }
        builds      = @($Builds | ForEach-Object {
            [ordered]@{
                label   = $_.Label
                path    = $_.Path.Substring($script:ProjectRoot.Length + 1)
                machine = $_.Machine
                size    = $_.Size
                sha256  = $_.Sha256
            }
        })
    }
    $manifestPath = Join-Path $buildRoot 'manifest.json'
    ($manifest | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $manifestPath -Encoding UTF8
    return $manifestPath
}

try {
    Write-Host ''
    Write-Host '=== Belarusian Latin Keyboard: зборка KBD DLL ===' -ForegroundColor White
    Write-Host ''

    $localKbdutool = Join-Path $msklcRoot 'bin\i386\kbdutool.exe'
    $localX64Compiler = Join-Path $msklcRoot 'bin\i386\amd64\cl.exe'
    $localKbdHeader = Join-Path $msklcRoot 'inc\kbd.h'
    if (-not ((Test-Path -LiteralPath $localKbdutool -PathType Leaf) -and
              (Test-Path -LiteralPath $localX64Compiler -PathType Leaf) -and
              (Test-Path -LiteralPath $localKbdHeader -PathType Leaf))) {
        Install-MsklcPortable
    }
    else {
        Write-Info "Выкарыстоўваем MSKLC з $msklcRoot"
    }

    Assert-KlcSource
    New-Item -ItemType Directory -Force -Path $buildRoot | Out-Null
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null

    $builds = @()
    $builds += Invoke-KbdBuild -Label 'x64' -ArchSwitch '-m' -DestinationDir (Get-ProjectPath $BelLat.BuildX64Rel) -ExpectedMachine 0x8664 -LogName 'build-x64.log'
    $builds += Invoke-KbdBuild -Label 'wow64' -ArchSwitch '-o' -DestinationDir (Get-ProjectPath $BelLat.BuildWow64Rel) -ExpectedMachine 0x014C -LogName 'build-wow64.log'

    $manifestPath = Write-Manifest -Builds $builds

    Write-Host ''
    Write-Ok 'Зборка паспяхова завершана.'
    foreach ($b in $builds) {
        $hashShort = $b.Sha256.Substring(0, 16) + '...'
        Write-Host ("  {0,-5} : {1} ({2} байт, machine {3}, SHA-256 {4})" -f $b.Label, $b.Path, $b.Size, $b.Machine, $hashShort)
    }
    Write-Host "  Маніфест: $manifestPath"
    Write-Host ''
    Write-Host '  Наступны крок: .\install.ps1' -ForegroundColor Gray
    Write-Host ''
    exit 0
}
catch {
    Write-Host ''
    Write-Host "ПАМЫЛКА ЗБОРКІ: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
    exit 1
}
