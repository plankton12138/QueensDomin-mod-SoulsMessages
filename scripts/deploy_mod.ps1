$ErrorActionPreference = 'Stop'

$GameWin64 = 'C:\Program Files (x86)\Steam\steamapps\common\QueensDomain\QueensDomain\Binaries\Win64'
$ModsDir = Join-Path $GameWin64 'Mods'
$ModsTxt = Join-Path $ModsDir 'mods.txt'

if (-not (Test-Path $ModsDir)) {
    throw "UE4SS Mods directory not found at $ModsDir. Install UE4SS first."
}

# Remove Phase 0 probe mod so its enabled.txt doesn't trigger loading
$ReconDst = Join-Path $ModsDir 'QDMessageRecon'
if (Test-Path $ReconDst) {
    Remove-Item -Path $ReconDst -Recurse -Force
    Write-Host "Removed legacy QDMessageRecon from $ModsDir"
}

$ModSrc = 'c:\Projects\mods\mod\QDSoulsMessages'
$ModDst = Join-Path $ModsDir 'QDSoulsMessages'

if (Test-Path $ModDst) {
    Remove-Item -Path $ModDst -Recurse -Force
}
Copy-Item -Path $ModSrc -Destination $ModDst -Recurse -Force
Write-Host "Deployed QDSoulsMessages -> $ModDst"

if (Test-Path $ModsTxt) {
    $lines = Get-Content -Path $ModsTxt -Encoding UTF8
    $filtered = @()
    foreach ($line in $lines) {
        if ($line -notmatch '^\s*(QDMessageRecon|QDSoulsMessages)\s*:') {
            $filtered += $line
        }
    }
    $inserted = $false
    $newLines = New-Object System.Collections.Generic.List[string]
    foreach ($line in $filtered) {
        if (-not $inserted -and $line -match '^\s*Keybinds\s*:') {
            $newLines.Add('QDSoulsMessages : 1')
            $inserted = $true
        }
        $newLines.Add($line)
    }
    if (-not $inserted) {
        $newLines.Add('QDSoulsMessages : 1')
    }
    Set-Content -Path $ModsTxt -Value $newLines -Encoding UTF8
    Write-Host "Updated $ModsTxt (QDSoulsMessages : 1)"
} else {
    Set-Content -Path $ModsTxt -Value @('QDSoulsMessages : 1') -Encoding UTF8
    Write-Host "Created $ModsTxt with QDSoulsMessages : 1"
}
