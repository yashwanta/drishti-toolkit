# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
    Runs one engine standalone and leaves everything inside the project folder.

    Output goes to .\_testout\ rather than C:\Temp deliberately: the project
    directory is the one shared with the session, so results can be read back
    without copy-pasting a console.

    Usage:  TestEngine.ps1 [-Module Storage] [-Days 30]
#>
param(
    [string]$Module = 'Storage',
    [int]$Days = 30
)

$root       = Split-Path -Parent $MyInvocation.MyCommand.Path
$enginePath = Join-Path $root ("build\bin\engines\{0}.ps1" -f $Module)
$outDir     = Join-Path $root '_testout'
$resultPath = Join-Path $outDir ("{0}-result.json"     -f $Module)
$logPath    = Join-Path $outDir ("{0}-transcript.log"  -f $Module)
$sumPath    = Join-Path $outDir ("{0}-summary.txt"     -f $Module)

New-Item -ItemType Directory -Path $outDir -Force | Out-Null
Remove-Item $resultPath, $logPath, $sumPath -ErrorAction SilentlyContinue

if (-not (Test-Path $enginePath)) { Write-Host "engine not found: $enginePath" -ForegroundColor Red; exit 1 }

# --- parse check ---------------------------------------------------------
$errors = $null
$null = [System.Management.Automation.Language.Parser]::ParseFile($enginePath, [ref]$null, [ref]$errors)
if ($errors -and $errors.Count -gt 0) {
    $msg = ($errors | ForEach-Object { "line {0}: {1}" -f $_.Extent.StartLineNumber, $_.Message }) -join "`r`n"
    Set-Content -Path $sumPath -Value ("PARSE ERRORS`r`n" + $msg) -Encoding UTF8
    Write-Host $msg -ForegroundColor Red
    exit 1
}

# --- run, capturing the engine's stdout exactly as the Go runner sees it --
Write-Host "running $Module ..." -ForegroundColor Cyan
$output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $enginePath `
              -ResultPath $resultPath -Days $Days 2>&1
$code = $LASTEXITCODE
$output | Out-File -FilePath $logPath -Encoding UTF8
$output | ForEach-Object { Write-Host $_ }
Write-Host ("exit code: {0}" -f $code)

# --- readable summary beside the raw json --------------------------------
$lines = New-Object System.Collections.ArrayList
[void]$lines.Add("module    : $Module")
[void]$lines.Add("exit code : $code")

if (Test-Path $resultPath) {
    $r = Get-Content $resultPath -Raw | ConvertFrom-Json
    [void]$lines.Add("status    : $($r.status)")
    [void]$lines.Add("error     : $($r.error)")
    [void]$lines.Add("findings  : $(@($r.findings).Count)")
    [void]$lines.Add("")
    foreach ($f in @($r.findings)) {
        [void]$lines.Add(("[{0,-8}] {1}" -f $f.severity, $f.title))
        [void]$lines.Add(("           {0}" -f $f.summary))
        if ($f.remediation) { [void]$lines.Add(("           -> {0}" -f $f.remediation)) }
        if ($f.evidence) {
            foreach ($p in $f.evidence.PSObject.Properties) {
                [void]$lines.Add(("             {0} = {1}" -f $p.Name, $p.Value))
            }
        }
        [void]$lines.Add("")
    }
    [void]$lines.Add("--- inventory ---")
    [void]$lines.Add(($r.inventory | ConvertTo-Json -Depth 8))
} else {
    [void]$lines.Add("NO RESULT FILE WRITTEN")
}

Set-Content -Path $sumPath -Value ($lines -join "`r`n") -Encoding UTF8
Write-Host ""
Write-Host ("wrote {0}" -f $sumPath) -ForegroundColor Green
