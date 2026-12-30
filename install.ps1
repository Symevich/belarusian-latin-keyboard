# install.ps1 - устаноўка раскладкі "БЛР ЛАЦ" (беларуская лацінка) для Windows 10/11 x64.
#
# Што робіць скрыпт:
#   1. Пры неабходнасці збірае build\x64\kbdblat.dll і build\wow64\kbdblat.dll (build.ps1).
#   2. З правамі адміністратара капіюе DLL у System32 (x64) і SysWOW64 (WOW64),
#      стварае ключ HKLM\SYSTEM\CurrentControlSet\Control\Keyboard Layouts\a0000423.
#   3. Без правоў адміністратара (у тваім звычайным профілі) прывязвае раскладку
#      да мовы be-BY праз афіцыйную функцыю input.dll!InstallLayoutOrTip("0423:a0000423").
#
# Параметры:
#   -Rebuild        перасабраць DLL перад устаноўкай
#   -NoUserBinding  зарэгістраваць толькі ў сістэме (HKLM + DLL), не дадаваць у профіль
#   -MachineOnly    службовы рэжым для elevated-дзіцячага працэса (толькі машынная частка)
#   -NoElevate      службовы сцяг: не спрабаваць самастойна падняць правы праз UAC

[CmdletBinding()]
param(
    [switch]$Rebuild,
    [switch]$NoUserBinding,
    [switch]$MachineOnly,
    [switch]$NoElevate
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

function Ensure-BuildReady {
    $x64Dll = Join-Path (Get-ProjectPath $BelLat.BuildX64Rel) $BelLat.DllName
    $wow64Dll = Join-Path (Get-ProjectPath $BelLat.BuildWow64Rel) $BelLat.DllName
    if ($Rebuild -or -not (Test-Path -LiteralPath $x64Dll -PathType Leaf) -or -not (Test-Path -LiteralPath $wow64Dll -PathType Leaf)) {
        Write-Step 'Зборка KBD DLL перад устаноўкай'
        $buildScript = Join-Path $script:ProjectRoot 'build.ps1'
        & $buildScript
        if ($LASTEXITCODE -ne 0) {
            throw "build.ps1 завяршыўся з кодам $LASTEXITCODE."
        }
        if (-not (Test-Path -LiteralPath $x64Dll -PathType Leaf) -or -not (Test-Path -LiteralPath $wow64Dll -PathType Leaf)) {
            throw 'Пасля зборкі не знойдзены патрэбныя DLL у build\x64 і build\wow64.'
        }
    }
    else {
        Write-Info 'Выкарыстоўваюцца гатовыя DLL з build\x64 і build\wow64 (перасабраць: -Rebuild).'
    }
}

function Copy-LayoutBinary {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    $destDir = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $destDir -PathType Container)) {
        throw "Не існуе каталог прызначэння: $destDir"
    }
    if (Test-Path -LiteralPath $Destination -PathType Leaf) {
        if ((Get-FileSha256 $Destination) -eq (Get-FileSha256 $Source)) {
            Write-Info "$Destination ужо актуальны."
            return
        }
        Write-Info "Абнаўляем $Destination..."
    }
    else {
        Write-Info "Капіюем $Source -> $Destination"
    }
    try {
        Copy-Item -LiteralPath $Source -Destination $Destination -Force -ErrorAction Stop
    }
    catch {
        throw "Не ўдалося скапіяваць DLL у ${Destination}: $($_.Exception.Message) Калі раскладка ўжо выкарыстоўваецца, спачатку выканайце uninstall.ps1 і перазагрузіце сістэму."
    }
    Write-Ok "Скапіявана: $Destination"
}

function Install-MachineParts {
    Write-Step 'Рэгістрацыя раскладкі ў сістэме (HKLM + System32/SysWOW64)'

    $srcX64 = Join-Path (Get-ProjectPath $BelLat.BuildX64Rel) $BelLat.DllName
    $srcWow64 = Join-Path (Get-ProjectPath $BelLat.BuildWow64Rel) $BelLat.DllName
    if (-not (Test-Path -LiteralPath $srcX64 -PathType Leaf)) { throw "Не знойдзены $srcX64. Спачатку выканайце build.ps1." }
    if (-not (Test-Path -LiteralPath $srcWow64 -PathType Leaf)) { throw "Не знойдзены $srcWow64. Спачатку выканайце build.ps1." }
    if ((Get-PeMachine $srcX64) -ne 0x8664) { throw "$srcX64 не з'яўляецца x64 PE-вобразам." }
    if ((Get-PeMachine $srcWow64) -ne 0x014C) { throw "$srcWow64 не з'яўляецца x86/WOW64 PE-вобразам." }

    $regPath = Get-LayoutRegistryPath
    if (Test-Path -LiteralPath $regPath) {
        $existing = Get-ItemProperty -LiteralPath $regPath
        $existingFile = [string]$existing.'Layout File'
        $existingId = [string]$existing.'Layout Id'
        if (($existingFile -ine $BelLat.DllName) -or ($existingId -ine $BelLat.LayoutId)) {
            throw "Ключ $regPath ужо заняты іншай раскладкай (Layout File='$existingFile', Layout Id='$existingId'). Устаноўка спынена, каб нічога не пашкодзіць."
        }
        Write-Info "Ключ $regPath ужо існуе і належыць гэтай раскладцы - абнаўляем яго."
    }

    # Layout Id павінен быць унікальным сярод усіх зарэгістраваных раскладак.
    $layoutIdUpper = $BelLat.LayoutId.ToUpperInvariant()
    foreach ($sub in (Get-ChildItem -LiteralPath $BelLat.LayoutsRegPath -ErrorAction Stop)) {
        if ($sub.PSChildName -ieq $BelLat.Klid) { continue }
        $props = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
        if ($null -eq $props) { continue }
        $prop = $props.PSObject.Properties['Layout Id']
        if ($null -ne $prop -and ([string]$prop.Value).Trim().ToUpperInvariant() -eq $layoutIdUpper) {
            throw "Layout Id $($BelLat.LayoutId) ужо выкарыстоўваецца раскладкай $($sub.PSChildName) ('$([string]$props.'Layout Text')'). Змяніце LayoutId у common.ps1 і перарэгіструйце раскладку."
        }
    }

    $system32 = Join-Path $env:SystemRoot 'System32'
    $sysWow64 = Join-Path $env:SystemRoot 'SysWOW64'
    $destX64 = Join-Path $system32 $BelLat.DllName
    Copy-LayoutBinary -Source $srcX64 -Destination $destX64
    if (Test-Path -LiteralPath $sysWow64 -PathType Container) {
        Copy-LayoutBinary -Source $srcWow64 -Destination (Join-Path $sysWow64 $BelLat.DllName)
    }
    else {
        Write-WarnLine "Каталог $sysWow64 не знойдзены - WOW64 DLL не скапіяваная (32-бітныя праграмы могуць не бачыць раскладку)."
    }

    $subKeyPath = "SYSTEM\CurrentControlSet\Control\Keyboard Layouts\$($BelLat.Klid)"
    $regKey = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($subKeyPath)
    if ($null -eq $regKey) { throw "Не ўдалося адкрыць для запісу HKLM\$subKeyPath." }
    try {
        $regKey.SetValue('Layout Text', $BelLat.DisplayName, [Microsoft.Win32.RegistryValueKind]::String)
        $regKey.SetValue('Layout File', $BelLat.DllName, [Microsoft.Win32.RegistryValueKind]::String)
        $regKey.SetValue('Layout Id', $BelLat.LayoutId, [Microsoft.Win32.RegistryValueKind]::String)
        $regKey.SetValue('Layout Product Code', $BelLat.ProductCode, [Microsoft.Win32.RegistryValueKind]::String)
        $regKey.SetValue('Layout Display Name', $BelLat.DisplayName, [Microsoft.Win32.RegistryValueKind]::String)
        $regKey.SetValue('Custom Language Name', $BelLat.LanguageName, [Microsoft.Win32.RegistryValueKind]::String)
        $regKey.SetValue('Custom Language Display Name', "@%SystemRoot%\System32\$($BelLat.DllName),-1100", [Microsoft.Win32.RegistryValueKind]::ExpandString)
    }
    finally {
        $regKey.Close()
    }

    $verifyKey = Get-ItemProperty -LiteralPath $regPath
    if (([string]$verifyKey.'Layout File' -ine $BelLat.DllName) -or ([string]$verifyKey.'Layout Id' -ine $BelLat.LayoutId)) {
        throw "Праверка запісу рэестра $regPath не прайшла."
    }
    Write-Ok "HKLM\SYSTEM\CurrentControlSet\Control\Keyboard Layouts\$($BelLat.Klid)"
    Write-Info "Layout Text = $($BelLat.DisplayName); Layout File = $($BelLat.DllName); Layout Id = $($BelLat.LayoutId)"
    Write-Info "Layout Display Name = $($BelLat.DisplayName) (REG_SZ)"
}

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

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr LoadKeyboardLayoutW(string pwszKLID, uint flags);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool MoveFileExW(string lpExistingFileName, string lpNewFileName, uint dwFlags);
}
'@
    }
}

function Register-CurrentUserLayout {
    Initialize-BelLatNative
    $tip = Get-LayoutTip
    Write-Step "Прывязка да беларускай мовы (be-BY) у профілі карыстальніка: $tip"

    $ok = [BelLatNative]::InstallLayoutOrTip($tip, [uint32]0)
    if (-not $ok) {
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "InstallLayoutOrTip('$tip', 0) вярнула FALSE (Win32 error $err). Машынная частка зарэгістраваная, але раскладка не дададзеная ў профіль."
    }
    Start-Sleep -Milliseconds 250

    $userProfilePath = "HKCU:\Control Panel\International\User Profile\$($BelLat.LanguageTag)"
    $profileOk = $false
    if (Test-Path -LiteralPath $userProfilePath) {
        $profileKey = Get-Item -LiteralPath $userProfilePath
        foreach ($valueName in $profileKey.GetValueNames()) {
            if ($valueName -ieq $tip) { $profileOk = $true; break }
        }
    }
    if (-not $profileOk) {
        throw "Пасля InstallLayoutOrTip запіс $tip не з'явіўся ў $userProfilePath."
    }
    Write-Ok "Профіль: HKCU\Control Panel\International\User Profile\$($BelLat.LanguageTag) -> $tip"

    # Windows 11 часта піша ў Preload substitute-ID (d0010423 -> a0000423), а не сам KLID.
    $preloadOk = $false
    $preloadDetail = ''
    $substitutes = @{}
    $subKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Keyboard Layout\Substitutes', $false)
    if ($subKey) {
        try {
            foreach ($subName in $subKey.GetValueNames()) { $substitutes[$subName] = [string]$subKey.GetValue($subName) }
        }
        finally { $subKey.Close() }
    }
    $preloadSubKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Keyboard Layout\Preload', $false)
    if ($preloadSubKey) {
        try {
            foreach ($valueName in $preloadSubKey.GetValueNames()) {
                $value = [string]$preloadSubKey.GetValue($valueName)
                if ($value -ieq $BelLat.Klid) { $preloadOk = $true; $preloadDetail = $value; break }
                foreach ($subName in $substitutes.Keys) {
                    if ($subName -ieq $value -and $substitutes[$subName] -ieq $BelLat.Klid) {
                        $preloadOk = $true
                        $preloadDetail = "$value -> $($substitutes[$subName])"
                        break
                    }
                }
                if ($preloadOk) { break }
            }
        }
        finally { $preloadSubKey.Close() }
    }
    if ($preloadOk) {
        Write-Ok "Preload: $preloadDetail зарэгістраваны для аўтазагрузкі раскладкі."
    }
    else {
        Write-WarnLine "У HKCU\Keyboard Layout\Preload няма $($BelLat.Klid) (ні напрамую, ні праз Substitutes) - раскладка можа не захавацца пасля перазагрузкі."
    }

    # KLF_NOTELLSHELL = 0x80: загружаем у сістэму, не робячы раскладку актыўнай.
    $hkl = [BelLatNative]::LoadKeyboardLayoutW($BelLat.Klid, [uint32]0x80)
    if ($hkl -eq [IntPtr]::Zero) {
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        Write-WarnLine "LoadKeyboardLayout не загрузіла раскладку адразу (памылка $err). Магчыма, патрэбны выхад і паўторны ўваход у сістэму."
    }
    else {
        Write-Ok ("Раскладка загружаная ў бягучую сесію (HKL 0x{0:X})." -f $hkl.ToInt64())
    }

    try {
        $lang = Get-WinUserLanguageList | Where-Object { $_.LanguageTag -ieq $BelLat.LanguageTag } | Select-Object -First 1
        if ($null -ne $lang) {
            $tipFound = $false
            foreach ($t in $lang.InputMethodTips) {
                if ($t -ieq $tip) { $tipFound = $true; break }
            }
            if ($tipFound) {
                Write-Ok "Get-WinUserLanguageList: $($BelLat.LanguageTag) -> $tip"
            }
            else {
                Write-WarnLine "Get-WinUserLanguageList пакуль не паказвае $tip (можа спатрэбіцца новы працэс або перазахад у сістэму)."
            }
        }
    }
    catch {
        Write-Info "Не ўдалося прачытаць Get-WinUserLanguageList: $($_.Exception.Message)"
    }
}

try {
    Assert-64BitHost

    # Службовы рэжым: elevated-дзіцячы працэс выконвае толькі машынную частку і піша лог.
    if ($MachineOnly) {
        if (-not (Test-IsAdministrator)) {
            throw 'Рэжым -MachineOnly патрабуе запуску з правамі адміністратара.'
        }
        New-Item -ItemType Directory -Force -Path (Get-ProjectPath 'logs') | Out-Null
        $machineLog = Join-Path (Get-ProjectPath 'logs') 'install-machine.log'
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
            Install-MachineParts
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
    Write-Host '=== Belarusian Latin Keyboard: устаноўка ===' -ForegroundColor White
    Write-Host ''

    $isAdmin = Test-IsAdministrator
    $machineLogPath = Join-Path (Get-ProjectPath 'logs') 'install-machine.log'

    if (-not $isAdmin) {
        if ($NoElevate) {
            throw 'Патрабуюцца правы адміністратара. Запусціце скрыпт без -NoElevate і пацвердзіце запыт UAC.'
        }

        Ensure-BuildReady

        Write-Step "Запыт правоў адміністратара для рэгістрацыі DLL (з'явіцца акно UAC)..."
        New-Item -ItemType Directory -Force -Path (Get-ProjectPath 'logs') | Out-Null
        if (Test-Path -LiteralPath $machineLogPath) { Remove-Item -LiteralPath $machineLogPath -Force -ErrorAction SilentlyContinue }

        try {
            $childExit = Invoke-ElevatedPowerShell -ScriptPath $PSCommandPath -Arguments @('-MachineOnly', '-NoElevate')
        }
        catch {
            throw "Не ўдалося запусціць працэс з правамі адміністратара (UAC адхілены?): $($_.Exception.Message)"
        }
        if ($childExit -ne 0) {
            Show-LogTail -Path $machineLogPath -Lines 30
            throw "Рэгістрацыя ў сістэме не ўдалася (код $childExit)."
        }

        if (-not $NoUserBinding) {
            Register-CurrentUserLayout
        }
        else {
            Write-Info 'Прывязка да бягучага карыстальніка прапушчана (-NoUserBinding).'
        }
    }
    else {
        Ensure-BuildReady
        Install-MachineParts
        if (-not $NoUserBinding) {
            Register-CurrentUserLayout
        }
        else {
            Write-Info 'Прывязка да бягучага карыстальніка прапушчана (-NoUserBinding).'
        }
    }

    Write-Host ''
    Write-Ok 'Устаноўка завершана.'
    Write-Host ''
    Write-Host "  Раскладка: $($BelLat.DisplayName) (KLID $($BelLat.Klid), мова $($BelLat.LanguageTag) / LANGID $($BelLat.LangId))" -ForegroundColor Gray
    Write-Host '  ВАЖНА: перад першым пераключэннем на «БЛР ЛАЦ» абавязкова выйдзіце і ўвайдзіце ў сістэму або перазагрузіце Windows.' -ForegroundColor Yellow
    Write-Host '  На Windows 11 спроба пераключыцца адразу пасля ўстаноўкі прыводзіць да краху Explorer (вядомы баг InputSwitch.dll).' -ForegroundColor Yellow
    Write-Host '  Пасля ўваходу: Win+Space (надзейна), таксама Ctrl+Shift / Alt+Shift паводле вашых налад. Шукайце "БЛР ЛАЦ".' -ForegroundColor Gray
    Write-Host '  Праверка: .\verify.ps1 (або .\verify.ps1 -InstalledOnly)' -ForegroundColor Gray
    Write-Host ''
    exit 0
}
catch {
    Write-Host ''
    Write-Host "ПАМЫЛКА: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
    exit 1
}
