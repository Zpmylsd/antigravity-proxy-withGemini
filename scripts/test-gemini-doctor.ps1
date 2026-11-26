<#
.SYNOPSIS
    gemini-doctor.ps1 的离线自测。全部在 %TEMP% 的临时目录内进行，不触碰真实安装目录、
    不读写注册表、不结束任何进程。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\test-gemini-doctor.ps1
#>
[CmdletBinding()]
param(
    [string]$DoctorPath = "",
    [switch]$KeepFixtures
)

$ErrorActionPreference = "Stop"

$script:PassCount = 0
$script:FailCount = 0
$script:Failures = New-Object System.Collections.ArrayList
$script:FixtureRoot = Join-Path ([IO.Path]::GetTempPath()) ("gemini-doctor-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))

if ([string]::IsNullOrWhiteSpace($DoctorPath)) {
    $DoctorPath = Join-Path $PSScriptRoot "gemini-doctor.ps1"
}
if (-not (Test-Path -LiteralPath $DoctorPath -PathType Leaf)) {
    throw "找不到 gemini-doctor.ps1: $DoctorPath"
}

. $DoctorPath -NoRun
$Json = $true
$Yes = $true

function Reset-State {
    $script:Findings = New-Object System.Collections.ArrayList
    $script:Verdicts = New-Object System.Collections.ArrayList
}

function Get-Findings {
    return @($script:Findings)
}

function Assert-True {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$Condition,
        [string]$Detail = ""
    )
    if ($Condition) {
        $script:PassCount++
        Write-Host ("  [通过] {0}" -f $Name) -ForegroundColor Green
    } else {
        $script:FailCount++
        [void]$script:Failures.Add("$Name  $Detail")
        Write-Host ("  [失败] {0}    {1}" -f $Name, $Detail) -ForegroundColor Red
    }
}

function Assert-Equal {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$Expected,
        $Actual
    )
    Assert-True -Name $Name -Condition ([string]$Expected -eq [string]$Actual) `
        -Detail ("期望 '{0}'，实际 '{1}'" -f $Expected, $Actual)
}

function Assert-HasCode {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Code,
        [ValidateSet("", "Pass", "Info", "Warn", "Fail")][string]$Level = ""
    )
    $items = Get-Findings | Where-Object { $_.Code -eq $Code }
    if ($Level) { $items = $items | Where-Object { $_.Level -eq $Level } }
    $count = @($items).Count
    Assert-True -Name $Name -Condition ($count -gt 0) `
        -Detail ("未找到 Code={0} Level={1}，实际条目: {2}" -f $Code, $Level,
            ((Get-Findings | ForEach-Object { $_.Code + ":" + $_.Level }) -join ", "))
}

function New-PeStub {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [ValidateSet("x64", "x86", "ARM64")][string]$Arch = "x64",
        [int]$Size = 512
    )
    $bytes = New-Object byte[] $Size
    $bytes[0] = 0x4D; $bytes[1] = 0x5A
    $bytes[0x3C] = 0x80
    $bytes[0x80] = 0x50; $bytes[0x81] = 0x45
    switch ($Arch) {
        "x64"   { $bytes[0x84] = 0x64; $bytes[0x85] = 0x86 }
        "x86"   { $bytes[0x84] = 0x4C; $bytes[0x85] = 0x01 }
        "ARM64" { $bytes[0x84] = 0x64; $bytes[0x85] = 0xAA }
    }
    [IO.File]::WriteAllBytes($Path, $bytes)
}

function New-GeminiFixture {
    param([ValidateSet("x64", "x86", "ARM64")][string]$ExeArch = "x64")
    $id = [guid]::NewGuid().ToString('N').Substring(0, 6)
    $install = Join-Path $script:FixtureRoot ("install-" + $id)
    $source = Join-Path $script:FixtureRoot ("source-" + $id)
    New-Item -ItemType Directory -Path $install -Force | Out-Null
    New-Item -ItemType Directory -Path $source -Force | Out-Null
    New-PeStub -Path (Join-Path $install "Gemini.exe") -Arch $ExeArch
    New-PeStub -Path (Join-Path $source "version.dll") -Arch "x64"
    return [pscustomobject]@{ Install = $install; Source = $source }
}

try {
    New-Item -ItemType Directory -Path $script:FixtureRoot -Force | Out-Null

    Write-Host ""
    Write-Host "== 用例 1: PE 架构识别 (x64 / x86 / ARM64) ==" -ForegroundColor White
    $armExe = Join-Path $script:FixtureRoot "gemini-arm64.exe"
    New-PeStub -Path $armExe -Arch "ARM64"
    Assert-Equal -Name "ARM64 桩识别为 ARM64" -Expected "ARM64" -Actual (Get-PeArchitecture $armExe)

    Write-Host ""
    Write-Host "== 用例 2: 版本子目录自动解析 (Application / app-x.y.z) ==" -ForegroundColor White
    $omahaRoot = Join-Path $script:FixtureRoot "omaha-gemini"
    $omahaApp = Join-Path $omahaRoot "Application"
    New-Item -ItemType Directory -Path $omahaApp -Force | Out-Null
    New-PeStub -Path (Join-Path $omahaApp "Gemini.exe") -Arch "x64"
    Assert-Equal -Name "Application 子目录自动解析" -Expected (Get-NormalizedPath $omahaApp) -Actual (Resolve-GeminiAppDir $omahaRoot)

    Write-Host ""
    Write-Host "== 用例 3: Setup 首次部署与 Repair 更新后恢复 ==" -ForegroundColor White
    $fx = New-GeminiFixture -ExeArch "x64"
    Reset-State
    $setupOk = Invoke-Setup -BaseDir $fx.Install -SrcDir $fx.Source
    Assert-True -Name "Setup 返回成功" -Condition $setupOk
    Assert-True -Name "version.dll 已写入" -Condition (Test-FileExists (Join-Path $fx.Install "version.dll"))
    $writtenCfg = Read-JsonFile (Join-Path $fx.Install "config.json")
    Assert-True -Name "target_processes 包含 Gemini.exe" -Condition (@($writtenCfg.target_processes) -contains "Gemini.exe")
    Assert-True -Name "target_processes 包含 GeminiAppLauncher.exe" -Condition (@($writtenCfg.target_processes) -contains "GeminiAppLauncher.exe")

    # 模拟自动更新清空 version.dll，同时保留用户自定义端口 10808
    $writtenCfg.proxy.port = 10808
    Write-JsonFile -Path (Join-Path $fx.Install "config.json") -Object $writtenCfg
    Remove-Item -LiteralPath (Join-Path $fx.Install "version.dll") -Force
    Reset-State
    $repairOk = Invoke-Repair -BaseDir $fx.Install -SrcDir $fx.Source
    Assert-True -Name "Repair 返回成功" -Condition $repairOk
    Assert-True -Name "version.dll 已从母本恢复" -Condition (Test-FileExists (Join-Path $fx.Install "version.dll"))
    $preservedCfg = Read-JsonFile (Join-Path $fx.Install "config.json")
    Assert-Equal -Name "Repair 保留用户端口 10808" -Expected 10808 -Actual $preservedCfg.proxy.port

    Write-Host ""
    Write-Host "== 用例 4: 阻止向 ARM64 Gemini 部署 x64 version.dll ==" -ForegroundColor White
    $fxArm = New-GeminiFixture -ExeArch "ARM64"
    Reset-State
    $armSetupOk = Invoke-Setup -BaseDir $fxArm.Install -SrcDir $fxArm.Source
    Assert-True -Name "ARM64 架构不匹配时阻止部署" -Condition (-not $armSetupOk)
    Assert-HasCode -Name "报告 ArchMismatch" -Code "ArchMismatch" -Level "Fail"
    Assert-True -Name "未污染 ARM64 目录" -Condition (-not (Test-FileExists (Join-Path $fxArm.Install "version.dll")))

    Write-Host ""
    Write-Host "== 用例 5: 体检识别 target_processes 漏配 Gemini.exe ==" -ForegroundColor White
    $fxMiss = New-GeminiFixture -ExeArch "x64"
    Copy-Item -LiteralPath (Join-Path $fxMiss.Source "version.dll") -Destination (Join-Path $fxMiss.Install "version.dll") -Force
    $oldCfg = [pscustomobject]@{
        proxy                = @{ type = "socks5"; host = "127.0.0.1"; port = 7890 }
        child_injection      = $true
        child_injection_mode = "filtered"
        target_processes     = @("Antigravity.exe", "language_server.exe")
    }
    Write-JsonFile -Path (Join-Path $fxMiss.Install "config.json") -Object $oldCfg
    Reset-State
    [void](Test-GeminiConfigContent -BaseDir $fxMiss.Install)
    Assert-HasCode -Name "检出 TargetProcessesMissingGemini" -Code "TargetProcessesMissingGemini" -Level "Fail"

    Write-Host ""
    Write-Host ("通过: {0}  失败: {1}" -f $script:PassCount, $script:FailCount) -ForegroundColor Cyan
    if ($script:FailCount -gt 0) { exit 1 }
} finally {
    if (-not $KeepFixtures -and (Test-Path -LiteralPath $script:FixtureRoot)) {
        Remove-Item -LiteralPath $script:FixtureRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
