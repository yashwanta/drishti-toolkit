# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

$enginePath = 'C:\DRISHTI\Drishti- Windows-repairtool-kit\DrishtiToolkit\build\bin\engines\Storage.ps1'
$resultPath = 'C:\Temp\StorageTest.json'
Remove-Item $resultPath -ErrorAction SilentlyContinue

Write-Host "=== Syntax check ===" -ForegroundColor Cyan
$errors = $null
$null = [System.Management.Automation.Language.Parser]::ParseFile($enginePath, [ref]$null, [ref]$errors)
if ($errors -and $errors.Count -gt 0) {
    foreach ($e in $errors) { Write-Host ("  line {0}: {1}" -f $e.Extent.StartLineNumber, $e.Message) -ForegroundColor Red }
    exit 1
}
Write-Host "  no parse errors" -ForegroundColor Green

Write-Host ""
Write-Host "=== Running engine ===" -ForegroundColor Cyan
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $enginePath -ResultPath $resultPath -Days 30
Write-Host ("exit code: {0}" -f $LASTEXITCODE)

Write-Host ""
if (Test-Path $resultPath) {
    $r = Get-Content $resultPath -Raw | ConvertFrom-Json
    Write-Host ("status   : {0}" -f $r.status) -ForegroundColor Green
    Write-Host ("error    : {0}" -f $r.error)
    Write-Host ("findings : {0}" -f $r.findings.Count)
    Write-Host ""
    foreach ($f in $r.findings) {
        Write-Host ("  [{0,-8}] {1}" -f $f.severity, $f.title)
        Write-Host ("             {0}" -f $f.summary)
    }
    Write-Host ""
    Write-Host "=== Inventory ===" -ForegroundColor Cyan
    $r.inventory | ConvertTo-Json -Depth 8
} else {
    Write-Host "NO RESULT FILE" -ForegroundColor Red
}
