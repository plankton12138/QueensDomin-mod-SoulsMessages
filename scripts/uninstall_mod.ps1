# QDSoulsMessages uninstaller
# Removes the mod from the game's Mods folder and cleans mods.txt.
[CmdletBinding()]
param(
    [string]$GameDir = "",
    [switch]$PurgeData
)

$ErrorActionPreference = 'Stop'

function Write-Info($msg) { Write-Host "[INFO] $msg" -ForegroundColor Cyan }
function Write-Ok($msg) { Write-Host "[ OK ] $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-Host "[WARN] $msg" -ForegroundColor Yellow }
function Fail($msg) {
    Write-Host "[FAIL] $msg" -ForegroundColor Red
    exit 1
}

if (-not $GameDir) {
    $candidates = @(
        'C:\Program Files (x86)\Steam\steamapps\common\QueensDomain',
        'C:\Program Files\Steam\steamapps\common\QueensDomain'
    )
    $steamPath = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if ($steamPath) {
        $candidates += (Join-Path $steamPath 'steamapps\common\QueensDomain')
    }
    $steamInstall = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath
    if ($steamInstall) {
        $candidates += (Join-Path $steamInstall 'steamapps\common\QueensDomain')
    }
    foreach ($candidate in $candidates) {
        if (Test-Path (Join-Path $candidate 'QueensDomain\Binaries\Win64\QueensDomain-Win64-Shipping.exe')) {
            $GameDir = $candidate
            break
        }
    }
}

if (-not $GameDir) {
    Fail '找不到游戏目录。请用 -GameDir 指定包含 QueensDomain 文件夹的安装目录。'
}
if (-not (Test-Path (Join-Path $GameDir 'QueensDomain\Binaries\Win64\QueensDomain-Win64-Shipping.exe'))) {
    Fail "不是有效的 QueensDomain 游戏目录: $GameDir"
}

$Win64 = Join-Path $GameDir 'QueensDomain\Binaries\Win64'
$ModsDir = Join-Path $Win64 'Mods'
$dest = Join-Path $ModsDir 'QDSoulsMessages'
$modsTxt = Join-Path $ModsDir 'mods.txt'

if (Get-Process -Name 'QueensDomain-Win64-Shipping' -ErrorAction SilentlyContinue) {
    Fail '游戏正在运行，请先退出游戏再卸载。'
}

Get-Process -Name 'qd_net_agent' -ErrorAction SilentlyContinue | Stop-Process -Force

if (Test-Path $dest) {
    Remove-Item $dest -Recurse -Force
    Write-Ok "已删除 Mod 目录: $dest"
} else {
    Write-Warn "未找到 Mod 目录: $dest"
}

if (Test-Path $modsTxt) {
    $lines = @(Get-Content $modsTxt)
    $filtered = @()
    foreach ($line in $lines) {
        if ($line -notmatch '^\s*QDSoulsMessages\s*:') {
            $filtered += $line
        }
    }
    if ($filtered.Count -ne $lines.Count) {
        Set-Content -Path $modsTxt -Value $filtered -Encoding UTF8
        Write-Ok '已从 mods.txt 移除 QDSoulsMessages'
    } else {
        Write-Info 'mods.txt 中没有 QDSoulsMessages 条目'
    }
} else {
    Write-Warn "未找到 mods.txt: $modsTxt"
}

if ($PurgeData) {
    $localDir = Join-Path $env:LOCALAPPDATA 'QDSoulsMessages'
    if (Test-Path $localDir) {
        Remove-Item $localDir -Recurse -Force
        Write-Ok "已清除本地数据: $localDir"
    } else {
        Write-Info '没有需要清除的本地数据'
    }
} else {
    Write-Info '本地身份/设置已保留；如需彻底重置，重新运行并加 -PurgeData'
}

Write-Ok '卸载完成'
