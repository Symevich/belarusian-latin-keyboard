# Assembles the layout installer for a GitHub Release in release\.

[CmdletBinding()]
param(
    [string]$Version = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

try {
    if (-not $Version) { $Version = $BelLat.Version }
    $setup = Get-ProjectPath 'dist\BelarusianLatinKeyboard-Setup.exe'
    if (-not (Test-Path -LiteralPath $setup -PathType Leaf)) {
        throw "Missing build artifact: $setup. Run build-installer.ps1 first."
    }

    $release = Get-ProjectPath 'release'
    $stage = Join-Path $release 'stage'
    New-Item -ItemType Directory -Force -Path $release | Out-Null
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Get-ChildItem -LiteralPath $release -File -ErrorAction SilentlyContinue | Remove-Item -Force

    $tag = "v$Version"
    $assetName = "BelarusianLatinKeyboard-Setup-$tag.exe"
    $asset = Join-Path $release $assetName
    Copy-Item -LiteralPath $setup -Destination $asset -Force
    $hash = (Get-FileSha256 $asset).ToLowerInvariant()
    Set-Content -LiteralPath (Join-Path $release 'SHA256SUMS.txt') -Value "$hash  $assetName" -Encoding ASCII

    Write-Host ''
    Write-Ok "Release asset ready: $release"
    Get-ChildItem -LiteralPath $release -File | Sort-Object Name | Select-Object Name, Length | Format-Table -AutoSize | Out-String | Write-Host
    Write-Host ("Tag for GitHub Actions: {0}" -f $tag)
    exit 0
}
catch {
    Write-Host ''
    Write-Host ("PACKAGING FAILED: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}
