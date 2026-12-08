# QDSoulsMessages installer
# Checks for UE4SS v3.0.1, installs it automatically if missing, then installs the mod.
[CmdletBinding()]
param(
    [string]$GameDir = "",
    [string]$ZipPath = "",
    [string]$UE4SSZipPath = "",
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

function Write-Info($msg) { Write-Host "[INFO] $msg" -ForegroundColor Cyan }
function Write-Ok($msg) { Write-Host "[ OK ] $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-Host "[WARN] $msg" -ForegroundColor Yellow }
function Fail($msg) {
    Write-Host "[FAIL] $msg" -ForegroundColor Red
    exit 1
}

function Resolve-UE4SSZip {
    if ($UE4SSZipPath) {
        if (-not (Test-Path $UE4SSZipPath)) {
            Fail "指定的 UE4SS 安装包不存在: $UE4SSZipPath"
        }
        return (Resolve-Path $UE4SSZipPath).Path
    }
    $localCandidates = @(
        (Join-Path $PSScriptRoot 'zDEV-UE4SS_v3.0.1.zip'),
        (Join-Path $RepoRoot 'tools\zDEV-UE4SS_v3.0.1.zip')
    )
    foreach ($candidate in $localCandidates) {
        if (Test-Path $candidate) {
            return (Resolve-Path $candidate).Path
        }
    }
    $downloadUrl = 'https://github.com/UE4SS-RE/RE-UE4SS/releases/download/v3.0.1/zDEV-UE4SS_v3.0.1.zip'
    $downloadPath = Join-Path $env:TEMP 'zDEV-UE4SS_v3.0.1.zip'
    Write-Info '未找到本地 UE4SS 安装包，正在从官方 Release 下载...'
    try {
        Invoke-WebRequest -Uri $downloadUrl -OutFile $downloadPath -UseBasicParsing -TimeoutSec 300
    } catch {
        Fail "UE4SS 下载失败: $($_.Exception.Message)。请手动下载 $downloadUrl 并用 -UE4SSZipPath 指定。"
    }
    return $downloadPath
}

function Set-UE4SSRecommendedSettings($iniPath) {
    $text = Get-Content $iniPath -Raw
    $text = [regex]::Replace($text, '(?m)^\s*bUseUObjectArrayCache\s*=.*$', 'bUseUObjectArrayCache = false')
    $text = [regex]::Replace($text, '(?m)^\s*GraphicsAPI\s*=.*$', 'GraphicsAPI = dx11')
    Set-Content -Path $iniPath -Value $text -Encoding UTF8
}

$RepoRoot = Split-Path $PSScriptRoot -Parent
if (-not $ZipPath) {
    $localZip = Join-Path $PSScriptRoot 'QDSoulsMessages.zip'
    if (Test-Path $localZip) {
        $ZipPath = $localZip
    } else {
        $ZipPath = Join-Path $RepoRoot 'dist\QDSoulsMessages.zip'
    }
}
$ModSource = Join-Path $RepoRoot 'mod\QDSoulsMessages'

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

if (Get-Process -Name 'QueensDomain-Win64-Shipping' -ErrorAction SilentlyContinue) {
    Fail '游戏正在运行，请先退出游戏再安装。'
}

# --- UE4SS v3.0.1 check -----------------------------------------------------
$requiredFiles = @(
    (Join-Path $Win64 'UE4SS.dll'),
    (Join-Path $Win64 'dwmapi.dll'),
    (Join-Path $Win64 'UE4SS-settings.ini')
)
$missing = @()
foreach ($file in $requiredFiles) {
    if (-not (Test-Path $file)) {
        $missing += (Split-Path $file -Leaf)
    }
}
if ($missing.Count -gt 0) {
    if ($missing.Count -eq $requiredFiles.Count) {
        Write-Info '未检测到 UE4SS，开始自动安装 v3.0.1...'
        $ue4ssZip = Resolve-UE4SSZip
        Write-Info "使用 UE4SS 安装包: $ue4ssZip"
        try {
            Expand-Archive -Path $ue4ssZip -DestinationPath $Win64 -Force
        } catch {
            Fail "UE4SS 解压失败: $($_.Exception.Message)"
        }
        $autoIni = Join-Path $Win64 'UE4SS-settings.ini'
        if (Test-Path $autoIni) {
            Set-UE4SSRecommendedSettings $autoIni
        }
        $missing = @()
        foreach ($file in $requiredFiles) {
            if (-not (Test-Path $file)) {
                $missing += (Split-Path $file -Leaf)
            }
        }
        if ($missing.Count -gt 0) {
            Fail ("UE4SS 自动安装后仍缺少: " + ($missing -join ', '))
        }
        Write-Ok 'UE4SS v3.0.1 安装完成'
    } else {
        Fail ("UE4SS 安装不完整，缺少: " + ($missing -join ', ') + "。请先修复 UE4SS 安装。")
    }
}

$changelog = Join-Path $Win64 'Changelog.md'
$ue4ssVersion = $null
if (Test-Path $changelog) {
    $ue4ssVersion = ((Get-Content $changelog -TotalCount 1) -replace [char]0xFEFF, '').Trim()
}
if ($ue4ssVersion -eq 'v3.0.1') {
    Write-Ok '检测到 UE4SS v3.0.1'
} elseif ($ue4ssVersion) {
    Write-Warn "检测到 UE4SS 版本标记: $ue4ssVersion（本 Mod 仅在 v3.0.1 上验证）"
    if (-not $Force) {
        Fail 'UE4SS 版本不匹配。确认继续请加 -Force。'
    }
} else {
    Write-Warn '未找到 Changelog.md，无法确认 UE4SS 版本，继续安装。'
}

$iniPath = Join-Path $Win64 'UE4SS-settings.ini'
$iniText = Get-Content $iniPath -Raw
$settingsOk = $true
if ($iniText -notmatch '(?m)^\s*bUseUObjectArrayCache\s*=\s*false\s*$') {
    Write-Warn 'UE4SS-settings.ini 建议设置: bUseUObjectArrayCache = false'
    $settingsOk = $false
}
if ($iniText -notmatch '(?m)^\s*GraphicsAPI\s*=\s*dx11\s*$') {
    Write-Warn 'UE4SS-settings.ini 建议设置: GraphicsAPI = dx11'
    $settingsOk = $false
}
if (-not $settingsOk) {
    Write-Warn '以上两项不匹配可能导致启动不稳定，建议先手动修改。'
}

# --- install ----------------------------------------------------------------
if (-not (Test-Path $ZipPath) -and -not (Test-Path $ModSource)) {
    $downloadUrl = 'https://github.com/plankton12138/QueensDomin-mod-SoulsMessages/releases/latest/download/QDSoulsMessages.zip'
    $downloadPath = Join-Path $env:TEMP 'QDSoulsMessages.zip'
    Write-Info "未找到本地安装包，尝试从 GitHub 下载..."
    try {
        Invoke-WebRequest -Uri $downloadUrl -OutFile $downloadPath -UseBasicParsing
        $ZipPath = $downloadPath
        Write-Ok "下载完成: $downloadPath"
    } catch {
        Fail "下载失败: $($_.Exception.Message)。请手动下载 $downloadUrl 并用 -ZipPath 指定。"
    }
}

if (-not (Test-Path $ModsDir)) {
    New-Item -ItemType Directory -Path $ModsDir -Force | Out-Null
}

$dest = Join-Path $ModsDir 'QDSoulsMessages'
Get-Process -Name 'qd_net_agent' -ErrorAction SilentlyContinue | Stop-Process -Force
if (Test-Path $dest) {
    Remove-Item $dest -Recurse -Force
}

if (Test-Path $ZipPath) {
    Write-Info "从安装包安装: $ZipPath"
    $tempDir = Join-Path $env:TEMP ('qd_mod_' + [guid]::NewGuid().ToString('N'))
    Expand-Archive -Path $ZipPath -DestinationPath $tempDir -Force
    $expanded = Join-Path $tempDir 'QDSoulsMessages'
    if (-not (Test-Path $expanded)) {
        Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        Fail '安装包结构不正确：未找到 QDSoulsMessages 文件夹。'
    }
    Copy-Item $expanded $dest -Recurse -Force
    Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue
} elseif (Test-Path $ModSource) {
    Write-Info "从工作区安装: $ModSource"
    Copy-Item $ModSource $dest -Recurse -Force
} else {
    Fail "找不到安装包或 Mod 源目录: $ZipPath / $ModSource"
}

$modsTxt = Join-Path $ModsDir 'mods.txt'
$lines = @()
if (Test-Path $modsTxt) {
    $lines = @(Get-Content $modsTxt)
}
$filtered = @()
foreach ($line in $lines) {
    if ($line -notmatch '^\s*QDSoulsMessages\s*:') {
        $filtered += $line
    }
}
$inserted = $false
$outputLines = New-Object System.Collections.Generic.List[string]
foreach ($line in $filtered) {
    if (-not $inserted -and $line -match '^\s*Keybinds\s*:') {
        $outputLines.Add('QDSoulsMessages : 1')
        $inserted = $true
    }
    $outputLines.Add($line)
}
if (-not $inserted) {
    $outputLines.Add('QDSoulsMessages : 1')
}
Set-Content -Path $modsTxt -Value $outputLines -Encoding UTF8

if (-not (Test-Path (Join-Path $dest 'Scripts\main.lua'))) {
    Fail '安装后校验失败：未找到 Scripts\main.lua。'
}
if (-not (Test-Path (Join-Path $dest 'Bin\qd_net_agent.exe'))) {
    Fail '安装后校验失败：未找到 Bin\qd_net_agent.exe。'
}

Write-Ok "安装完成: $dest"
Write-Ok 'mods.txt 已写入 QDSoulsMessages : 1'
Write-Host '默认按键: H 菜单/设置, E 阅读, J 好评, K 差评' -ForegroundColor White
Write-Host '运行日志: %LOCALAPPDATA%\QDSoulsMessages\QDSoulsMessages.log' -ForegroundColor DarkGray
