# verify.ps1 - праверка сабраных DLL і (пры наяўнасці) устаноўленай раскладкі.
#
# Параметры:
#   -BuildOnly      правяраць толькі файлы build\x64 і build\wow64 (без сістэмы)
#   -InstalledOnly  правяраць толькі ўстаноўленую раскладку (HKLM, HKCU, ToUnicodeEx)
#   (без параметраў) правярае build; калі раскладка ўстаноўленая - правярае і яе.

[CmdletBinding()]
param(
    [switch]$BuildOnly,
    [switch]$InstalledOnly
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

function Initialize-VerifyTypes {
    if (-not ('BelLatKbdInspector' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class BelLatKbdInspector
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr LoadLibraryExW(string lpLibFileName, IntPtr hFile, uint dwFlags);

    [DllImport("kernel32.dll", CharSet = CharSet.Ansi, SetLastError = true, ExactSpelling = true)]
    private static extern IntPtr GetProcAddress(IntPtr hModule, string procName);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool FreeLibrary(IntPtr hModule);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate IntPtr KbdLayerDescriptorFn();

    public static string[] Inspect(string dllPath)
    {
        IntPtr module = LoadLibraryExW(dllPath, IntPtr.Zero, 0x00000008);
        if (module == IntPtr.Zero)
            throw new Exception("LoadLibraryExW: Win32 error " + Marshal.GetLastWin32Error());
        try
        {
            IntPtr proc = GetProcAddress(module, "KbdLayerDescriptor");
            if (proc == IntPtr.Zero)
                throw new Exception("Export KbdLayerDescriptor not found");
            KbdLayerDescriptorFn fn = (KbdLayerDescriptorFn)Marshal.GetDelegateForFunctionPointer(proc, typeof(KbdLayerDescriptorFn));
            IntPtr p = fn();
            if (p == IntPtr.Zero)
                throw new Exception("KbdLayerDescriptor returned NULL");

            IntPtr pDead = Marshal.ReadIntPtr(p, 16);
            IntPtr pVkToWcharTable = Marshal.ReadIntPtr(p, 8);
            uint flags = unchecked((uint)Marshal.ReadInt32(p, 80));
            int nLgMax = Marshal.ReadByte(p, 84);
            int cbLg = Marshal.ReadByte(p, 85);
            IntPtr pLig = Marshal.ReadIntPtr(p, 88);

            List<string> lines = new List<string>();
            lines.Add(string.Format("META|flags={0:X8}|deadkey={1}|nLgMax={2}|cbLgEntry={3}|ligature={4}",
                flags, pDead != IntPtr.Zero ? 1 : 0, nLgMax, cbLg, pLig != IntPtr.Zero ? 1 : 0));

            for (int t = 0; t < 64; t++)
            {
                IntPtr table = pVkToWcharTable + t * 16;
                IntPtr chars = Marshal.ReadIntPtr(table, 0);
                if (chars == IntPtr.Zero) break;
                int nMods = Marshal.ReadByte(table, 8);
                int cb = Marshal.ReadByte(table, 9);
                if (cb < 2 + 2 * nMods)
                    throw new Exception("Invalid cbSize in VK_TO_WCHAR_TABLE");
                for (int j = 0; j < 1024; j++)
                {
                    IntPtr rec = chars + j * cb;
                    int vk = Marshal.ReadByte(rec, 0);
                    int attrs = Marshal.ReadByte(rec, 1);
                    if (vk == 0) break;
                    StringBuilder sb = new StringBuilder();
                    sb.Append("ENTRY|").Append(nMods).Append('|').Append(vk.ToString("X2")).Append('|').Append(attrs.ToString("X2"));
                    for (int k = 0; k < nMods; k++)
                    {
                        int w = (int)(ushort)Marshal.ReadInt16(rec, 2 + k * 2);
                        sb.Append('|').Append(w.ToString("X4"));
                    }
                    lines.Add(sb.ToString());
                }
            }
            return lines.ToArray();
        }
        finally
        {
            FreeLibrary(module);
        }
    }
}
'@
    }

    if (-not ('BelLatUser32' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class BelLatUser32
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr LoadKeyboardLayoutW(string pwszKLID, uint flags);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern int ToUnicodeEx(uint wVirtKey, uint wScanCode, byte[] lpKeyState, StringBuilder pwszBuff, int cchBuff, uint wFlags, IntPtr dwhkl);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern uint MapVirtualKeyW(uint uCode, uint uMapType);

    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
    public static extern int SHLoadIndirectString(string pszSource, StringBuilder pszOutBuf, int cchOutBuf, IntPtr ppvReserved);

    public static string Translate(IntPtr hkl, int vk, bool ctrl, bool alt, bool shift, bool caps)
    {
        byte[] state = new byte[256];
        if (ctrl) state[0x11] = 0x80;
        if (alt) state[0x12] = 0x80;
        if (shift) state[0x10] = 0x80;
        if (caps) state[0x14] = 0x01;
        uint sc = MapVirtualKeyW((uint)vk, 0);
        StringBuilder sb = new StringBuilder(8);
        int rc = ToUnicodeEx((uint)vk, sc, state, sb, 8, 0, hkl);
        if (rc < 0) return "-1";
        if (rc == 0) return "";
        return sb.ToString(0, rc);
    }
}
'@
    }
}

function New-ExpectedKey {
    param(
        [Parameter(Mandatory = $true)][string]$Vk,
        [Parameter(Mandatory = $true)][int]$Base,
        [Parameter(Mandatory = $true)][int]$Shift,
        [int]$Attr = 0,
        [int]$Ctrl = 0xF000,
        [int]$AltGr = 0xF000,
        [int]$AltGrShift = 0xF000
    )
    return [pscustomobject]@{
        Vk         = $Vk.ToUpperInvariant()
        Base       = $Base
        Shift      = $Shift
        Attr       = $Attr
        Ctrl       = $Ctrl
        AltGr      = $AltGr
        AltGrShift = $AltGrShift
    }
}

function Get-ExpectedLayout {
    $e = @()
    # Верхні рад лічбаў і знакаў прыпынку (US QWERTY)
    $e += New-ExpectedKey '31' 0x31 0x21
    $e += New-ExpectedKey '32' 0x32 0x40
    $e += New-ExpectedKey '33' 0x33 0x23
    $e += New-ExpectedKey '34' 0x34 0x24
    $e += New-ExpectedKey '35' 0x35 0x25
    $e += New-ExpectedKey '36' 0x36 0x5E
    $e += New-ExpectedKey '37' 0x37 0x26
    $e += New-ExpectedKey '38' 0x38 0x2A
    $e += New-ExpectedKey '39' 0x39 0x28
    $e += New-ExpectedKey '30' 0x30 0x29
    $e += New-ExpectedKey 'BD' 0x2D 0x5F -AltGr 0x2014
    $e += New-ExpectedKey 'BB' 0x3D 0x2B

    # Верхні літарны рад
    $e += New-ExpectedKey '51' 0x71 0x51 -Attr 1 # Q
    $e += New-ExpectedKey '57' 0x77 0x57 -Attr 1 # W
    $e += New-ExpectedKey '45' 0x65 0x45 -Attr 1 # E
    $e += New-ExpectedKey '52' 0x72 0x52 -Attr 1 # R
    $e += New-ExpectedKey '54' 0x74 0x54 -Attr 1 # T
    $e += New-ExpectedKey '59' 0x79 0x59 -Attr 1 # Y
    $e += New-ExpectedKey '55' 0x75 0x55 -Attr 5 -AltGr 0x016D -AltGrShift 0x016C # U -> ŭ / Ŭ
    $e += New-ExpectedKey '49' 0x69 0x49 -Attr 1 # I
    $e += New-ExpectedKey '4F' 0x6F 0x4F -Attr 1 # O
    $e += New-ExpectedKey '50' 0x70 0x50 -Attr 1 # P
    $e += New-ExpectedKey 'DB' 0x5B 0x7B -Ctrl 0x1B -AltGr 0x00AB # [ -> «
    $e += New-ExpectedKey 'DD' 0x5D 0x7D -Ctrl 0x1D -AltGr 0x00BB # ] -> »

    # Сярэдні літарны рад
    $e += New-ExpectedKey '41' 0x61 0x41 -Attr 5 -AltGr 0x017A -AltGrShift 0x0179 # A -> ź / Ź
    $e += New-ExpectedKey '53' 0x73 0x53 -Attr 5 -AltGr 0x0161 -AltGrShift 0x0160 # S -> š / Š
    $e += New-ExpectedKey '44' 0x64 0x44 -Attr 1 # D
    $e += New-ExpectedKey '46' 0x66 0x46 -Attr 1 # F
    $e += New-ExpectedKey '47' 0x67 0x47 -Attr 1 # G
    $e += New-ExpectedKey '48' 0x68 0x48 -Attr 1 # H
    $e += New-ExpectedKey '4A' 0x6A 0x4A -Attr 1 # J
    $e += New-ExpectedKey '4B' 0x6B 0x4B -Attr 1 # K
    $e += New-ExpectedKey '4C' 0x6C 0x4C -Attr 5 -AltGr 0x0142 -AltGrShift 0x0141 # L -> ł / Ł
    $e += New-ExpectedKey 'BA' 0x3B 0x3A # ;
    $e += New-ExpectedKey 'DE' 0x27 0x22 -AltGr 0x2019 # ' -> ’
    $e += New-ExpectedKey 'C0' 0x60 0x7E # `
    $e += New-ExpectedKey 'DC' 0x5C 0x7C -Ctrl 0x1C # backslash

    # Ніжні літарны рад
    $e += New-ExpectedKey '5A' 0x7A 0x5A -Attr 5 -AltGr 0x017E -AltGrShift 0x017D # Z -> ž / Ž
    $e += New-ExpectedKey '58' 0x78 0x58 -Attr 5 -AltGr 0x015B -AltGrShift 0x015A # X -> ś / Ś
    $e += New-ExpectedKey '43' 0x63 0x43 -Attr 5 -AltGr 0x010D -AltGrShift 0x010C # C -> č / Č
    $e += New-ExpectedKey '56' 0x76 0x56 -Attr 5 -AltGr 0x0107 -AltGrShift 0x0106 # V -> ć / Ć
    $e += New-ExpectedKey '42' 0x62 0x42 -Attr 1 # B
    $e += New-ExpectedKey '4E' 0x6E 0x4E -Attr 5 -AltGr 0x0144 -AltGrShift 0x0143 # N -> ń / Ń
    $e += New-ExpectedKey '4D' 0x6D 0x4D -Attr 1 # M
    $e += New-ExpectedKey 'BC' 0x2C 0x3C # ,
    $e += New-ExpectedKey 'BE' 0x2E 0x3E # .
    $e += New-ExpectedKey 'BF' 0x2F 0x3F # /

    # Прабел, ISO 102-я клавіша, Num Del
    $e += New-ExpectedKey '20' 0x20 0x20 -Ctrl 0x20
    $e += New-ExpectedKey 'E2' 0x5C 0x7C -Ctrl 0x1C
    $e += New-ExpectedKey '6E' 0x2E 0x2E
    return $e
}

function ConvertTo-ExpectedText {
    param([int]$Code)
    if ($Code -eq 0xF000) { return '' }
    return [string][char]$Code
}

function Format-CodePointText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '<none>' }
    return ('U+{0:X4}' -f [int][char]$Text[0])
}

function Test-BuildArtifacts {
    Initialize-VerifyTypes
    Write-Step 'Праверка сабраных DLL (build\x64 і build\wow64)'

    $x64Dll = Join-Path (Get-ProjectPath $BelLat.BuildX64Rel) $BelLat.DllName
    $wow64Dll = Join-Path (Get-ProjectPath $BelLat.BuildWow64Rel) $BelLat.DllName
    if (-not (Test-Path -LiteralPath $x64Dll -PathType Leaf)) { throw "Не знойдзены $x64Dll. Выканайце build.ps1." }
    if (-not (Test-Path -LiteralPath $wow64Dll -PathType Leaf)) { throw "Не знойдзены $wow64Dll. Выканайце build.ps1." }

    $x64Machine = Get-PeMachine $x64Dll
    $wow64Machine = Get-PeMachine $wow64Dll
    if ($x64Machine -ne 0x8664) { throw "x64 DLL мае machine 0x$($x64Machine.ToString('X4')), чакалася 0x8664." }
    Write-Ok "${x64Dll}: PE machine 0x8664 (AMD64), $((Get-Item -LiteralPath $x64Dll).Length) байт"
    if ($wow64Machine -ne 0x014C) { throw "WOW64 DLL мае machine 0x$($wow64Machine.ToString('X4')), чакалася 0x014C." }
    $wowAscii = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($wow64Dll))
    if ($wowAscii.IndexOf('KbdLayerDescriptor') -lt 0) { throw "У WOW64 DLL не знойдзены экспарт KbdLayerDescriptor." }
    Write-Ok "${wow64Dll}: PE machine 0x014C (x86/WOW64), $((Get-Item -LiteralPath $wow64Dll).Length) байт"

    $lines = [BelLatKbdInspector]::Inspect($x64Dll)
    $metaLine = @($lines | Where-Object { $_ -like 'META|*' }) | Select-Object -First 1
    if (-not $metaLine) { throw 'Не ўдалося прачытаць META з KBDTABLES.' }
    $meta = @{}
    foreach ($part in ($metaLine -split '\|' | Select-Object -Skip 1)) {
        $pair = $part -split '=', 2
        $meta[$pair[0]] = $pair[1]
    }
    $flags = [Convert]::ToInt32($meta['flags'], 16)
    if (($flags -band 0x0001) -eq 0) { throw "KBDTABLES.fLocaleFlags=0x$($meta['flags']) не мае біта KLLF_ALTGR." }
    if ($meta['deadkey'] -ne '0') { throw 'KBDTABLES.pDeadKey не NULL - у раскладцы ёсць dead keys!' }
    if ($meta['nLgMax'] -ne '0' -or $meta['ligature'] -ne '0') { throw 'KBDTABLES мае ligature table - не чакалася.' }
    Write-Ok "KBDTABLES: fLocaleFlags=0x$($meta['flags']) (KLLF_ALTGR + KBD_VERSION), pDeadKey=NULL, ligatures няма"

    $entries = @{}
    $badCells = @()
    foreach ($line in $lines) {
        if ($line -notlike 'ENTRY|*') { continue }
        $parts = $line -split '\|'
        $nMods = [int]$parts[1]
        $vkHex = $parts[2].ToUpperInvariant()
        $attrs = [Convert]::ToInt32($parts[3], 16)
        $cells = @()
        for ($i = 4; $i -lt $parts.Count; $i++) { $cells += [Convert]::ToInt32($parts[$i], 16) }
        if ($vkHex -eq 'FF') { $badCells += 'VK=FF (dead continuation)' }
        foreach ($cell in $cells) {
            if ($cell -eq 0xF001 -or $cell -eq 0xF002) {
                $badCells += ("VK={0} mods={1} cell=0x{2:X4}" -f $vkHex, $nMods, $cell)
            }
        }
        if ($nMods -eq 5) {
            if ($entries.ContainsKey($vkHex)) { throw "Дубляваны запіс VK=$vkHex у 5-становай табліцы." }
            $entries[$vkHex] = [pscustomobject]@{ Vk = $vkHex; Attrs = $attrs; Cells = $cells }
        }
    }
    if ($badCells.Count -gt 0) { throw ("Знойдзеныя dead-key/ligature значэнні: " + ($badCells -join '; ')) }

    $expected = @(Get-ExpectedLayout)
    if ($entries.Count -ne $expected.Count) {
        throw "У 5-становай табліцы $($entries.Count) запісаў, чакалася $($expected.Count)."
    }
    $mismatches = @()
    foreach ($exp in $expected) {
        if (-not $entries.ContainsKey($exp.Vk)) { $mismatches += "няма VK=$($exp.Vk)"; continue }
        $actual = $entries[$exp.Vk]
        $want = @($exp.Base, $exp.Shift, $exp.Ctrl, $exp.AltGr, $exp.AltGrShift)
        if ($actual.Attrs -ne $exp.Attr) { $mismatches += ("VK={0} attrs=0x{1:X2}, чакалася 0x{2:X2}" -f $exp.Vk, $actual.Attrs, $exp.Attr) }
        for ($i = 0; $i -lt 5; $i++) {
            if ($actual.Cells[$i] -ne $want[$i]) {
                $mismatches += ("VK={0} слупок {1}: 0x{2:X4}, чакалася 0x{3:X4}" -f $exp.Vk, $i, $actual.Cells[$i], $want[$i])
            }
        }
    }
    if ($mismatches.Count -gt 0) { throw ("Няправільны мапінг: " + ($mismatches -join '; ')) }
    Write-Ok "Мапінг 5-становай табліцы (50 клавіш): базавая US QWERTY + усе 13 беларускіх AltGr-прызначэнняў супадаюць"
    Write-Ok 'Мёртвых клавіш (WCH_DEAD) і лігатур (WCH_LGTR) няма'
}

function Test-InstalledLayout {
    Initialize-VerifyTypes
    Write-Step 'Праверка ўстаноўленай раскладкі (HKLM, HKCU, ToUnicodeEx)'

    $regPath = Get-LayoutRegistryPath
    if (-not (Test-Path -LiteralPath $regPath)) { throw "Не знойдзены ключ рэестра $regPath. Раскладка не ўстаноўленая." }
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Keyboard Layouts\$($BelLat.Klid)", $false)
    if ($null -eq $key) { throw "Не ўдалося адкрыць HKLM\SYSTEM\CurrentControlSet\Control\Keyboard Layouts\$($BelLat.Klid)." }
    try {
        $file = [string]$key.GetValue('Layout File', '')
        $layoutId = [string]$key.GetValue('Layout Id', '')
        $layoutText = [string]$key.GetValue('Layout Text', '')
        $displayRef = [string]$key.GetValue('Layout Display Name', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $displayKind = $key.GetValueKind('Layout Display Name')
        $langRef = [string]$key.GetValue('Custom Language Display Name', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    }
    finally { $key.Close() }

    if ($file -ine $BelLat.DllName) { throw "Layout File='$file', чакалася '$($BelLat.DllName)'." }
    if ($layoutId -ine $BelLat.LayoutId) { throw "Layout Id='$layoutId', чакаўся '$($BelLat.LayoutId)'." }
    if ($layoutText -ne $BelLat.DisplayName) { throw "Layout Text='$layoutText', чакалася '$($BelLat.DisplayName)'." }
    # Layout Display Name: асноўны варыянт — просты радок REG_SZ ("БЛР ЛАЦ");
    # дапускаецца таксама індырэктны радок, які рэзолвіцца ў тую ж назву.
    $resolvedName = ''
    if ($displayKind -eq [Microsoft.Win32.RegistryValueKind]::String) {
        $resolvedName = $displayRef
    }
    elseif ($displayKind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString) {
        if ($displayRef.StartsWith('@')) {
            $sb = New-Object System.Text.StringBuilder 512
            $hr = [BelLatUser32]::SHLoadIndirectString($displayRef, $sb, 512, [IntPtr]::Zero)
            if ($hr -ne 0) { throw "SHLoadIndirectString('$displayRef') вярнула памылку 0x$($hr.ToString('X8'))." }
            $resolvedName = $sb.ToString()
        }
        else {
            $resolvedName = $displayRef
        }
    }
    else {
        throw 'Layout Display Name мае быць REG_SZ (або REG_EXPAND_SZ з індырэктным радком).'
    }
    if ($resolvedName -ne $BelLat.DisplayName) { throw "Layout Display Name='$resolvedName', чакалася '$($BelLat.DisplayName)'." }
    Write-Ok "HKLM: $($BelLat.Klid) -> $($BelLat.DllName), Layout Id=$($BelLat.LayoutId), назва='$resolvedName'"
    $sb2 = New-Object System.Text.StringBuilder 512
    $hr2 = [BelLatUser32]::SHLoadIndirectString($langRef, $sb2, 512, [IntPtr]::Zero)
    if ($hr2 -ne 0 -or $sb2.ToString() -ne $BelLat.LanguageName) { throw "Custom Language Display Name рэзолвіцца ў '$($sb2.ToString())', чакалася '$($BelLat.LanguageName)'." }
    Write-Ok "Мова: '$($sb2.ToString())'"

    $sysDll = Join-Path $env:SystemRoot ('System32\' + $BelLat.DllName)
    $wowDll = Join-Path $env:SystemRoot ('SysWOW64\' + $BelLat.DllName)
    $builtX64 = Join-Path (Get-ProjectPath $BelLat.BuildX64Rel) $BelLat.DllName
    $builtWow = Join-Path (Get-ProjectPath $BelLat.BuildWow64Rel) $BelLat.DllName
    if (-not (Test-Path -LiteralPath $sysDll -PathType Leaf)) { throw "Не знойдзены $sysDll." }
    if (-not (Test-Path -LiteralPath $wowDll -PathType Leaf)) { throw "Не знойдзены $wowDll." }
    $hashNotes = @()
    if (Test-Path -LiteralPath $builtX64) {
        if ((Get-FileSha256 $sysDll) -ne (Get-FileSha256 $builtX64)) { $hashNotes += "System32\$($BelLat.DllName) адрозніваецца па байтах ад build\x64 (іншая зборка)." }
    }
    if (Test-Path -LiteralPath $builtWow) {
        if ((Get-FileSha256 $wowDll) -ne (Get-FileSha256 $builtWow)) { $hashNotes += "SysWOW64\$($BelLat.DllName) адрозніваецца па байтах ад build\wow64 (іншая зборка)." }
    }
    if ($hashNotes.Count -eq 0) {
        Write-Ok "System32\$($BelLat.DllName) і SysWOW64\$($BelLat.DllName) на месцы і супадаюць з build"
    }
    else {
        Write-Ok "System32\$($BelLat.DllName) і SysWOW64\$($BelLat.DllName) на месцы"
        foreach ($note in $hashNotes) { Write-WarnLine "$note Паводзіны правяраюцца ніжэй праз ToUnicodeEx." }
    }

    $tip = Get-LayoutTip
    $tipFound = $false
    $profileRoot = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Control Panel\International\User Profile', $false)
    if ($profileRoot) {
        try {
            foreach ($subName in $profileRoot.GetSubKeyNames()) {
                $sub = $profileRoot.OpenSubKey($subName, $false)
                if (-not $sub) { continue }
                try {
                    foreach ($valueName in $sub.GetValueNames()) {
                        if ($valueName -ieq $tip) { $tipFound = $true }
                    }
                }
                finally { $sub.Close() }
            }
        }
        finally { $profileRoot.Close() }
    }
    if (-not $tipFound) { throw "У HKCU\Control Panel\International\User Profile няма запісу $tip." }
    Write-Ok "HKCU User Profile: $tip зарэгістраваны"

    # Windows 11 можа захоўваць у Preload не сам KLID, а яго substitute (напрыклад, d0010423 -> a0000423).
    $substitutes = @{}
    $substitutesKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Keyboard Layout\Substitutes', $false)
    if ($substitutesKey) {
        try {
            foreach ($subName in $substitutesKey.GetValueNames()) {
                $substitutes[$subName] = [string]$substitutesKey.GetValue($subName)
            }
        }
        finally { $substitutesKey.Close() }
    }

    $preloadFound = $false
    $preloadDetail = ''
    $preloadKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Keyboard Layout\Preload', $false)
    if ($preloadKey) {
        try {
            foreach ($valueName in $preloadKey.GetValueNames()) {
                $value = [string]$preloadKey.GetValue($valueName)
                if ($value -ieq $BelLat.Klid) {
                    $preloadFound = $true
                    $preloadDetail = $value
                    break
                }
                foreach ($subName in $substitutes.Keys) {
                    if ($subName -ieq $value -and $substitutes[$subName] -ieq $BelLat.Klid) {
                        $preloadFound = $true
                        $preloadDetail = "$value -> $($substitutes[$subName])"
                        break
                    }
                }
                if ($preloadFound) { break }
            }
        }
        finally { $preloadKey.Close() }
    }
    if (-not $preloadFound) { throw "У HKCU\Keyboard Layout\Preload няма $($BelLat.Klid) (ні напрамую, ні праз Substitutes)." }
    Write-Ok "HKCU Preload: $preloadDetail зарэгістраваны"

    $expected = @(Get-ExpectedLayout)
    $hkl = [BelLatUser32]::LoadKeyboardLayoutW($BelLat.Klid, [uint32]0x80) # KLF_NOTELLSHELL
    if ($hkl -eq [IntPtr]::Zero) {
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "LoadKeyboardLayout('$($BelLat.Klid)') вярнула NULL (Win32 error $err). Паспрабуйце выйсці і ўвайсці ў сістэму."
    }
    Write-Ok ("Раскладка загружаная: HKL 0x{0:X}" -f $hkl.ToInt64())

    $checks = 0
    $failures = @()
    foreach ($exp in $expected) {
        $vk = [Convert]::ToInt32($exp.Vk, 16)
        $cases = @(
            @{ Name = 'base'; Ctrl = $false; Alt = $false; Shift = $false; Caps = $false; Want = (ConvertTo-ExpectedText $exp.Base) },
            @{ Name = 'shift'; Ctrl = $false; Alt = $false; Shift = $true; Caps = $false; Want = (ConvertTo-ExpectedText $exp.Shift) },
            @{ Name = 'AltGr'; Ctrl = $true; Alt = $true; Shift = $false; Caps = $false; Want = (ConvertTo-ExpectedText $exp.AltGr) },
            @{ Name = 'AltGr+Shift'; Ctrl = $true; Alt = $true; Shift = $true; Caps = $false; Want = (ConvertTo-ExpectedText $exp.AltGrShift) }
        )
        if (($exp.Attr -band 4) -ne 0) {
            # Атрыбут 5 = CAPLOK | CAPLOKALTGR: Caps Lock мяняе рэгістр і для звычайных, і для AltGr-літар.
            $cases += @{ Name = 'AltGr+Caps'; Ctrl = $true; Alt = $true; Shift = $false; Caps = $true; Want = (ConvertTo-ExpectedText $exp.AltGrShift) }
            $cases += @{ Name = 'AltGr+Shift+Caps'; Ctrl = $true; Alt = $true; Shift = $true; Caps = $true; Want = (ConvertTo-ExpectedText $exp.AltGr) }
        }
        if ($exp.Attr -band 1) {
            $cases += @{ Name = 'Caps'; Ctrl = $false; Alt = $false; Shift = $false; Caps = $true; Want = (ConvertTo-ExpectedText $exp.Shift) }
            $cases += @{ Name = 'Shift+Caps'; Ctrl = $false; Alt = $false; Shift = $true; Caps = $true; Want = (ConvertTo-ExpectedText $exp.Base) }
        }
        foreach ($case in $cases) {
            $actual = [BelLatUser32]::Translate($hkl, $vk, [bool]$case.Ctrl, [bool]$case.Alt, [bool]$case.Shift, [bool]$case.Caps)
            $checks++
            if ($actual -cne [string]$case.Want) {
                $failures += ("VK={0} {1}: атрымана '{2}' ({3}), чакалася '{4}' ({5})" -f $exp.Vk, $case.Name, $actual, (Format-CodePointText $actual), [string]$case.Want, (Format-CodePointText ([string]$case.Want)))
            }
        }
    }
    if ($failures.Count -gt 0) {
        throw ("Памылкі ToUnicodeEx: " + ($failures -join '; '))
    }
    Write-Ok "ToUnicodeEx: $checks праверак пройдзена (базавыя, Shift, AltGr, AltGr+Shift, Caps Lock, усе 13 беларускіх сімвалаў і знакаў)"
}

try {
    if ($BuildOnly -and $InstalledOnly) { throw 'Нельга адначасова ўжываць -BuildOnly і -InstalledOnly.' }
    Assert-64BitHost

    Write-Host ''
    Write-Host '=== Belarusian Latin Keyboard: праверка ===' -ForegroundColor White
    Write-Host ''

    $installed = Test-Path -LiteralPath (Get-LayoutRegistryPath)
    if (-not $InstalledOnly) {
        Test-BuildArtifacts
    }
    if (-not $BuildOnly) {
        if ($installed -or $InstalledOnly) {
            Test-InstalledLayout
        }
        else {
            Write-Info 'Раскладка не ўстаноўленая ў сістэме - правераны толькі сабраныя DLL. Для ўстаноўкі: .\install.ps1'
        }
    }

    Write-Host ''
    Write-Ok 'Усе праверкі пройдзены.'
    Write-Host ''
    exit 0
}
catch {
    Write-Host ''
    Write-Host "ПАМЫЛКА ПРАВЕРКІ: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
    exit 1
}
