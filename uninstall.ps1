# uninstall.ps1 - поўнае выдаленне раскладкі "БЛР ЛАЦ" (беларуская лацінка).
#
# Што робіць скрыпт:
#   1. Прыбірае запіс 0423:a0000423 з профілю бягучага карыстальніка (HKCU) праз
#      input.dll!InstallLayoutOrTip(..., ILOT_UNINSTALL) з кантраляванай зачысткай.
#   2. З правамі адміністратара выдаляе ключ HKLM\...\Keyboard Layouts\a0000423
#      і файлы kbdblat.dll з System32 і SysWOW64. Занятыя файлы плануюцца да
#      выдалення пры наступнай перазагрузцы (MoveFileEx + MOVEFILE_DELAY_UNTIL_REBOOT).
#
# Параметры:
#   -MachineOnly  службовы рэжым для elevated-дзіцячага працэса (толькі HKLM + файлы)
#   -NoElevate    службовы сцяг: не падымаць правы праз UAC

[CmdletBinding()]
param(
    [switch]$MachineOnly,
    [switch]$NoElevate
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

function Initialize-BelLatNative {
    if (-not ('BelLatNative' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class BelLatNative
{
    [DllImport("input.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool InstallLayoutOrTip(string psz, uint dwFlags);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool MoveFileExW(string lpExistingFileName, string lpNewFileName, uint dwFlags);
}
'@
    }
}

function Remove-CurrentUserLayout {
    Initialize-BelLatNative
    $tip = Get-LayoutTip
    Write-Step "Выдаленне раскладкі з профілю карыстальніка ($tip)"

    $apiOk = [BelLatNative]::InstallLayoutOrTip($tip, [uint32]1) # ILOT_UNINSTALL = 0x00000001
    if ($apiOk) {
        Write-Info 'InstallLayoutOrTip(..., ILOT_UNINSTALL) выканана.'
    }
    else {
        Write-WarnLine 'InstallLayoutOrTip(..., ILOT_UNINSTALL) вярнула FALSE - выконваем кантраляваную зачыстку запісаў HKCU.'
    }
    Start-Sleep -Milliseconds 250

    # Кантраляваная зачыстка: выдаляем толькі дакладна наш запіс <LangId>:<KLID>.
    $profileRootDotNet = 'Control Panel\International\User Profile'
    $profileRootKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($profileRootDotNet, $false)
    $subNames = @()
    if ($null -ne $profileRootKey) {
        try { $subNames = @($profileRootKey.GetSubKeyNames()) }
        finally { $profileRootKey.Close() }
    }
    $removedFromProfile = $false
    foreach ($subName in $subNames) {
        $fullPath = "$profileRootDotNet\$subName"
        $subKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($fullPath, $true)
        if ($null -eq $subKey) { continue }
        try {
            foreach ($valueName in @($subKey.GetValueNames())) {
                if ($valueName -ieq $tip) {
                    $subKey.DeleteValue($valueName, $false)
                    Write-Ok "Выдалены запіс профілю: $subName\$valueName"
                    $removedFromProfile = $true
                }
            }
        }
        finally {
            $subKey.Close()
        }
    }
    if (-not $removedFromProfile) {
        Write-Info 'У User Profile не засталося нашага запісу (уже выдалены).'
    }

    # Windows 11 можа захоўваць у Preload substitute-ID (d0010423 -> a0000423).
    # Кантраляваная зачыстка: выдаляем наш KLID або substitute, які вядзе на наш KLID, і перанумароўваем 1..N.
    $subKeyPath = 'Keyboard Layout\Substitutes'
    $subMap = @{}
    $subRead = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($subKeyPath, $false)
    if ($null -ne $subRead) {
        try {
            foreach ($subName in @($subRead.GetValueNames())) { $subMap[$subName] = [string]$subRead.GetValue($subName) }
        }
        finally { $subRead.Close() }
    }

    $preloadSubKey = 'Keyboard Layout\Preload'
    $preloadKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($preloadSubKey, $true)
    if ($null -ne $preloadKey) {
        try {
            $entries = @()
            $hadOurKlid = $false
            foreach ($valueName in @($preloadKey.GetValueNames())) {
                $value = [string]$preloadKey.GetValue($valueName)
                $isOurs = ($value -ieq $BelLat.Klid)
                if (-not $isOurs) {
                    foreach ($subName in $subMap.Keys) {
                        if ($subName -ieq $value -and $subMap[$subName] -ieq $BelLat.Klid) { $isOurs = $true; break }
                    }
                }
                if ($isOurs) {
                    $hadOurKlid = $true
                    continue
                }
                if ($valueName -match '^\d+$' -and $value.Length -gt 0) {
                    $entries += [pscustomobject]@{ Number = [int]$valueName; Value = $value }
                }
            }
            if ($hadOurKlid) {
                foreach ($valueName in @($preloadKey.GetValueNames())) {
                    $preloadKey.DeleteValue($valueName, $false)
                }
                $index = 1
                foreach ($entry in @($entries | Sort-Object Number)) {
                    $preloadKey.SetValue([string]$index, $entry.Value, [Microsoft.Win32.RegistryValueKind]::String)
                    $index++
                }
                Write-Ok "Выдалены запіс нашай раскладкі з HKCU\Keyboard Layout\Preload."
            }
            else {
                Write-Info 'У Preload нашага KLID/substitute няма (уже выдалены).'
            }
        }
        finally {
            $preloadKey.Close()
        }
    }

    # Прыбіраем substitute-мапінгі, якія вядуць на наш KLID.
    $subWrite = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($subKeyPath, $true)
    if ($null -ne $subWrite) {
        try {
            foreach ($subName in @($subWrite.GetValueNames())) {
                $target = [string]$subWrite.GetValue($subName)
                if ($subName -ieq $BelLat.Klid -or $target -ieq $BelLat.Klid) {
                    $subWrite.DeleteValue($subName, $false)
                    Write-Ok "Выдалены Substitute: $subName -> $target"
                }
            }
        }
        finally { $subWrite.Close() }
    }

    Write-Ok 'Профіль карыстальніка ачышчаны (іншыя раскладкі і мовы не закраналіся).'
}

function Remove-MachineParts {
    Write-Step 'Выдаленне раскладкі з сістэмы (HKLM + System32/SysWOW64)'
    $regPath = Get-LayoutRegistryPath
    $regExisted = $false

    if (Test-Path -LiteralPath $regPath) {
        $existing = Get-ItemProperty -LiteralPath $regPath
        $existingFile = [string]$existing.'Layout File'
        $existingId = [string]$existing.'Layout Id'
        if ($existingFile -ine $BelLat.DllName) {
            throw "Ключ $regPath належыць іншай раскладцы (Layout File='$existingFile'). Выдаленне спынена."
        }
        if ($existingId.Length -gt 0 -and $existingId -ine $BelLat.LayoutId) {
            throw "Ключ $regPath мае іншы Layout Id ('$existingId', чакаўся '$($BelLat.LayoutId)'). Выдаленне спынена."
        }
        Remove-Item -LiteralPath $regPath -Recurse -Force
        $regExisted = $true
        Write-Ok "Выдалены ключ HKLM\SYSTEM\CurrentControlSet\Control\Keyboard Layouts\$($BelLat.Klid)"
    }
    else {
        Write-Info "Ключ $regPath ужо адсутнічае."
    }

    $rebootNeeded = $false
    $targets = @(
        (Join-Path $env:SystemRoot ('System32\' + $BelLat.DllName)),
        (Join-Path $env:SystemRoot ('SysWOW64\' + $BelLat.DllName))
    )
    foreach ($target in $targets) {
        if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
            Write-Info "Файл ужо адсутнічае: $target"
            continue
        }
        try {
            Remove-Item -LiteralPath $target -Force -ErrorAction Stop
            Write-Ok "Выдалены файл: $target"
        }
        catch {
            # MOVEFILE_DELAY_UNTIL_REBOOT = 0x00000004; lpNewFileName = NULL азначае выдаленне.
            $scheduled = [BelLatNative]::MoveFileExW($target, $null, [uint32]4)
            if ($scheduled) {
                $rebootNeeded = $true
                Write-WarnLine "Файл заняты працэсам: $target. Яго выдаленне запланавана на наступную перазагрузку Windows."
            }
            else {
                $moveErr = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
                throw "Не ўдалося выдаліць $target ($($_.Exception.Message)) і не ўдалося запланаваць выдаленне пры перазагрузцы (MoveFileEx error $moveErr)."
            }
        }
    }

    return $rebootNeeded
}

function Test-InstalledFilesPresent {
    $targets = @(
        (Join-Path $env:SystemRoot ('System32\' + $BelLat.DllName)),
        (Join-Path $env:SystemRoot ('SysWOW64\' + $BelLat.DllName))
    )
    foreach ($target in $targets) {
        if (Test-Path -LiteralPath $target -PathType Leaf) { return $true }
    }
    return $false
}

try {
    Assert-64BitHost

    if (-not (Test-IsAdministrator) -and -not $MachineOnly -and $NoElevate) {
        throw 'Патрабуюцца правы адміністратара. Запусціце скрыпт без -NoElevate і пацвердзіце запыт UAC.'
    }

    # Службовы рэжым: elevated-дзіцячы працэс выдаляе машынную частку і піша лог.
    if ($MachineOnly) {
        if (-not (Test-IsAdministrator)) {
            throw 'Рэжым -MachineOnly патрабуе запуску з правамі адміністратара.'
        }
        Initialize-BelLatNative
        New-Item -ItemType Directory -Force -Path (Get-ProjectPath 'logs') | Out-Null
        $machineLog = Join-Path (Get-ProjectPath 'logs') 'uninstall-machine.log'
        $transcriptStarted = $false
        try {
            Start-Transcript -LiteralPath $machineLog -Force | Out-Null
            $transcriptStarted = $true
        }
        catch {
            Write-WarnLine "Не ўдалося пачаць транскрыпцыю лога: $($_.Exception.Message)"
        }
        $exitCode = 0
        try {
            $rebootNeeded = Remove-MachineParts
            if ($rebootNeeded) {
                Write-Host ''
                Write-WarnLine 'DLL будзе выдаленая пасля наступнай перазагрузкі Windows.'
            }
        }
        catch {
            Write-Host ''
            Write-Host "ПАМЫЛКА: $($_.Exception.Message)" -ForegroundColor Red
            Write-Host ''
            $exitCode = 1
        }
        finally {
            if ($transcriptStarted) {
                try { Stop-Transcript | Out-Null } catch { }
            }
        }
        exit $exitCode
    }

    Write-Host ''
    Write-Host '=== Belarusian Latin Keyboard: выдаленне ===' -ForegroundColor White
    Write-Host ''

    $isAdmin = Test-IsAdministrator
    $machineLogPath = Join-Path (Get-ProjectPath 'logs') 'uninstall-machine.log'
    $needsReboot = $false

    if ($isAdmin) {
        Write-Info 'Скрыпт запушчаны з правамі адміністратара: ачышчаем бягучы профіль і сістэму.'
        Remove-CurrentUserLayout
        Initialize-BelLatNative
        $needsReboot = Remove-MachineParts
    }
    else {
        Write-Info 'Крок 1/2: выдаленне з бягучага профілю карыстальніка (без правоў адміністратара).'
        Remove-CurrentUserLayout

        Write-Host ''
        Write-Step "Крок 2/2: запыт правоў адміністратара для выдалення HKLM і DLL (з'явіцца акно UAC)..."
        New-Item -ItemType Directory -Force -Path (Get-ProjectPath 'logs') | Out-Null
        if (Test-Path -LiteralPath $machineLogPath) { Remove-Item -LiteralPath $machineLogPath -Force -ErrorAction SilentlyContinue }

        try {
            $childExit = Invoke-ElevatedPowerShell -ScriptPath $PSCommandPath -Arguments @('-MachineOnly', '-NoElevate')
        }
        catch {
            throw "Профіль карыстальніка ачышчаны, але не ўдалося запусціць працэс з правамі адміністратара (UAC адхілены?): $($_.Exception.Message)"
        }
        if ($childExit -ne 0) {
            Show-LogTail -Path $machineLogPath -Lines 30
            throw "Профіль карыстальніка ачышчаны, але выдаленне з сістэмы не ўдалося (код $childExit)."
        }
        $needsReboot = Test-InstalledFilesPresent
    }

    Write-Host ''
    if ($needsReboot) {
        Write-WarnLine 'Раскладка выдаленая з рэестра і профілю. DLL была занятая працэсам і будзе выдаленая пасля перазагрузкі Windows.'
        Write-Host '  Перазагрузіце Windows, каб завяршыць выдаленне файлаў.' -ForegroundColor Yellow
        Write-Host ''
        exit 0
    }

    Write-Ok 'Выдаленне завершана поўнасцю.'
    Write-Host ''
    Write-Host '  Стандартная беларуская раскладка (00000423) і іншыя мовы не закраналіся.' -ForegroundColor Gray
    Write-Host '  Каб усталяваць зноў: .\install.ps1' -ForegroundColor Gray
    Write-Host ''
    exit 0
}
catch {
    Write-Host ''
    Write-Host "ПАМЫЛКА: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
    exit 1
}
