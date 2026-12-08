$ErrorActionPreference = 'Stop'

$Csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $Csc)) {
    throw "csc.exe not found at $Csc"
}

$Src = 'c:\Projects\mods\client_agent\QdNetAgent.cs'
$OutDir = 'c:\Projects\mods\mod\QDSoulsMessages\Bin'
if (-not (Test-Path $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}
$OutExe = Join-Path $OutDir 'qd_net_agent.exe'

& $Csc /nologo /target:winexe /optimize+ /r:System.Net.Http.dll /r:System.Web.Extensions.dll "/out:$OutExe" "$Src"
if ($LASTEXITCODE -ne 0) {
    throw "csc compilation failed with exit code $LASTEXITCODE"
}
Write-Host "Built $OutExe ($((Get-Item $OutExe).Length) bytes)"
