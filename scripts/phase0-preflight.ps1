[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$windows = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$architecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
Write-Output "Windows $($windows.DisplayVersion), build $($windows.CurrentBuild).$($windows.UBR), $architecture"

$go = Get-Command -Name 'go.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($go) {
    & $go.Source version
    if ($LASTEXITCODE -ne 0) {
        Write-Warning "go version failed (exit code $LASTEXITCODE)."
    }
} else {
    Write-Warning 'go.exe was not found on PATH.'
}

$pnputil = Join-Path $env:SystemRoot 'System32\pnputil.exe'
foreach ($deviceClass in '1394', '61883', 'AVC') {
    Write-Output ''
    Write-Output "Connected devices in setup class $deviceClass"
    & $pnputil /enum-devices /connected /class $deviceClass
    if ($LASTEXITCODE -ne 0) {
        throw "PnPUtil failed for setup class $deviceClass (exit code $LASTEXITCODE)."
    }
}

Write-Output 'DirectShow source enumeration, pin negotiation, and reference capture require the hardware checks in docs/phase-0.md.'
