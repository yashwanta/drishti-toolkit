<#
.SYNOPSIS
    Stamps a copyright header into every source file, so ownership travels with
    the code as well as being embedded in the binary.

.DESCRIPTION
    Idempotent: it skips a file that already carries the marker, so it can be
    run before every release without stacking duplicate headers. Comment syntax
    is chosen per file type. Run from the project root.
#>
[CmdletBinding()]
param([string]$Root = '.')

$marker = 'Copyright (c) Lexington PC Clinic'
$year   = (Get-Date).Year

$lines = @(
    "Drishti Windows Repair Toolkit"
    "Copyright (c) Lexington PC Clinic. All rights reserved."
    "Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com"
    "Product: Drishti NOC - https://www.drishtinoc.com"
    "Proprietary and confidential. Unauthorised copying, distribution or"
    "rebranding is prohibited. This notice is part of the Software; do not remove."
)

function Header-Block {
    param([string]$Prefix, [string]$Open, [string]$Close)
    $sb = New-Object System.Text.StringBuilder
    if ($Open) { [void]$sb.AppendLine($Open) }
    foreach ($l in $lines) { [void]$sb.AppendLine(("{0} {1}" -f $Prefix, $l).TrimEnd()) }
    if ($Close) { [void]$sb.AppendLine($Close) }
    [void]$sb.AppendLine('')
    return $sb.ToString()
}

$targets = @(
    @{ Glob = '*.go';   Make = { Header-Block '//' $null $null } }
    @{ Glob = '*.ps1';  Make = { Header-Block '#'  $null $null } }
    @{ Glob = '*.ts';   Make = { Header-Block ' *' '/*' ' */' } }
    @{ Glob = '*.tsx';  Make = { Header-Block ' *' '/*' ' */' } }
    @{ Glob = '*.css';  Make = { Header-Block ' *' '/*' ' */' } }
)

$excluded = @('node_modules', '\dist\', '\build\bin\', 'wailsjs', '_testout', '_to_delete')
$stamped = 0; $skipped = 0

foreach ($t in $targets) {
    Get-ChildItem -Path $Root -Recurse -Filter $t.Glob -File -ErrorAction SilentlyContinue | ForEach-Object {
        $full = $_.FullName
        if ($excluded | Where-Object { $full -match [regex]::Escape($_) }) { return }

        # Explicit UTF-8 (no BOM). Get-Content -Raw / Set-Content -Encoding UTF8
        # on Windows PowerShell 5.1 read UTF-8 as ANSI and write a BOM, which
        # double-encodes every non-ASCII character. Read and write the bytes
        # ourselves to keep the encoding intact.
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        try { $content = [System.IO.File]::ReadAllText($full, $utf8) } catch { return }
        if ($null -eq $content) { return }
        if ($content -match [regex]::Escape($marker)) { $skipped++; return }

        $header = (& $t.Make)
        [System.IO.File]::WriteAllText($full, ($header + $content), $utf8)
        $stamped++
    }
}

Write-Host ("Stamped {0} file(s); {1} already carried the header." -f $stamped, $skipped) -ForegroundColor Green
