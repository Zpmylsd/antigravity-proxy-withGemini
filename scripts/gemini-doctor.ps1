<#
.SYNOPSIS
    Gemini-Proxy 一键部署 / 健康诊断 / 故障修复脚本（专用于 Google Gemini Windows 桌面端）。

.DESCRIPTION
    一个脚本覆盖三种场景：

      -Action Diagnose  只读体检（默认）。判断补丁是否被 Gemini 自动更新清空、
                        补丁是否与 Gemini.exe 架构一致（含 ARM64 检测）、是否被目标进程加载、
                        代理端口与协议是否匹配，并结合代理侧与客户端日志给出可执行的结论。
      -Action Setup     首次部署。自动发现 Gemini 安装目录与本机代理端口/协议，写出 config.json，
                        并把 version.dll 补丁放入安装目录。
      -Action Repair    故障修复。从安装目录之外的发布包母本补回缺失的 version.dll 与 config.json。

    脚本不会强行结束任何进程，也不会自动重启应用；检测到托盘进程（GeminiAppLauncher.exe / Alt+Space）
    或主进程正在运行时会明确提示退出重开。

.PARAMETER InstallDir
    Google Gemini 桌面端安装目录（与 Gemini.exe 同级，或其父安装目录）。默认自动发现。

.PARAMETER SourceDir
    发布包母本目录，即包含 version.dll 的目录（如解压包内的 ide\）。默认自动发现。
    母本必须位于 Gemini 安装目录之外，否则客户端自动更新会把母本连同已部署补丁一起清掉。

.PARAMETER ProxyHost / ProxyPort / ProxyType
    本地代理监听地址。Setup 时若未指定 ProxyPort，脚本会探测常用端口与协议
    （Clash / Mihomo 7890、Clash Verge Rev 7897、v2rayN 10808/10809 等）。

.PARAMETER OverwriteConfig
    允许覆盖安装目录内已有的 config.json。默认不覆盖，以保留用户配好的端口与认证信息。

.PARAMETER WindowHours
    日志比对窗口（小时），默认 24。

.PARAMETER Json
    以 JSON 输出体检结果，便于其它工具或自动化脚本消费。

.PARAMETER NoRun
    只加载函数定义不执行主流程，供离线自测脚本点源引用。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\gemini-doctor.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\gemini-doctor.ps1 -Action Setup -ProxyPort 7897

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\gemini-doctor.ps1 -Action Repair -Yes
#>
[CmdletBinding()]
param(
    [ValidateSet("Diagnose", "Setup", "Repair")]
    [string]$Action = "Diagnose",
    [string]$InstallDir = "",
    [string]$SourceDir = "",
    [string]$ProxyHost = "",
    [int]$ProxyPort = 0,
    [ValidateSet("", "socks5", "http")]
    [string]$ProxyType = "",
    [switch]$OverwriteConfig,
    [switch]$Yes,
    [int]$WindowHours = 24,
    [switch]$Json,
    [switch]$NoRun
)

$ErrorActionPreference = "Stop"

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:Findings = New-Object System.Collections.ArrayList
$script:Verdicts = New-Object System.Collections.ArrayList
$script:Results = New-Object System.Collections.ArrayList
$script:WorstExitCode = 0

$script:LevelColor = @{
    Pass = "Green"
    Info = "Cyan"
    Warn = "Yellow"
    Fail = "Red"
}
$script:LevelLabel = @{
    Pass = "[通过]"
    Info = "[信息]"
    Warn = "[警告]"
    Fail = "[错误]"
}

# 常用本地代理监听端口：Clash / Mihomo、Clash Verge Rev、v2rayN、Shadowsocks 等。
$script:CommonProxyPorts = @(7890, 7897, 7891, 10808, 10809, 1080, 8118)

$script:GeminiExeNames = @("Gemini.exe", "Google Gemini.exe")
$script:HostProcessNames = @("Gemini", "Google Gemini")
$script:TrayProcessNames = @("GeminiAppLauncher")

# ---------------------------------------------------------------------------
# 输出与基础工具
# ---------------------------------------------------------------------------

function Write-Line {
    param([string]$Text, [string]$Color = "Gray")
    if ($Json) { return }
    Write-Host $Text -ForegroundColor $Color
}

function Write-Section {
    param([string]$Title)
    if ($Json) { return }
    Write-Host ""
    Write-Host "== $Title ==" -ForegroundColor White
}

function Add-Finding {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("Pass", "Info", "Warn", "Fail")]
        [string]$Level,
        [Parameter(Mandatory = $true)]
        [string]$Code,
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [string]$Hint = ""
    )
    $finding = [pscustomobject]@{
        Level   = $Level
        Code    = $Code
        Message = $Message
        Hint    = $Hint
    }
    [void]$script:Findings.Add($finding)
    if (-not $Json) {
        Write-Host ("  {0} {1}  {2}" -f $script:LevelLabel[$Level], $Code, $Message) `
            -ForegroundColor $script:LevelColor[$Level]
        if (-not [string]::IsNullOrWhiteSpace($Hint)) {
            Write-Host ("         建议: {0}" -f $Hint) -ForegroundColor DarkGray
        }
    }
}

function Add-Verdict {
    param([Parameter(Mandatory = $true)][string]$Text)
    if (-not $script:Verdicts.Contains($Text)) {
        [void]$script:Verdicts.Add($Text)
    }
}

function Get-CodeCount {
    param(
        [Parameter(Mandatory = $true)][string]$Code,
        [ValidateSet("All", "Pass", "Info", "Warn", "Fail")][string]$Level = "All"
    )
    $items = $script:Findings | Where-Object { $_.Code -eq $Code }
    if ($Level -ne "All") { $items = $items | Where-Object { $_.Level -eq $Level } }
    return @($items).Count
}

function Get-LevelCount {
    param([Parameter(Mandatory = $true)][ValidateSet("Pass", "Info", "Warn", "Fail")][string]$Level)
    return @($script:Findings | Where-Object { $_.Level -eq $Level }).Count
}

function Get-NormalizedPath {
    param([AllowNull()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return "" }
    try {
        return [IO.Path]::GetFullPath($Path).TrimEnd([char[]]@('\', '/'))
    } catch {
        return $Path.TrimEnd([char[]]@('\', '/'))
    }
}

function Test-PathInside {
    param([AllowNull()][string]$Child, [AllowNull()][string]$Parent)
    $childPath = Get-NormalizedPath $Child
    $parentPath = Get-NormalizedPath $Parent
    if ([string]::IsNullOrWhiteSpace($childPath) -or [string]::IsNullOrWhiteSpace($parentPath)) {
        return $false
    }
    return $childPath.Equals($parentPath, 'OrdinalIgnoreCase') -or
        $childPath.StartsWith(($parentPath + '\'), 'OrdinalIgnoreCase') -or
        $childPath.StartsWith(($parentPath + '/'), 'OrdinalIgnoreCase')
}

function Test-FileExists {
    param([AllowNull()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    return Test-Path -LiteralPath $Path -PathType Leaf
}

function Get-FileSha256 {
    param([string]$Path)
    if (-not (Test-FileExists $Path)) { return "" }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

# 读取 PE 头判断架构（支持 x86 / x64 / ARM64），防止 x64 version.dll 放入 ARM64 Gemini 目录。
function Get-PeArchitecture {
    param([string]$Path)
    if (-not (Test-FileExists $Path)) { return "缺失" }
    $stream = $null
    try {
        $stream = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        $reader = New-Object IO.BinaryReader($stream)
        $stream = $null
        try {
            if ($reader.ReadInt16() -ne 0x5A4D) { return "非 PE" }        # "MZ"
            $reader.BaseStream.Position = 0x3C
            $peOffset = $reader.ReadInt32()
            if ($peOffset -le 0 -or ($peOffset + 6) -gt $reader.BaseStream.Length) { return "非 PE" }
            $reader.BaseStream.Position = $peOffset
            if ($reader.ReadInt32() -ne 0x00004550) { return "非 PE" }    # "PE\0\0"
            $machine = $reader.ReadUInt16()
            switch ($machine) {
                0x014c { return "x86" }
                0x8664 { return "x64" }
                0xAA64 { return "ARM64" }
                default { return ("未知 0x{0:X4}" -f $machine) }
            }
        } finally { $reader.Dispose() }
    } catch {
        return "读取失败"
    } finally {
        if ($stream) { $stream.Dispose() }
    }
}

# config-web.html 可能导出带注释的 JSONC，这里做容错解析。
function ConvertFrom-TolerantJson {
    param([AllowNull()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    try { return ($Text | ConvertFrom-Json) } catch { }

    $builder = New-Object Text.StringBuilder
    foreach ($line in ($Text -split "`r?`n")) {
        $lineBuilder = New-Object Text.StringBuilder
        $inString = $false
        $previous = ''
        $index = 0
        while ($index -lt $line.Length) {
            $char = $line[$index]
            if ($inString) {
                [void]$lineBuilder.Append($char)
                if ($char -eq '"' -and $previous -ne '\') { $inString = $false }
                $previous = $char
                $index++
                continue
            }
            if ($char -eq '"') {
                $inString = $true
                [void]$lineBuilder.Append($char)
                $previous = $char
                $index++
                continue
            }
            if ($char -eq '/' -and ($index + 1) -lt $line.Length) {
                $next = $line[$index + 1]
                if ($next -eq '/') { break }
                if ($next -eq '*') {
                    $close = $line.IndexOf('*/', ($index + 2))
                    if ($close -lt 0) { break }
                    $index = $close + 2
                    continue
                }
            }
            [void]$lineBuilder.Append($char)
            $previous = $char
            $index++
        }
        [void]$builder.AppendLine($lineBuilder.ToString())
    }
    $cleaned = [regex]::Replace($builder.ToString(), ',(\s*[}\]])', '$1')
    try { return ($cleaned | ConvertFrom-Json) } catch { return $null }
}

function Read-TextFile {
    param([string]$Path)
    if (-not (Test-FileExists $Path)) { return "" }
    $stream = $null
    try {
        $stream = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::UTF8)
        $stream = $null
        $text = $reader.ReadToEnd()
        $reader.Dispose()
        return $text
    } catch {
        return ""
    } finally {
        if ($stream) { $stream.Dispose() }
    }
}

function Read-JsonFile {
    param([string]$Path)
    $text = Read-TextFile $Path
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    return (ConvertFrom-TolerantJson $text)
}

function Write-JsonFile {
    param([string]$Path, [Parameter(Mandatory = $true)]$Object)
    $text = ($Object | ConvertTo-Json -Depth 20)
    [IO.File]::WriteAllText($Path, $text, $script:Utf8NoBom)
}

function Read-FileTail {
    param([string]$Path, [int]$Lines = 500)
    $text = Read-TextFile $Path
    if ([string]::IsNullOrWhiteSpace($text)) { return @() }
    $all = @($text -split "`r?`n")
    if ($all.Count -gt $Lines) {
        return @($all[($all.Count - $Lines)..($all.Count - 1)])
    }
    return $all
}

function Test-TcpPort {
    param([string]$ComputerName = "127.0.0.1", [int]$Port = 0, [int]$TimeoutMs = 1200)
    if ($Port -le 0) { return $false }
    $client = New-Object Net.Sockets.TcpClient
    try {
        $async = $client.ConnectAsync($ComputerName, $Port)
        if (-not $async.Wait($TimeoutMs)) { return $false }
        return $client.Connected
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-NormalizedProxyType {
    param([string]$Type)
    $t = ([string]$Type).Trim().ToLowerInvariant()
    if ($t -eq "https") { return "http" }
    return $t
}

function Test-ProxyProtocol {
    param([string]$ComputerName = "127.0.0.1", [int]$Port = 0, [int]$TimeoutMs = 2000)
    if ($Port -le 0) { return "" }
    $exchange = {
        param([byte[]]$Request)
        $client = New-Object Net.Sockets.TcpClient
        try {
            $async = $client.ConnectAsync($ComputerName, $Port)
            if (-not $async.Wait($TimeoutMs) -or -not $client.Connected) { return $null }
            $stream = $client.GetStream()
            $stream.ReadTimeout = $TimeoutMs
            $stream.WriteTimeout = $TimeoutMs
            $stream.Write($Request, 0, $Request.Length)
            $buffer = New-Object byte[] 16
            $read = $stream.Read($buffer, 0, $buffer.Length)
            if ($read -le 0) { return $null }
            return , ([byte[]]($buffer[0..($read - 1)]))
        } catch {
            return $null
        } finally {
            $client.Close()
        }
    }
    $reply = & $exchange ([byte[]](5, 1, 0))
    if ($reply -and $reply[0] -eq 5) { return "socks5" }
    $connect = [Text.Encoding]::ASCII.GetBytes("CONNECT 127.0.0.1:9 HTTP/1.1`r`nHost: 127.0.0.1:9`r`n`r`n")
    $reply = & $exchange $connect
    if ($reply -and $reply.Length -ge 5 -and [Text.Encoding]::ASCII.GetString($reply, 0, 5) -eq "HTTP/") { return "http" }
    return ""
}

function Confirm-Choice {
    param([string]$Question)
    if ($Yes) { return $true }
    if (-not [Environment]::UserInteractive) { return $true }
    $answer = Read-Host "$Question [y/N]"
    return ($answer -match '^\s*[yY]')
}

function Get-TimeFromLine {
    param([string]$Line)
    if ($Line -match '(?<y>\d{4})-(?<mo>\d{2})-(?<d>\d{2})[ T](?<h>\d{2}):(?<mi>\d{2}):(?<s>\d{2})') {
        try {
            return New-Object DateTime(
                [int]$Matches['y'], [int]$Matches['mo'], [int]$Matches['d'],
                [int]$Matches['h'], [int]$Matches['mi'], [int]$Matches['s'])
        } catch { return $null }
    }
    return $null
}

# ---------------------------------------------------------------------------
# Gemini 目录与母本发现
# ---------------------------------------------------------------------------

function Test-GeminiDir {
    param([AllowNull()][string]$Dir)
    if ([string]::IsNullOrWhiteSpace($Dir)) { return $false }
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return $false }
    foreach ($exe in $script:GeminiExeNames) {
        if (Test-FileExists (Join-Path $Dir $exe)) { return $true }
    }
    return $false
}

function Resolve-GeminiAppDir {
    param([AllowNull()][string]$BaseDir)
    if ([string]::IsNullOrWhiteSpace($BaseDir)) { return "" }
    $clean = $BaseDir.Trim().Trim('"').TrimEnd('\', '/')
    if ([string]::IsNullOrWhiteSpace($clean) -or -not (Test-Path -LiteralPath $clean -PathType Container)) { return "" }
    if (Test-GeminiDir $clean) { return (Get-NormalizedPath $clean) }

    foreach ($subName in @("Application", "current")) {
        $sub = Join-Path $clean $subName
        if (Test-GeminiDir $sub) { return (Get-NormalizedPath $sub) }
    }

    $subDirs = @(Get-ChildItem -LiteralPath $clean -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending)
    foreach ($d in $subDirs) {
        if (Test-GeminiDir $d.FullName) {
            return (Get-NormalizedPath $d.FullName)
        }
    }
    return ""
}

function Get-PatchFileNames {
    return @("version.dll")
}

function Find-GeminiInstallDirs {
    $found = New-Object System.Collections.Generic.List[string]

    function Add-Candidate {
        param([AllowNull()][string]$Dir)
        $resolved = Resolve-GeminiAppDir $Dir
        if (-not $resolved) { return }
        if (-not $found.Contains($resolved)) { [void]$found.Add($resolved) }
    }

    # 1) gemini-setup.bat 记录的绑定路径
    $pathRecordCandidates = @(
        (Join-Path $PSScriptRoot "gemini_path.txt"),
        (Join-Path (Split-Path -Parent $PSScriptRoot) "gemini_path.txt")
    )
    foreach ($rec in $pathRecordCandidates) {
        if (Test-FileExists $rec) {
            $saved = (Read-TextFile $rec).Trim()
            if ($saved) {
                Add-Candidate $saved
                Add-Candidate (Split-Path -Parent $saved)
            }
        }
    }

    # 2) 注册表 Uninstall（含 InstallLocation 与 DisplayIcon）
    $registryRoots = @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($root in $registryRoots) {
        Get-ItemProperty -Path $root -ErrorAction SilentlyContinue | ForEach-Object {
            $display = [string]$_.DisplayName
            if ($display -notmatch '(?i)gemini' -or $display -match '(?i)antigravity') { return }
            $location = [string]$_.InstallLocation
            if (-not [string]::IsNullOrWhiteSpace($location)) {
                Add-Candidate $location
            }
            $icon = [string]$_.DisplayIcon
            if (-not [string]::IsNullOrWhiteSpace($icon)) {
                $s = $icon.Trim()
                $comma = $s.LastIndexOf(',')
                if ($comma -gt 0) { $s = $s.Substring(0, $comma) }
                $s = $s.Trim().Trim('"')
                if ($s -match '\.exe$' -and (Test-FileExists $s)) {
                    Add-Candidate (Split-Path -Parent $s)
                }
            }
        }
    }

    # 3) 常见 Google Update / Electron / Squirrel 默认目录
    $knownPaths = @(
        (Join-Path $env:LOCALAPPDATA "Google\Gemini\Application"),
        (Join-Path $env:LOCALAPPDATA "Google\Gemini"),
        (Join-Path $env:LOCALAPPDATA "Programs\Gemini"),
        (Join-Path $env:LOCALAPPDATA "Programs\Google Gemini"),
        (Join-Path $env:LOCALAPPDATA "Gemini"),
        (Join-Path $env:ProgramFiles "Google\Gemini\Application"),
        (Join-Path $env:ProgramFiles "Google\Gemini"),
        (Join-Path $env:ProgramFiles "Gemini")
    )
    if (${env:ProgramFiles(x86)}) {
        $knownPaths += @(
            (Join-Path ${env:ProgramFiles(x86)} "Google\Gemini\Application"),
            (Join-Path ${env:ProgramFiles(x86)} "Google\Gemini"),
            (Join-Path ${env:ProgramFiles(x86)} "Gemini")
        )
    }
    foreach ($path in $knownPaths) { Add-Candidate $path }

    # 4) 开始菜单官方快捷方式（Gemini.lnk）
    $smDirs = @(
        [Environment]::GetFolderPath("Programs"),
        [Environment]::GetFolderPath("CommonPrograms")
    )
    foreach ($smDir in $smDirs) {
        if ([string]::IsNullOrWhiteSpace($smDir) -or -not (Test-Path -LiteralPath $smDir)) { continue }
        foreach ($lnkName in @("Gemini.lnk", "Google Gemini.lnk")) {
            $lnkPath = Join-Path $smDir $lnkName
            if (-not (Test-FileExists $lnkPath)) { continue }
            try {
                $wsh = New-Object -ComObject WScript.Shell
                $sc = $wsh.CreateShortcut($lnkPath)
                $target = [string]$sc.TargetPath
                [System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc) | Out-Null
                [System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) | Out-Null
                if ($target -and ($target -notlike "*GeminiLauncher.exe*") -and (Test-FileExists $target)) {
                    Add-Candidate (Split-Path -Parent $target)
                }
            } catch { }
        }
    }

    # 5) 正在运行的 Gemini 主进程或托盘助手进程
    Get-Process -Name ($script:HostProcessNames + $script:TrayProcessNames) -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            if ($_.Path) {
                $procDir = Split-Path -Parent $_.Path
                Add-Candidate $procDir
                Add-Candidate (Split-Path -Parent $procDir)
            }
        } catch { }
    }

    return @($found | Sort-Object)
}

function Get-GeminiDoctorStatePath {
    $dir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "antigravity-proxy"
    return Join-Path $dir "gemini-doctor-state.json"
}

function Save-GeminiDoctorSource {
    param([string]$BaseDir, [string]$SrcDir)
    if ([string]::IsNullOrWhiteSpace($SrcDir) -or [string]::IsNullOrWhiteSpace($BaseDir)) { return }
    if (Test-PathInside $SrcDir $BaseDir) { return }

    $statePath = Get-GeminiDoctorStatePath
    $stateDir = Split-Path -Parent $statePath
    if (-not (Test-Path -LiteralPath $stateDir -PathType Container)) {
        New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
    }
    $state = Read-JsonFile $statePath
    if (-not $state) { $state = [pscustomobject]@{ sources = @() } }
    if ($state.PSObject.Properties.Name -notcontains "sources") {
        $state | Add-Member -NotePropertyName "sources" -NotePropertyValue @()
    }

    $entry = [pscustomobject]@{
        variant     = "gemini"
        install_dir = $BaseDir
        source_dir  = $SrcDir
        saved_at    = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    }
    $kept = @($state.sources | Where-Object { ([string]$_.install_dir) -ne $BaseDir })
    $merged = @($kept + $entry)
    $state | Add-Member -NotePropertyName "sources" -NotePropertyValue $merged -Force
    Write-JsonFile -Path $statePath -Object $state
}

function Find-GeminiSourceDir {
    param([string]$KnownInstallDir)
    $candidates = New-Object System.Collections.Generic.List[string]

    if (-not [string]::IsNullOrWhiteSpace($SourceDir)) {
        [void]$candidates.Add((Get-NormalizedPath $SourceDir))
    } else {
        $parentRoot = Split-Path -Parent $PSScriptRoot
        $roots = @(
            (Join-Path $PSScriptRoot "gemini"),
            (Join-Path $PSScriptRoot "ide"),
            (Join-Path $PSScriptRoot "..\output\ide"),
            (Join-Path $parentRoot "gemini"),
            (Join-Path $parentRoot "ide"),
            (Join-Path $parentRoot "output\ide"),
            (Join-Path $PSScriptRoot "Patch"),
            (Join-Path $parentRoot "Patch")
        )
        foreach ($root in $roots) { [void]$candidates.Add((Get-NormalizedPath $root)) }

        # 读取上次成功部署记录的母本位置
        $state = Read-JsonFile (Get-GeminiDoctorStatePath)
        if ($state -and $state.sources) {
            foreach ($item in @($state.sources)) {
                [void]$candidates.Add((Get-NormalizedPath ([string]$item.source_dir)))
            }
        }

        # 兜底：常用下载目录中的发布包
        $scanRoots = @(
            (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'),
            ([Environment]::GetFolderPath('LocalApplicationData'))
        )
        foreach ($scanRoot in $scanRoots) {
            Get-ChildItem -LiteralPath $scanRoot -Directory -Filter "*antigravity-proxy*" `
                -ErrorAction SilentlyContinue | ForEach-Object {
                [void]$candidates.Add((Get-NormalizedPath (Join-Path $_.FullName "ide")))
                [void]$candidates.Add((Get-NormalizedPath $_.FullName))
            }
        }

        [void]$candidates.Add((Get-NormalizedPath $PSScriptRoot))
    }

    foreach ($candidate in $candidates) {
        if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
        if (-not (Test-Path -LiteralPath $candidate -PathType Container)) { continue }
        if (-not [string]::IsNullOrWhiteSpace($KnownInstallDir) -and
            (Test-PathInside $candidate $KnownInstallDir)) { continue }
        if (Test-FileExists (Join-Path $candidate "version.dll")) {
            return $candidate
        }
    }
    return ""
}

# ---------------------------------------------------------------------------
# 运行状态（主进程 / Chromium 子进程 / GeminiAppLauncher 托盘进程）
# ---------------------------------------------------------------------------

function Get-GeminiRunningState {
    param([string]$BaseDir)

    $patchNames = @("version.dll")
    $parentScope = Split-Path -Parent $BaseDir
    $result = [pscustomobject]@{
        HostRunning   = 0
        HostInjected  = 0
        TrayRunning   = 0
        TrayInjected  = 0
        InjectedPaths = New-Object System.Collections.Generic.HashSet[string]
        Samples       = @()
        EnumerateOk   = $true
    }

    foreach ($name in ($script:HostProcessNames + $script:TrayProcessNames)) {
        $isTray = $script:TrayProcessNames -contains $name
        foreach ($proc in (Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            $procPath = ""
            try { $procPath = [string]$proc.Path } catch { }

            if ($procPath) {
                $inBase = Test-PathInside $procPath $BaseDir
                $inParent = $isTray -and (-not [string]::IsNullOrWhiteSpace($parentScope)) -and (Test-PathInside $procPath $parentScope)
                if (-not $inBase -and -not $inParent) { continue }
            }

            if ($isTray) { $result.TrayRunning++ } else { $result.HostRunning++ }

            $loadedPath = ""
            try {
                foreach ($module in $proc.Modules) {
                    $moduleName = [IO.Path]::GetFileName($module.FileName).ToLowerInvariant()
                    if ($patchNames -notcontains $moduleName) { continue }
                    if (Test-PathInside $module.FileName $BaseDir) {
                        $loadedPath = $module.FileName
                        [void]$result.InjectedPaths.Add($module.FileName)
                        break
                    }
                }
            } catch {
                $result.EnumerateOk = $false
            }

            if ($loadedPath) {
                if ($isTray) { $result.TrayInjected++ } else { $result.HostInjected++ }
            }
            if ($result.Samples.Count -lt 8) {
                $tag = if ($loadedPath) { "已加载补丁" } elseif ($isTray) { "托盘驻留助手" } else { "未加载补丁" }
                $result.Samples += ("{0} (PID {1}) {2}" -f $proc.ProcessName, $proc.Id, $tag)
            }
        }
    }
    return $result
}

# ---------------------------------------------------------------------------
# 日志证据
# ---------------------------------------------------------------------------

function Get-NewestLogFile {
    param([string]$Directory, [string[]]$Patterns)
    if ([string]::IsNullOrWhiteSpace($Directory)) { return $null }
    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { return $null }
    $best = $null
    foreach ($pattern in $Patterns) {
        Get-ChildItem -LiteralPath $Directory -Filter $pattern -File -ErrorAction SilentlyContinue |
            ForEach-Object {
                if (-not $best -or $_.LastWriteTime -gt $best.LastWriteTime) { $best = $_ }
            }
    }
    return $best
}

function Measure-LineHits {
    param([string[]]$Lines, [string]$Pattern)
    return @($Lines | Where-Object { $_ -match $Pattern }).Count
}

function Get-LastHitTime {
    param([string[]]$Lines, [string]$Pattern)
    $latest = $null
    foreach ($line in $Lines) {
        if ($line -notmatch $Pattern) { continue }
        $stamp = Get-TimeFromLine $line
        if ($stamp -and (-not $latest -or $stamp -gt $latest)) { $latest = $stamp }
    }
    return $latest
}

function Test-ProxyLogs {
    param([string]$BaseDir)
    Write-Section "代理侧日志"

    $items = @(
        (Get-NewestLogFile (Join-Path $BaseDir "logs") @("proxy-*.log", "proxy.log")),
        (Get-NewestLogFile $BaseDir @("proxy-*.log", "proxy.log"))
    ) | Where-Object { $_ }

    if ($items.Count -eq 0) {
        Add-Finding -Level "Warn" -Code "ProxyLogMissing" `
            -Message "Gemini 目录内没有 proxy 日志，无法确认 Hook 是否安装成功。" `
            -Hint "完全退出 Gemini（含系统托盘）后重新打开再体检；若仍无日志，说明 version.dll 未被进程加载。"
        return $false
    }

    $logItem = $items[0]
    $logAgeMinutes = [int]((Get-Date) - $logItem.LastWriteTime).TotalMinutes
    $lines = Read-FileTail -Path $logItem.FullName -Lines 1500
    Add-Finding -Level "Info" -Code "ProxyLogFile" `
        -Message ("读取 {0}（{1} 行，{2} 分钟前写入）" -f $logItem.Name, $lines.Count, $logAgeMinutes)

    $hookOk = (Measure-LineHits $lines "所有 API Hook 安装成功|Hook 安装成功") -gt 0
    $hookBad = (Measure-LineHits $lines "Hook 安装失败|MinHook 初始化失败|安装 Hook 失败") -gt 0
    $tunnelOk = (Measure-LineHits $lines "隧道建立成功|代理隧道就绪") -gt 0
    $tunnelBad = (Measure-LineHits $lines "隧道建立失败|握手失败") -gt 0
    $fakeIpRefused = ((Measure-LineHits $lines "actively refused|连接被拒绝|积极拒绝") -gt 0 -and
        (Measure-LineHits $lines "198\.1[89]\.") -gt 0)
    $crash = (Measure-LineHits $lines "0xc0000409|0xc0e90007") -gt 0

    if ($hookBad) {
        Add-Finding -Level "Fail" -Code "HookInstallFailed" -Message "日志显示 Hook 安装失败。" `
            -Hint "请确认 version.dll 与 Gemini.exe 架构一致（均为 x64）。"
    } elseif ($hookOk) {
        Add-Finding -Level "Pass" -Code "HookInstalled" -Message "日志显示网络 Hook 已安装。"
    } else {
        Add-Finding -Level "Warn" -Code "HookNotObserved" -Message "日志中没有 Hook 安装成功记录。" `
            -Hint "确认 version.dll 与 config.json 来自同一次构建，并完全退出（含托盘）后重启 Gemini。"
    }

    if ($tunnelBad) {
        Add-Finding -Level "Fail" -Code "TunnelFailed" -Message "日志显示代理隧道建立失败。" `
            -Hint "核对 config.json 的 proxy.host / proxy.port / proxy.type 与代理软件实际监听端口。"
    } elseif ($tunnelOk) {
        Add-Finding -Level "Pass" -Code "TunnelEstablished" -Message "日志显示代理隧道建立成功。"
    }

    if ($crash) {
        Add-Finding -Level "Fail" -Code "ProcessCrashObserved" -Message "日志中出现崩溃特征码。" `
            -Hint "检查是否存在第三方安全软件冲突或架构不匹配。"
    }

    if ($fakeIpRefused) {
        Add-Finding -Level "Warn" -Code "FakeIpRefused" -Message "日志中出现 198.18/19 段连接被拒绝。" `
            -Hint "核对本地代理端口是否可达，或尝试将 fake_ip.enabled 设为 false 验证。"
    }

    return ($hookOk -and $tunnelOk)
}

function Test-GeminiAppLogs {
    Write-Section "Gemini 客户端日志"

    $roots = @(
        (Join-Path $env:APPDATA "Gemini\logs"),
        (Join-Path $env:APPDATA "Google\Gemini\logs"),
        (Join-Path $env:LOCALAPPDATA "Google\Gemini\User Data"),
        (Join-Path $env:APPDATA "Gemini")
    )
    $logDir = $roots | Where-Object { Test-Path -LiteralPath $_ -PathType Container } | Select-Object -First 1
    if (-not $logDir) {
        Add-Finding -Level "Info" -Code "AppLogMissing" -Message "未找到 Gemini 客户端日志目录，跳过客户端日志比对。"
        return
    }

    $newestLog = Get-NewestLogFile $logDir @("main.log", "*.log")
    if (-not $newestLog) {
        Add-Finding -Level "Info" -Code "AppLogMissing" -Message "客户端日志目录内暂无 .log 文件。"
        return
    }

    $lines = Read-FileTail -Path $newestLog.FullName -Lines 2000
    $ageMinutes = [int]((Get-Date) - $newestLog.LastWriteTime).TotalMinutes
    Add-Finding -Level "Info" -Code "AppLogFile" `
        -Message ("读取 {0}（{1} 行，{2} 分钟前写入）" -f $newestLog.Name, $lines.Count, $ageMinutes)

    $locationBlock = Measure-LineHits $lines "User location is not supported|LOCATION_NOT_ELIGIBLE"
    if ($locationBlock -gt 0) {
        Add-Finding -Level "Fail" -Code "LocationRejected" `
            -Message ("日志命中地区不受支持限制 {0} 次。" -f $locationBlock) `
            -Hint "通常不是补丁问题，而是代理出口 IP 地区受限或 Google 账号关联地区受限，请优先更换支持的住宅/普通 ISP 出口 IP。"
        Add-Verdict "命中地区限制：优先检查代理出口 IP 国家/地区及 Google 账号关联地区。"
    }

    $netErrors = Measure-LineHits $lines "ERR_TIMED_OUT|ERR_PROXY_CONNECTION_FAILED|ERR_TUNNEL_CONNECTION_FAILED|ERR_CONNECTION_RESET"
    if ($netErrors -gt 0) {
        $lastHit = Get-LastHitTime $lines "ERR_TIMED_OUT|ERR_PROXY_CONNECTION_FAILED|ERR_TUNNEL_CONNECTION_FAILED|ERR_CONNECTION_RESET"
        $isFresh = if ($lastHit) { ((Get-Date) - $lastHit).TotalMinutes -le 30 } else { $ageMinutes -le 30 }
        if ($isFresh) {
            Add-Finding -Level "Warn" -Code "RendererNetworkError" `
                -Message ("客户端日志近期出现 {0} 次网络/代理加载错误。" -f $netErrors) `
                -Hint "确认本地代理端口在线、节点可用，并从系统托盘退出后重启 Gemini。"
        } else {
            Add-Finding -Level "Info" -Code "RendererNetworkErrorHistory" `
                -Message ("客户端日志累计 {0} 条历史网络错误记录（非最近半小时）。" -f $netErrors)
        }
    } else {
        Add-Finding -Level "Pass" -Code "RendererHealthy" -Message "客户端日志无近期网络超时或代理握手错误。"
    }
}

# ---------------------------------------------------------------------------
# 补丁与配置检查
# ---------------------------------------------------------------------------

function Test-GeminiPatchFiles {
    param([string]$BaseDir, [string]$SrcDir)

    $patchFiles = Get-PatchFileNames
    $missing = @($patchFiles | Where-Object { -not (Test-FileExists (Join-Path $BaseDir $_)) })

    if ($missing.Count -gt 0) {
        Add-Finding -Level "Fail" -Code "PatchMissing" `
            -Message ("Gemini 安装目录缺少补丁文件: {0}" -f ($missing -join ", ")) `
            -Hint "Gemini 客户端自动更新会覆盖或重建安装目录并清掉补丁，运行 gemini-doctor.ps1 -Action Repair 或通过「Gemini (代理)」快捷方式启动即可恢复。"
        Add-Verdict "补丁文件缺失：运行 gemini-doctor.ps1 -Action Repair 补回，然后从系统托盘完全退出并重新打开 Gemini。"
    } else {
        Add-Finding -Level "Pass" -Code "PatchPresent" `
            -Message ("补丁文件齐全: {0}" -f ($patchFiles -join ", "))
    }

    $exePath = $null
    foreach ($exe in $script:GeminiExeNames) {
        $candidate = Join-Path $BaseDir $exe
        if (Test-FileExists $candidate) { $exePath = $candidate; break }
    }
    $exeArch = if ($exePath) { Get-PeArchitecture $exePath } else { "缺失" }

    if ($exeArch -eq "ARM64") {
        Add-Finding -Level "Warn" -Code "Arm64ClientDetected" `
            -Message "检测到 Gemini.exe 为 ARM64 原生架构。" `
            -Hint "Windows on ARM 设备上官方安装器默认释放 ARM64 版 Gemini.exe，无法加载 x64/x86 的 version.dll；请改用 x64 版客户端或开启代理软件 TUN 模式。"
    }

    foreach ($file in $patchFiles) {
        $filePath = Join-Path $BaseDir $file
        if (-not (Test-FileExists $filePath)) { continue }
        $dllArch = Get-PeArchitecture $filePath
        if ($dllArch -in @("非 PE", "读取失败", "缺失")) {
            Add-Finding -Level "Fail" -Code "PatchFileInvalid" `
                -Message ("{0} 不是有效 PE 文件，可能被截断或损坏。" -f $file) `
                -Hint "用 -Action Repair 从母本重新复制。"
            continue
        }
        if ($exeArch -ne "缺失" -and $dllArch -ne $exeArch) {
            $archHint = if ($exeArch -eq "ARM64") {
                "ARM64 进程无法加载 x64/x86 DLL，请卸载安装目录中的 version.dll 并改用 x64 版 Gemini 或代理软件 TUN 模式。"
            } else {
                "x64 主程序必须配 x64 补丁，请下载对应架构的发布包 (*-ide-win-$exeArch.zip)。"
            }
            Add-Finding -Level "Fail" -Code "ArchMismatch" `
                -Message ("架构不匹配: Gemini 主程序为 {0}，{1} 为 {2}。" -f $exeArch, $file, $dllArch) `
                -Hint $archHint
            Add-Verdict "补丁与 Gemini 主程序架构不一致，必须使用相同架构补丁。"
        } else {
            Add-Finding -Level "Pass" -Code "ArchMatched" `
                -Message ("{0} 与 Gemini 主程序架构一致 ({1})。" -f $file, $dllArch)
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($SrcDir)) {
        foreach ($file in $patchFiles) {
            $installedHash = Get-FileSha256 (Join-Path $BaseDir $file)
            $sourceHash = Get-FileSha256 (Join-Path $SrcDir $file)
            if ($installedHash -and $sourceHash -and ($installedHash -ne $sourceHash)) {
                Add-Finding -Level "Warn" -Code "PatchDiffersFromSource" `
                    -Message ("{0} 与母本内容不同，可能版本不一致。" -f $file) `
                    -Hint "需要以母本覆盖时运行 -Action Repair -OverwriteConfig。"
            }
        }
    }

    if (-not (Test-FileExists (Join-Path $BaseDir "config.json"))) {
        Add-Finding -Level "Fail" -Code "ConfigMissing" `
            -Message "Gemini 目录缺少 config.json，DLL 将进入 BYPASS 模式而不安装代理 Hook。" `
            -Hint "运行 gemini-doctor.ps1 -Action Setup 生成，或双击 gemini-setup.bat 一键配置。"
        Add-Verdict "缺少 config.json：运行 gemini-doctor.ps1 -Action Setup 生成配置文件。"
        return $false
    }
    return ($missing.Count -eq 0)
}

function Test-GeminiConfigContent {
    param([string]$BaseDir)

    $configPath = Join-Path $BaseDir "config.json"
    if (-not (Test-FileExists $configPath)) {
        Add-Finding -Level "Info" -Code "ConfigNotDeployed" `
            -Message "安装目录内没有 config.json，跳过配置内容检查。"
        return $null
    }

    $config = Read-JsonFile $configPath
    if (-not $config) {
        Add-Finding -Level "Fail" -Code "ConfigUnreadable" `
            -Message "config.json 无法解析，DLL 会回退到 BYPASS 模式。" `
            -Hint "运行 -Action Setup -OverwriteConfig 重新生成配置文件。"
        Add-Verdict "config.json 解析失败，先修好配置文件。"
        return $null
    }
    Add-Finding -Level "Pass" -Code "ConfigParsed" -Message "config.json 解析成功。"

    if (-not $config.proxy -or [string]::IsNullOrWhiteSpace([string]$config.proxy.host) -or -not $config.proxy.port) {
        Add-Finding -Level "Fail" -Code "ConfigProxyMissing" -Message "config.json 缺少 proxy.host / proxy.port。" `
            -Hint "运行 -Action Setup 补齐代理地址。"
        return $config
    }

    $proxyHost = [string]$config.proxy.host
    $proxyPort = [int]$config.proxy.port
    if (Test-TcpPort -ComputerName $proxyHost -Port $proxyPort) {
        Add-Finding -Level "Pass" -Code "ProxyPortReachable" `
            -Message ("本地代理端口可达: {0}:{1}（{2}）" -f $proxyHost, $proxyPort, $config.proxy.type)
        $configuredType = Get-NormalizedProxyType ([string]$config.proxy.type)
        $detectedType = Test-ProxyProtocol -ComputerName $proxyHost -Port $proxyPort
        if ($detectedType -and $configuredType -and $detectedType -ne $configuredType) {
            Add-Finding -Level "Fail" -Code "ProxyTypeMismatch" `
                -Message ("端口 {0} 实际是 {1} 代理，但 config.json 的 proxy.type = {2}。" -f $proxyPort, $detectedType, $config.proxy.type) `
                -Hint ("把 proxy.type 改为 {0}（或运行 gemini-setup.bat 选择 [P] 自动修正），保存后重启 Gemini。" -f $detectedType)
            Add-Verdict ("代理类型与端口协议不符：把 proxy.type 改为 {0}。" -f $detectedType)
        }
    } else {
        $listenCandidates = @($script:CommonProxyPorts | Where-Object { Test-TcpPort -ComputerName $proxyHost -Port $_ })
        $hint = "代理软件可能未启动，或端口不是这个。"
        if ($listenCandidates.Count -gt 0) {
            $hint = ("本机实际在监听的相关代理端口: {0}，可在 gemini-setup.bat 中按 [P] 修改。" -f ($listenCandidates -join ", "))
        }
        Add-Finding -Level "Fail" -Code "ProxyPortUnreachable" `
            -Message ("无法连接本地代理 {0}:{1}。" -f $proxyHost, $proxyPort) -Hint $hint
        Add-Verdict "本地代理端口不通：先确认代理软件已启动且监听端口与 config.json 一致。"
    }

    if ($config.PSObject.Properties.Name -contains "child_injection" -and -not [bool]$config.child_injection) {
        Add-Finding -Level "Warn" -Code "ChildInjectionDisabled" `
            -Message "child_injection = false，Electron 子进程将仅依赖目录侧载而不做跨进程注入。" `
            -Hint "建议保持 child_injection = true 以确保所有 Chromium / 工具子进程稳定受控。"
    }
    if ([string]$config.child_injection_mode -eq "inherit") {
        Add-Finding -Level "Info" -Code "ChildInjectionInherit" `
            -Message "child_injection_mode = inherit，会注入所有子进程。"
    }

    $targets = @($config.target_processes)
    $injectionMode = ([string]$config.child_injection_mode).Trim().ToLowerInvariant()
    if (-not $injectionMode) { $injectionMode = "filtered" }
    if ($targets.Count -eq 0) {
        Add-Finding -Level "Info" -Code "TargetProcessesEmpty" `
            -Message "target_processes 为空，按默认行为注入全部子进程。"
    } elseif ($injectionMode -eq "filtered") {
        $coversGemini = @($targets | Where-Object { ([string]$_) -match '(?i)^gemini(\.exe)?$|^google gemini(\.exe)?$' }).Count -gt 0
        if (-not $coversGemini) {
            Add-Finding -Level "Fail" -Code "TargetProcessesMissingGemini" `
                -Message ("target_processes = [{0}] 未覆盖 Gemini.exe。" -f ($targets -join ", ")) `
                -Hint "在 target_processes 中加入 `"Gemini.exe`" 与 `"GeminiAppLauncher.exe`"，或运行 gemini-setup.bat 自动补齐。"
            Add-Verdict "target_processes 未覆盖 Gemini.exe：请运行 gemini-setup.bat 同步配置或运行 -Action Setup -OverwriteConfig。"
        } else {
            Add-Finding -Level "Pass" -Code "TargetProcessesCovered" `
                -Message ("target_processes 已覆盖 Gemini 进程: {0}" -f ($targets -join ", "))
        }
    }

    $allowedPorts = @($config.proxy_rules.allowed_ports)
    if ($allowedPorts.Count -gt 0 -and -not ($allowedPorts -contains 443)) {
        Add-Finding -Level "Warn" -Code "AllowedPortsMissing443" `
            -Message ("allowed_ports = [{0}] 不含 443，HTTPS 请求不会走代理。" -f ($allowedPorts -join ", "))
    }

    if ($config.fake_ip -and [bool]$config.fake_ip.enabled) {
        Add-Finding -Level "Info" -Code "FakeIpEnabled" `
            -Message ("FakeIP 已启用（{0}）。" -f $config.fake_ip.cidr)
    }

    return $config
}

# ---------------------------------------------------------------------------
# 部署与修复
# ---------------------------------------------------------------------------

function Copy-PatchFile {
    param([string]$SrcDir, [string]$BaseDir, [string]$FileName)

    $src = Join-Path $SrcDir $FileName
    $dst = Join-Path $BaseDir $FileName
    if (-not (Test-FileExists $src)) { throw "母本缺少文件: $src" }

    $temp = Join-Path $BaseDir ("{0}.gemini-doctor-{1}.tmp" -f $FileName, [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        Copy-Item -LiteralPath $src -Destination $temp -Force
        $srcHash = Get-FileSha256 $src
        $tempHash = Get-FileSha256 $temp
        if ($srcHash -ne $tempHash) { throw "写入后 SHA256 与母本不一致" }
        Move-Item -LiteralPath $temp -Destination $dst -Force
    } catch {
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        throw
    }
    return $dst
}

function Stop-IfSourceUnsafe {
    param([string]$SrcDir, [string]$BaseDir)
    if ([string]::IsNullOrWhiteSpace($SrcDir)) { return $false }
    if (Test-PathInside $SrcDir $BaseDir) {
        Add-Finding -Level "Fail" -Code "SourceInsideInstallDir" `
            -Message ("补丁母本位于 Gemini 安装目录内部: {0}" -f $SrcDir) `
            -Hint "请把发布包解压到安装目录之外（例如 %LOCALAPPDATA%\antigravity-proxy\ 或独立目录），避免客户端自动更新时连同母本一起被清空。"
        Add-Verdict "母本目录必须放在 Gemini 安装目录之外。"
        return $true
    }
    return $false
}

function Test-SourceArchCompatible {
    param([string]$SrcDir, [string]$BaseDir)
    $srcDll = Join-Path $SrcDir "version.dll"
    if (-not (Test-FileExists $srcDll)) { return $true }
    $exePath = $null
    foreach ($exe in $script:GeminiExeNames) {
        $c = Join-Path $BaseDir $exe
        if (Test-FileExists $c) { $exePath = $c; break }
    }
    if (-not $exePath) { return $true }

    $exeArch = Get-PeArchitecture $exePath
    $dllArch = Get-PeArchitecture $srcDll
    if ($exeArch -in @("缺失", "非 PE", "读取失败") -or $dllArch -in @("缺失", "非 PE", "读取失败")) {
        return $true
    }
    if ($exeArch -ne $dllArch) {
        $hint = if ($exeArch -eq "ARM64") {
            "当前 Gemini.exe 为 ARM64 原生客户端，x64/x86 version.dll 无法加载；请改用 x64 版客户端或代理软件 TUN 模式。"
        } else {
            "请下载与主程序同架构 ($exeArch) 的发布包后再执行部署。"
        }
        Add-Finding -Level "Fail" -Code "ArchMismatch" `
            -Message ("阻止部署：Gemini 主程序架构为 {0}，母本 version.dll 为 {1}。" -f $exeArch, $dllArch) `
            -Hint $hint
        Add-Verdict "补丁与 Gemini 主程序架构不一致，已中止写入。"
        return $false
    }
    return $true
}

function Report-RestartNeed {
    param($RunningState)
    $total = $RunningState.HostRunning + $RunningState.TrayRunning
    if ($total -gt 0) {
        Add-Finding -Level "Warn" -Code "RestartRequired" `
            -Message ("检测到 Gemini 相关进程正在运行（主进程/子进程 {0} 个，托盘助手 {1} 个）。" -f $RunningState.HostRunning, $RunningState.TrayRunning) `
            -Hint "补丁只在进程启动时加载：请右键系统托盘退出 Gemini（含 Alt+Space 驻留助手 GeminiAppLauncher.exe）后重新打开。"
        Add-Verdict "文件已就绪，请从系统托盘完全退出 Gemini 后重新打开以加载补丁。"
    }
}

function New-GeminiProxyProfile {
    param(
        [string]$ProxyHostValue,
        [int]$ProxyPortValue,
        [string]$ProxyTypeValue,
        [AllowNull()]$Base,
        [AllowNull()]$ExistingProxy = $null
    )

    $root = $Base
    if (-not $root) {
        $root = [pscustomobject]@{
            log_level               = "info"
            child_injection         = $true
            child_injection_mode    = "filtered"
            child_injection_exclude = @()
            traffic_logging         = $false
            fake_ip                 = @{ enabled = $true; cidr = "198.18.0.0/15" }
            timeout                 = @{ connect = 5000; recv = 5000; send = 5000 }
            diagnostics             = @{ agent_ip_probe = $false }
            proxy_rules             = @{
                allowed_ports = @(80, 443)
                dns_mode      = "direct"
                ipv6_mode     = "proxy"
                udp_mode      = "auto"
                udp_fallback  = "block"
                routing       = @{
                    enabled             = $true
                    priority_mode       = "order"
                    default_action      = "proxy"
                    use_default_private = $true
                    rules               = @()
                }
            }
            target_processes        = @(
                "Gemini.exe", "GeminiAppLauncher.exe",
                "Antigravity.exe", "Antigravity IDE.exe", "agy.exe",
                "language_server.exe", "language_server_windows", "node.exe"
            )
        }
    }

    $names = @($root.PSObject.Properties.Name)
    $proxyObj = [pscustomobject]@{
        type = $ProxyTypeValue
        host = $ProxyHostValue
        port = $ProxyPortValue
    }
    if ($ExistingProxy) {
        foreach ($authField in @("username", "password", "user", "pass")) {
            if ($ExistingProxy.PSObject.Properties.Name -contains $authField) {
                $proxyObj | Add-Member -NotePropertyName $authField -NotePropertyValue $ExistingProxy.$authField -Force
            }
        }
    }
    $root | Add-Member -NotePropertyName "proxy" -NotePropertyValue $proxyObj -Force

    if ($names -notcontains "target_processes") {
        $root | Add-Member -NotePropertyName "target_processes" -NotePropertyValue @(
            "Gemini.exe", "GeminiAppLauncher.exe",
            "Antigravity.exe", "Antigravity IDE.exe", "agy.exe",
            "language_server.exe", "language_server_windows", "node.exe"
        )
    } else {
        $targets = @($root.target_processes | ForEach-Object { [string]$_ } | Where-Object { $_ })
        if ($targets.Count -gt 0) {
            foreach ($req in @("Gemini.exe", "GeminiAppLauncher.exe")) {
                $hasReq = @($targets | Where-Object { $_ -ieq $req }).Count -gt 0
                if (-not $hasReq) { $targets += $req }
            }
            $root | Add-Member -NotePropertyName "target_processes" -NotePropertyValue $targets -Force
        }
    }
    if ($names -notcontains "child_injection") {
        $root | Add-Member -NotePropertyName "child_injection" -NotePropertyValue $true
    }
    if ($names -notcontains "child_injection_mode") {
        $root | Add-Member -NotePropertyName "child_injection_mode" -NotePropertyValue "filtered"
    }
    return $root
}

function Resolve-ProxySettings {
    param([string]$BaseDir)

    $hostValue = $ProxyHost
    $portValue = $ProxyPort
    $typeValue = $ProxyType

    $existing = Read-JsonFile (Join-Path $BaseDir "config.json")
    if ($existing -and $existing.proxy) {
        if ([string]::IsNullOrWhiteSpace($hostValue)) { $hostValue = [string]$existing.proxy.host }
        if ($portValue -eq 0) { $portValue = [int]$existing.proxy.port }
        if ([string]::IsNullOrWhiteSpace($typeValue)) { $typeValue = [string]$existing.proxy.type }
    }
    if ([string]::IsNullOrWhiteSpace($hostValue)) { $hostValue = "127.0.0.1" }

    $listening = @($script:CommonProxyPorts | Where-Object { Test-TcpPort -ComputerName $hostValue -Port $_ })
    if ($portValue -eq 0) {
        if ($listening.Count -gt 0) {
            $portValue = $listening[0]
            Add-Finding -Level "Info" -Code "ProxyPortAutoDetected" `
                -Message ("自动探测到本机代理端口 {0}（候选: {1}）" -f $portValue, ($listening -join ", "))
        } elseif ($Yes -or -not [Environment]::UserInteractive) {
            $portValue = 7890
            Add-Finding -Level "Warn" -Code "ProxyPortGuessed" `
                -Message "探测不到任何常用代理端口，暂用 7890。" `
                -Hint "确认代理软件已启动，或用 -ProxyPort 指定真实端口后重跑 -Action Setup。"
        } else {
            $typed = Read-Host "未探测到代理端口，请输入本地代理端口"
            if ($typed -match '^\d+$') { $portValue = [int]$typed } else { $portValue = 7890 }
        }
    } elseif ($listening.Count -gt 0 -and -not ($listening -contains $portValue)) {
        Add-Finding -Level "Warn" -Code "ProxyPortNotListening" `
            -Message ("指定端口 {0} 当前不可达，本机在监听的是 {1}。" -f $portValue, ($listening -join ", ")) `
            -Hint "确认代理软件端口设置，或改用探测到的端口。"
    }

    $detectedType = Test-ProxyProtocol -ComputerName $hostValue -Port $portValue
    if ([string]::IsNullOrWhiteSpace($typeValue)) {
        if ($detectedType) {
            $typeValue = $detectedType
            Add-Finding -Level "Info" -Code "ProxyTypeDetected" `
                -Message ("探测到端口 {0} 的代理协议为 {1}。" -f $portValue, $detectedType)
        } else {
            $typeValue = "socks5"
        }
    } elseif ($detectedType -and (Get-NormalizedProxyType $typeValue) -ne $detectedType) {
        Add-Finding -Level "Warn" -Code "ProxyTypeMismatch" `
            -Message ("端口 {0} 实际是 {1} 代理，但代理类型设为 {2}。" -f $portValue, $detectedType, $typeValue) `
            -Hint ("把 proxy.type 改为 {0}（已有 config.json 时加 -OverwriteConfig 重写）。" -f $detectedType)
    }

    $existingProxy = $null
    if ($existing -and $existing.proxy) { $existingProxy = $existing.proxy }
    return [pscustomobject]@{ Host = $hostValue; Port = $portValue; Type = $typeValue; Existing = $existingProxy }
}

function Invoke-Repair {
    param([string]$BaseDir, [string]$SrcDir)

    Write-Section "修复"
    if ([string]::IsNullOrWhiteSpace($SrcDir)) {
        Add-Finding -Level "Fail" -Code "SourceDirNotFound" `
            -Message "没有找到可用的补丁母本目录。" `
            -Hint "用 -SourceDir 指向解压后的发布包目录（内含 ide\version.dll），并保留它在安装目录之外作为长期恢复源。"
        Add-Verdict "缺少母本：下载桌面版发布包 (*-ide-win-x64.zip) 解压到安装目录之外，再运行 -Action Repair。"
        return $false
    }
    if (Stop-IfSourceUnsafe $SrcDir $BaseDir) { return $false }
    if (-not (Test-SourceArchCompatible -SrcDir $SrcDir -BaseDir $BaseDir)) { return $false }

    $state = Get-GeminiRunningState -BaseDir $BaseDir
    Add-Finding -Level "Info" -Code "RepairSource" -Message ("母本目录: {0}" -f $SrcDir)

    $patchFiles = Get-PatchFileNames
    $missing = @($patchFiles | Where-Object { -not (Test-FileExists (Join-Path $BaseDir $_)) })
    if ($missing.Count -eq 0 -and -not $OverwriteConfig) {
        Add-Finding -Level "Info" -Code "NothingToRepair" `
            -Message "补丁文件已在目录中，无需补写。" `
            -Hint "若仍未走代理，请查看运行状态中的 DllLoaded（是否从托盘重启）与 ProxyPortReachable。"
    }

    foreach ($file in $patchFiles) {
        $exists = Test-FileExists (Join-Path $BaseDir $file)
        if ($exists -and -not $OverwriteConfig) {
            Add-Finding -Level "Info" -Code "PatchKept" `
                -Message ("{0} 已存在，保持不动（需要用母本覆盖时加 -OverwriteConfig）。" -f $file)
            continue
        }
        try {
            $path = Copy-PatchFile -SrcDir $SrcDir -BaseDir $BaseDir -FileName $file
            Add-Finding -Level "Pass" -Code "PatchRestored" -Message ("已恢复 {0}" -f $path)
        } catch {
            Add-Finding -Level "Fail" -Code "PatchRestoreFailed" `
                -Message ("恢复 {0} 失败: {1}" -f $file, $_.Exception.Message) `
                -Hint "提示文件被占用说明旧 DLL 仍在内存：请从系统托盘完全退出 Gemini（含 GeminiAppLauncher.exe）后重试。"
            return $false
        }
    }

    $configDst = Join-Path $BaseDir "config.json"
    $configSrc = Join-Path $SrcDir "config.json"
    if ((Test-FileExists $configSrc) -and (-not (Test-FileExists $configDst) -or $OverwriteConfig)) {
        try {
            $template = Read-JsonFile $configSrc
            $existingCfg = Read-JsonFile $configDst
            $existingProxy = if ($existingCfg -and $existingCfg.proxy) { $existingCfg.proxy } else { $null }
            $pHost = if ($existingProxy -and $existingProxy.host) { [string]$existingProxy.host } elseif ($template -and $template.proxy) { [string]$template.proxy.host } else { "127.0.0.1" }
            $pPort = if ($existingProxy -and $existingProxy.port) { [int]$existingProxy.port } elseif ($template -and $template.proxy) { [int]$template.proxy.port } else { 7890 }
            $pType = if ($existingProxy -and $existingProxy.type) { [string]$existingProxy.type } elseif ($template -and $template.proxy) { [string]$template.proxy.type } else { "socks5" }
            $profile = New-GeminiProxyProfile -ProxyHostValue $pHost -ProxyPortValue $pPort -ProxyTypeValue $pType -Base $template -ExistingProxy $existingProxy
            Write-JsonFile -Path $configDst -Object $profile
            Add-Finding -Level "Pass" -Code "ConfigRestored" -Message "已恢复 config.json（已包含 Gemini 进程列表）。"
        } catch {
            Add-Finding -Level "Fail" -Code "ConfigRestoreFailed" `
                -Message ("恢复 config.json 失败: {0}" -f $_.Exception.Message)
            return $false
        }
    } elseif (Test-FileExists $configDst) {
        # 保留现有配置的同时，若 filtered 模式下漏了 Gemini.exe 则自动补齐
        $curCfg = Read-JsonFile $configDst
        if ($curCfg -and ($curCfg.PSObject.Properties.Name -contains "target_processes")) {
            $tList = @($curCfg.target_processes | ForEach-Object { [string]$_ } | Where-Object { $_ })
            if ($tList.Count -gt 0 -and (@($tList | Where-Object { $_ -ieq "Gemini.exe" }).Count -eq 0)) {
                $tList += @("Gemini.exe", "GeminiAppLauncher.exe")
                $curCfg | Add-Member -NotePropertyName "target_processes" -NotePropertyValue $tList -Force
                Write-JsonFile -Path $configDst -Object $curCfg
                Add-Finding -Level "Pass" -Code "ConfigTargetPatched" -Message "已自动向现有 config.json 的 target_processes 补齐 Gemini.exe。"
            }
        }
        Add-Finding -Level "Info" -Code "ConfigPreserved" `
            -Message "保留安装目录内已有的 config.json 代理端口与认证配置。"
    }

    Report-RestartNeed -RunningState $state
    return $true
}

function Invoke-Setup {
    param([string]$BaseDir, [string]$SrcDir)

    Write-Section "首次部署"
    if ([string]::IsNullOrWhiteSpace($SrcDir)) {
        Add-Finding -Level "Fail" -Code "SourceDirNotFound" `
            -Message "没有找到补丁母本（version.dll），无法部署。" `
            -Hint "请在解压后的桌面版发布包目录内运行本脚本，或用 -SourceDir 指定。"
        return $false
    }
    if (Stop-IfSourceUnsafe $SrcDir $BaseDir) { return $false }
    if (-not (Test-SourceArchCompatible -SrcDir $SrcDir -BaseDir $BaseDir)) { return $false }

    $state = Get-GeminiRunningState -BaseDir $BaseDir
    $proxy = Resolve-ProxySettings $BaseDir
    $template = Read-JsonFile (Join-Path $SrcDir "config.json")
    $profile = New-GeminiProxyProfile -ProxyHostValue $proxy.Host -ProxyPortValue $proxy.Port `
        -ProxyTypeValue $proxy.Type -Base $template -ExistingProxy $proxy.Existing

    Write-Line ("目标目录 : {0}" -f $BaseDir) "White"
    Write-Line ("补丁母本 : {0}" -f $SrcDir) "White"
    Write-Line ("产品类型 : gemini-desktop" ) "White"
    Write-Line ("代理设置 : {0}:{1} ({2})" -f $proxy.Host, $proxy.Port, $proxy.Type) "White"
    Write-Line ("部署文件 : {0}" -f (((Get-PatchFileNames) + "config.json") -join ", ")) "White"

    if (($state.HostRunning + $state.TrayRunning) -gt 0) {
        Add-Finding -Level "Warn" -Code "AppRunningDuringSetup" `
            -Message "检测到 Gemini / 托盘助手进程正在运行。" `
            -Hint "部署会尝试写入文件，但正在运行的进程需退出重开才会加载新补丁；若提示文件被占用，请先从系统托盘退出 Gemini。"
    }

    if (-not $Yes -and [Environment]::UserInteractive) {
        if (-not (Confirm-Choice "确认执行 Gemini 代理部署")) {
            Add-Finding -Level "Info" -Code "Cancelled" -Message "用户取消部署。"
            return $false
        }
    }

    foreach ($file in (Get-PatchFileNames)) {
        try {
            $path = Copy-PatchFile -SrcDir $SrcDir -BaseDir $BaseDir -FileName $file
            Add-Finding -Level "Pass" -Code "PatchDeployed" -Message ("已部署 {0}" -f $path)
        } catch {
            Add-Finding -Level "Fail" -Code "PatchDeployFailed" `
                -Message ("部署 {0} 失败: {1}" -f $file, $_.Exception.Message) `
                -Hint "文件被占用时请先从系统托盘退出 Gemini；权限不足时以管理员运行。"
            return $false
        }
    }

    $configDst = Join-Path $BaseDir "config.json"
    if ((Test-FileExists $configDst) -and -not $OverwriteConfig) {
        $curCfg = Read-JsonFile $configDst
        if ($curCfg -and ($curCfg.PSObject.Properties.Name -contains "target_processes")) {
            $tList = @($curCfg.target_processes | ForEach-Object { [string]$_ } | Where-Object { $_ })
            if ($tList.Count -gt 0 -and (@($tList | Where-Object { $_ -ieq "Gemini.exe" }).Count -eq 0)) {
                $tList += @("Gemini.exe", "GeminiAppLauncher.exe")
                $curCfg | Add-Member -NotePropertyName "target_processes" -NotePropertyValue $tList -Force
                Write-JsonFile -Path $configDst -Object $curCfg
            }
        }
        Add-Finding -Level "Info" -Code "ConfigPreserved" `
            -Message "安装目录已有 config.json，未覆盖代理端口（需要按新代理端口重写请加 -OverwriteConfig）。"
    } else {
        try {
            Write-JsonFile -Path $configDst -Object $profile
            Add-Finding -Level "Pass" -Code "ConfigWritten" -Message ("已写出 {0}" -f $configDst)
        } catch {
            Add-Finding -Level "Fail" -Code "ConfigWriteFailed" `
                -Message ("写入 config.json 失败: {0}" -f $_.Exception.Message)
            return $false
        }
    }

    Report-RestartNeed -RunningState $state
    if (-not (Test-PathInside $SrcDir $BaseDir)) {
        Add-Verdict "部署完成：启动 Gemini 后再次运行 gemini-doctor.bat 体检，确认补丁已被进程加载。"
    }
    return $true
}

# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

function Resolve-TargetDirs {
    if (-not [string]::IsNullOrWhiteSpace($InstallDir)) {
        $resolved = Resolve-GeminiAppDir $InstallDir
        if (-not $resolved) {
            $specified = Get-NormalizedPath $InstallDir
            Add-Finding -Level "Fail" -Code "InstallDirInvalid" `
                -Message ("指定目录不是有效的 Gemini 安装目录: {0}" -f $specified) `
                -Hint "应传入与 Gemini.exe 同级的目录（或其外层安装根目录）。"
            return @()
        }
        return @($resolved)
    }

    $dirs = Find-GeminiInstallDirs
    if ($dirs.Count -eq 0) {
        Add-Finding -Level "Fail" -Code "InstallDirNotFound" `
            -Message "未发现 Google Gemini 桌面端安装目录。" `
            -Hint "请确认已安装 gemini.google/desktop 官方客户端，或用 -InstallDir 指定 Gemini.exe 所在目录（也可运行 gemini-setup.bat 手动选择）。"
        Add-Verdict "找不到 Gemini 安装目录：请先安装客户端，或运行 gemini-setup.bat 手动绑定路径。"
        return @()
    }
    if ($dirs.Count -gt 1) {
        Add-Finding -Level "Warn" -Code "InstallDirAmbiguous" `
            -Message ("发现多个 Gemini 目录: {0}" -f ($dirs -join " | ")) `
            -Hint "补丁需放在实际启动使用的目录；可用 -InstallDir 指定固定目录。"
    }
    return $dirs
}

function Complete-TargetReport {
    param([string]$BaseDir, [string]$SrcDir)

    Write-Section "结论"
    if ($Json) {
        [void]$script:Results.Add([pscustomobject]@{
            install_dir = $BaseDir
            variant     = "gemini"
            source_dir  = $SrcDir
            findings    = @($script:Findings)
            verdicts    = @($script:Verdicts)
        })
        return
    }

    if ($script:Verdicts.Count -gt 0) {
        foreach ($verdict in $script:Verdicts) {
            Write-Host ("  -> {0}" -f $verdict) -ForegroundColor Cyan
        }
    } else {
        $fail = Get-LevelCount "Fail"
        $warn = Get-LevelCount "Warn"
        if ($fail -eq 0 -and $warn -eq 0) {
            Write-Host "  一切正常：Gemini 补丁已部署、进程已加载、本地代理可用。" -ForegroundColor Green
        } elseif ($fail -eq 0) {
            Write-Host "  未发现阻断性问题，存在需要留意的告警。" -ForegroundColor Green
        } else {
            Write-Host ("  存在 {0} 项错误，请按上面标记为 [错误] 的条目处理。" -f $fail) -ForegroundColor Red
        }
    }
}

function Invoke-Diagnose {
    $dirs = Resolve-TargetDirs
    if ($dirs.Count -eq 0) {
        $script:WorstExitCode = 3
        Complete-TargetReport -BaseDir "" -SrcDir ""
        return
    }

    foreach ($dir in $dirs) {
        $srcDir = Find-GeminiSourceDir -KnownInstallDir $dir
        $script:Findings = New-Object System.Collections.ArrayList
        $script:Verdicts = New-Object System.Collections.ArrayList

        Write-Section "目标: $dir"
        Add-Finding -Level "Info" -Code "TargetVariant" `
            -Message ("产品类型: gemini-desktop；母本: {0}" -f $(if ($srcDir) { $srcDir } else { "未发现" }))

        [void](Test-GeminiPatchFiles -BaseDir $dir -SrcDir $srcDir)
        [void](Test-GeminiConfigContent -BaseDir $dir)
        $filesMissing = (Get-CodeCount "PatchMissing" -Level "Fail") -gt 0

        Write-Section "运行状态"
        $state = Get-GeminiRunningState -BaseDir $dir
        if (($state.HostRunning + $state.TrayRunning) -eq 0) {
            Add-Finding -Level "Info" -Code "AppNotRunning" `
                -Message "Gemini 进程未运行，无法验证补丁是否已被加载进内存。" `
                -Hint "启动一次 Gemini 后再运行 gemini-doctor.bat 体检即可确认加载状态。"
        } else {
            foreach ($sample in $state.Samples) { Write-Line ("    " + $sample) "DarkGray" }
            foreach ($path in $state.InjectedPaths) { Write-Line ("    补丁路径: " + $path) "DarkGray" }

            if ($state.HostInjected -eq 0 -and $state.HostRunning -gt 0) {
                Add-Finding -Level "Fail" -Code "DllNotLoaded" `
                    -Message ("{0} 个 Gemini 进程正在运行，但均未从安装目录加载 version.dll。" -f $state.HostRunning) `
                    -Hint "通常是部署补丁前 Gemini 已在后台/系统托盘驻留：请右键系统托盘彻底退出 Gemini 后重新打开。"
                Add-Verdict "补丁未被进程加载：请从系统托盘彻底退出 Gemini（含 Alt+Space 助手）后重新打开。"
            } elseif ($state.HostInjected -gt 0) {
                if ($filesMissing) {
                    Add-Finding -Level "Warn" -Code "DllLoadedFromDeletedFile" `
                        -Message ("补丁已被 {0} 个 Gemini 进程加载，但磁盘安装目录内已找不到 version.dll。" -f $state.HostInjected) `
                        -Hint "典型场景：后台自动更新删掉了磁盘补丁，下次重启将失效。请立即运行 gemini-doctor.ps1 -Action Repair 或通过「Gemini (代理)」启动恢复。"
                    Add-Verdict "补丁文件已被自动更新清理：请运行 gemini-doctor.ps1 -Action Repair 补回文件。"
                } else {
                    Add-Finding -Level "Pass" -Code "DllLoaded" `
                        -Message ("补丁已被 {0} 个 Gemini 进程加载（托盘助手进程: {1} 个）。" -f $state.HostInjected, $state.TrayRunning)
                }
            } elseif ($state.HostRunning -eq 0 -and $state.TrayRunning -gt 0) {
                Add-Finding -Level "Info" -Code "TrayOnlyRunning" `
                    -Message ("当前仅有 {0} 个托盘助手进程 (GeminiAppLauncher) 驻留，主窗口尚未打开。" -f $state.TrayRunning) `
                    -Hint "按 Alt+Space 或通过「Gemini (代理)」打开主窗口后再体检可验证主进程加载情况。"
            }

            if (-not $state.EnumerateOk) {
                Add-Finding -Level "Info" -Code "ModuleEnumPartial" `
                    -Message "部分进程的模块列表无法枚举，运行状态判断可能不完整。" `
                    -Hint "以管理员身份重新运行可获得完整模块列表。"
            }
        }

        [void](Test-ProxyLogs $dir)
        [void](Test-GeminiAppLogs)

        if ([string]::IsNullOrWhiteSpace($srcDir) -and (Get-CodeCount "PatchMissing" -Level "Fail") -gt 0) {
            Add-Finding -Level "Warn" -Code "NoLocalSourceCopy" `
                -Message "安装目录内补丁缺失，且未找到可用的发布包母本。" `
                -Hint "下载 *-ide-win-x64.zip 解压到安装目录之外保存，再运行 gemini-doctor.ps1 -Action Repair。"
            Add-Verdict "本机未找到母本副本：把发布包解压到独立目录保存，便于自动更新后一键恢复。"
        }

        if ((Get-LevelCount "Fail") -gt 0) {
            $script:WorstExitCode = [Math]::Max($script:WorstExitCode, 1)
        }
        Complete-TargetReport -BaseDir $dir -SrcDir $srcDir
    }
}

function Invoke-RepairAction {
    $dirs = Resolve-TargetDirs
    if ($dirs.Count -eq 0) {
        $script:WorstExitCode = 3
        Complete-TargetReport -BaseDir "" -SrcDir ""
        return
    }

    foreach ($dir in $dirs) {
        $srcDir = Find-GeminiSourceDir -KnownInstallDir $dir
        $script:Findings = New-Object System.Collections.ArrayList
        $script:Verdicts = New-Object System.Collections.ArrayList

        Write-Section "目标: $dir"
        $ok = $false
        if ($Action -eq "Setup") {
            $ok = Invoke-Setup -BaseDir $dir -SrcDir $srcDir
        } else {
            $ok = Invoke-Repair -BaseDir $dir -SrcDir $srcDir
        }

        Write-Section "修复后复检"
        [void](Test-GeminiPatchFiles -BaseDir $dir -SrcDir $srcDir)
        [void](Test-GeminiConfigContent -BaseDir $dir)

        if ($ok -and -not [string]::IsNullOrWhiteSpace($srcDir)) {
            Save-GeminiDoctorSource -BaseDir $dir -SrcDir $srcDir
        }

        if (-not $ok) {
            Write-Section "结论"
            Write-Host "  未能自动完成，请按上面各条目的建议逐项处理。" -ForegroundColor Red
            $script:WorstExitCode = [Math]::Max($script:WorstExitCode, 2)
        } elseif ((Get-LevelCount "Fail") -gt 0) {
            $script:WorstExitCode = [Math]::Max($script:WorstExitCode, 1)
        }
        Complete-TargetReport -BaseDir $dir -SrcDir $srcDir
    }
}

if (-not $NoRun) {
    if (-not $Json) {
        Write-Host "Gemini-Proxy 体检 / 一键部署 (Google Gemini Desktop)" -ForegroundColor White
        Write-Host ("模式: {0}    时间: {1}" -f $Action, (Get-Date -Format "yyyy-MM-dd HH:mm:ss")) -ForegroundColor DarkGray
    }

    if ($Action -eq "Diagnose") {
        Invoke-Diagnose
    } else {
        Invoke-RepairAction
    }

    if ($Json) {
        $payload = [pscustomobject]@{
            action    = $Action
            generated = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            results   = @($script:Results)
            exit_code = $script:WorstExitCode
        }
        Write-Output ($payload | ConvertTo-Json -Depth 10)
    }
    exit $script:WorstExitCode
}
