# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Builds the portable Drishti Toolkit package.

.DESCRIPTION
    Produces dist\DrishtiToolkit\ containing the single executable, the
    PowerShell engines, and documentation - the folder a technician copies onto
    a USB stick. Optionally signs the executable and produces a ZIP with
    SHA256 checksums.

.PARAMETER Version
    Version string compiled into the binary. Defaults to the date.

.PARAMETER Sign
    Sign the executable with the certificate named by -CertSubject.

.PARAMETER Zip
    Produce a distributable ZIP and SHA256SUMS.txt.

.EXAMPLE
    .\build\build.ps1 -Version 3.0.0 -Zip
#>
[CmdletBinding()]
param(
    [string]$Version = (Get-Date -Format 'yyyy.MM.dd'),
    [switch]$Sign,
    [string]$CertSubject,
    [string]$TimestampServer = 'http://timestamp.digicert.com',
    [switch]$Zip,
    [switch]$SkipFrontend
)

$ErrorActionPreference = 'Stop'

$root    = Split-Path -Parent $PSScriptRoot
$distDir = Join-Path $root 'dist'
$stage   = Join-Path $distDir 'DrishtiToolkit'

function Step { param([string]$M) Write-Host "`n=== $M" -ForegroundColor Cyan }
function Ok   { param([string]$M) Write-Host "  [ok] $M" -ForegroundColor Green }

foreach ($tool in @('go', 'npm', 'wails')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "$tool is not on PATH. Run .\build\setup-dev.ps1 first, then open a new terminal."
    }
}

$commit = ''
if (Get-Command git -ErrorAction SilentlyContinue) {
    $commit = (git -C $root rev-parse --short HEAD 2>$null)
    if ($LASTEXITCODE -ne 0) { $commit = '' }
}

Step "Building version $Version$(if ($commit) { " ($commit)" })"

# ---------------------------------------------------------------------------
if (-not $SkipFrontend) {
    Step 'Frontend'
    Push-Location (Join-Path $root 'frontend')
    try {
        if (-not (Test-Path 'node_modules')) {
            npm install --no-fund --no-audit
            if ($LASTEXITCODE -ne 0) { throw 'npm install failed' }
        }
        npm run build
        if ($LASTEXITCODE -ne 0) { throw 'Frontend build failed' }
        Ok 'Frontend bundled into frontend\dist'
    } finally { Pop-Location }
}

# ---------------------------------------------------------------------------
Step 'Go binary'
Push-Location $root
try {
    # -H windowsgui suppresses the console window in GUI mode. The CLI path
    # still works because Windows attaches the parent console when the binary
    # is launched from an existing one.
    $ldflags = @(
        "-s", "-w"
        "-H windowsgui"
        "-X 'main.appVersion=$Version'"
        "-X 'main.appCommit=$commit'"
    ) -join ' '

    wails build -clean -platform windows/amd64 -ldflags $ldflags -o DrishtiToolkit.exe
    if ($LASTEXITCODE -ne 0) { throw 'wails build failed' }
    Ok 'Executable built'
} finally { Pop-Location }

$exe = Join-Path $root 'build\bin\DrishtiToolkit.exe'
if (-not (Test-Path $exe)) { throw "Expected the executable at $exe but it is not there." }

# ---------------------------------------------------------------------------
if ($Sign) {
    Step 'Code signing'
    if (-not $CertSubject) { throw 'Use -CertSubject to name the signing certificate.' }

    $cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert |
            Where-Object { $_.Subject -like "*$CertSubject*" } |
            Select-Object -First 1
    if (-not $cert) { throw "No code-signing certificate matching '$CertSubject' in CurrentUser\My." }

    Set-AuthenticodeSignature -FilePath $exe -Certificate $cert `
        -TimestampServer $TimestampServer -HashAlgorithm SHA256 | Out-Null

    $status = (Get-AuthenticodeSignature -FilePath $exe).Status
    if ($status -ne 'Valid') { throw "Signing produced status '$status'." }
    Ok "Signed with $($cert.Subject)"
}

# ---------------------------------------------------------------------------
Step 'Staging portable package'

if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage -Force | Out-Null

Copy-Item $exe (Join-Path $stage 'DrishtiToolkit.exe')

# The engines ship as plain .ps1 next to the exe. They stay readable on
# purpose: in a regulated environment a technician being able to read exactly
# what the tool will run is a feature, not a leak.
Copy-Item (Join-Path $root 'engines') (Join-Path $stage 'engines') -Recurse

New-Item -ItemType Directory -Path (Join-Path $stage 'docs') -Force | Out-Null
Copy-Item (Join-Path $root 'docs\*') (Join-Path $stage 'docs') -Recurse -ErrorAction SilentlyContinue

foreach ($file in @('README.md', 'LICENSE')) {
    $path = Join-Path $root $file
    if (Test-Path $path) { Copy-Item $path $stage }
}

# Data lives beside the executable so a USB stick carries its own history and
# nothing is left behind on the customer machine.
New-Item -ItemType Directory -Path (Join-Path $stage 'Data') -Force | Out-Null

$readme = @"
DRISHTI WINDOWS REPAIR TOOLKIT $Version
$('=' * 60)

QUICK START
  Double-click DrishtiToolkit.exe and accept the administrator prompt.

HEADLESS / RMM
  DrishtiToolkit.exe scan -format html -out C:\Reports\
  DrishtiToolkit.exe scan -modules security -format json -out \\server\health\
  DrishtiToolkit.exe list
  DrishtiToolkit.exe --help

EXIT CODES
  0 clean   1 warning   2 critical   3 module failed   4 usage error

LAYOUT
  DrishtiToolkit.exe   the application, GUI and CLI in one binary
  engines\             PowerShell diagnostic modules, readable and auditable
  Data\                reports, audit transcripts and the rollback ledger
  docs\SCHEMA.md       the engine contract, for writing your own modules

REQUIREMENTS
  Windows 10 1809 or later, or Windows 11.
  The GUI needs the Microsoft Edge WebView2 runtime, present by default on
  Windows 11 and on almost all Windows 10 installs. It is NOT present in
  WinPE or Windows Recovery - use the CLI there:

      DrishtiToolkit.exe scan -format text

  Keep engines\ next to the executable. The application will not run without it.

Built $(Get-Date -Format 'yyyy-MM-dd HH:mm') $(if ($commit) { "from commit $commit" })
"@
Set-Content -Path (Join-Path $stage 'README.txt') -Value $readme -Encoding UTF8

Ok "Staged to $stage"

# ---------------------------------------------------------------------------
if ($Zip) {
    Step 'Packaging'

    $sums = Join-Path $stage 'SHA256SUMS.txt'
    Get-ChildItem $stage -Recurse -File |
        Where-Object { $_.FullName -ne $sums } |
        ForEach-Object {
            $hash = (Get-FileHash $_.FullName -Algorithm SHA256).Hash
            $relative = $_.FullName.Substring($stage.Length + 1)
            "$hash  $relative"
        } | Set-Content -Path $sums -Encoding UTF8

    $zipPath = Join-Path $distDir "DrishtiToolkit_$Version.zip"
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    Compress-Archive -Path $stage -DestinationPath $zipPath -CompressionLevel Optimal

    Ok "Package: $zipPath"
    Ok "Checksums: $sums"
}

Write-Host "`nBuild complete.`n" -ForegroundColor Green
Write-Host "  Portable folder : $stage"
Write-Host "  Test the CLI    : & '$stage\DrishtiToolkit.exe' scan -modules Hardware -format text`n"
