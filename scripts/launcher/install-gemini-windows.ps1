# ============================================================================
# Gemini-Proxy 智能安装与管理向导 (Smart Setup Wizard for Google Gemini Desktop)
# ============================================================================
# 支持平台: Windows 10 / 11 (x64 / x86)
# 国际化语言: 中文 (Simplified Chinese) / English / Русский (Russian)
# 适用目标: Google 官方 Gemini Windows 桌面端 (Gemini.exe / GeminiAppLauncher.exe)
# ============================================================================

[CmdletBinding()]
param(
    [ValidateSet("Interactive", "All", "Desktop", "StartMenu", "Taskbar", "SyncOnly", "Diagnostics", "Uninstall")]
    [string]$Mode = "Interactive",
    [string]$AppDir = "",
    [string]$Lang = "",
    [switch]$NoPause,
    [switch]$LibraryOnly
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = $ScriptDir
if ((Split-Path -Leaf $ScriptDir) -match '^(launcher|scripts)$') {
    $Parent = Split-Path -Parent $ScriptDir
    if ((Test-Path (Join-Path $Parent "ide")) -or (Test-Path (Join-Path $Parent "gemini")) -or `
        (Test-Path (Join-Path $Parent "cli")) -or (Test-Path (Join-Path $Parent "Patch")) -or `
        (Test-Path (Join-Path $Parent "build.ps1")) -or (Test-Path (Join-Path $Parent "使用说明.md")) -or `
        (Test-Path (Join-Path $Parent "gemini-setup.bat")) -or (Test-Path (Join-Path $Parent "setup.bat"))) {
        $RootDir = $Parent
    } elseif ((Split-Path -Leaf $Parent) -eq "scripts") {
        $GrandParent = Split-Path -Parent $Parent
        if ($GrandParent -and (Test-Path (Join-Path $GrandParent "build.ps1"))) {
            $RootDir = $GrandParent
        }
    }
}

$LauncherDir = if (Test-Path (Join-Path $RootDir "launcher")) { Join-Path $RootDir "launcher" } else { $ScriptDir }
if (-not (Test-Path $LauncherDir)) {
    New-Item -ItemType Directory -Path $LauncherDir -Force | Out-Null
}

$LauncherExe = Join-Path $LauncherDir "GeminiLauncher.exe"
$GeminiPathFile = Join-Path $RootDir "gemini_path.txt"
$LangPrefFile = Join-Path $LauncherDir "lang.pref"
$Script:CommonProxyPorts = @(7890, 7897, 7891, 10808, 10809, 1080, 8118)

# ============================================================================
# 国际化多语言字符串字典 (i18n String Tables: zh, en, ru)
# ============================================================================
$M = @{
    "zh" = @{
        TitleGemini                = "Gemini-Proxy 桌面端启动守护与快捷方式向导"
        TitleDiag                  = "Gemini-Proxy 环境与代理状态自检"
        ModeGemini                 = "[模式: Google Gemini Windows 桌面端]"
        BoundTarget                = "当前绑定 Gemini 目录: "
        PatchSource                = "当前补丁源目录:       "
        OptAll                     = "[1] 🚀 一键全套配置（推荐：桌面快捷方式 + 开始菜单 + 任务栏引导 + 自动防更新覆盖）"
        OptDesktop                 = "[2] 🖥️ 仅创建【桌面快捷方式】(Desktop)"
        OptStartMenu               = "[3] 📂 仅添加到【开始菜单】(Start Menu)"
        OptTaskbar                 = "[4] 📌 固定到【任务栏】(Taskbar)"
        OptSync                    = "[5] 🔄 立即重新同步补丁文件到 Gemini 目录"
        OptDiag                    = "[6] 🔍 运行 Gemini 专属体检诊断 (gemini-doctor)"
        OptUninstall               = "[7] 🗑️ 卸载代理快捷方式并还原 Gemini 官方纯净状态"
        OptUpdate                  = "[8] 🌐 一键在线检查并更新补丁至最新官方 Release"
        OptPort                    = "[P] ⚙️ 查看或修改本地代理端口与协议 (当前: {0}://{1}:{2})"
        OptBind                    = "[B] 📁 手动重新指定 Gemini.exe 安装目录"
        OptLang                    = "[L] 🌐 切换语言 / Switch Language / Сменить язык (当前: 中文)"
        OptExit                    = "[0] 退出向导"
        PromptChoice               = "请输入数字或字母选项 [默认 1]: "
        InvalidChoice              = "无效选项，请重新输入。"
        PressEnterReturn           = "按回车键返回主菜单..."
        PressEnterClose            = "按回车键关闭窗口..."
        DoneAll                    = "🎉 Gemini 代理全套配置完成！已创建独立防覆盖入口「Gemini (代理)」。"
        DoneHint                   = "以后请通过「Gemini (代理)」启动；即使客户端自动更新清空了补丁，启动器也会在几毫秒内自动恢复！"
        TrayRestartNotice          = "💡 检测到后台正在运行 Gemini / GeminiAppLauncher（托盘 Alt+Space 助手）：请右键系统托盘退出 Gemini 后，再从「Gemini (代理)」重新打开以使代理生效。"
        TaskbarNotice              = "💡 提示：因 Windows 11 策略限制，您可在桌面右键「Gemini (代理)」图标 -> 选择「固定到任务栏」完成固定（原生无黑框 EXE，图标不分裂）。"
        UpdateNotice               = "💡 注意：官方客户端更新并自动重启时若未加载代理，完全退出（含系统托盘）后从「Gemini (代理)」重开即可自动恢复！"
        SelectGeminiTitle          = "请选择 Google Gemini 桌面端主程序 Gemini.exe 所在位置（仅首次需要）"
        NoGeminiWarn               = "未在默认路径或注册表中检测到 Gemini.exe，请在弹出窗口中手动选择..."
        ErrSelectedAntigravity     = "⚠️ 您选择的是 Antigravity 程序 ({0})，当前向导专用于 Google Gemini 桌面端 (Gemini.exe)。`n若需配置 Antigravity，请运行同目录的 setup.bat。"
        ErrNoTargetDir             = "未绑定有效的 Gemini.exe 程序目录，请先安装 Google Gemini 桌面端或手动指定路径。"
        ErrSyncFailed              = "补丁文件同步失败，请检查上方错误信息、文件占用或目录权限。"
        ErrArchMismatch            = "架构不匹配：Gemini 主程序为 {0}，而当前补丁 version.dll 为 {1}！已阻止复制以免损坏启动。"
        ErrArm64Hint               = "💡 检测到 ARM64 原生版 Gemini.exe：x64/x86 DLL 无法注入 ARM64 进程，建议改装 x64 版客户端或开启代理软件 TUN 模式。"
        TargetUnbound              = "[未检测到 Gemini.exe，待绑定]"
        NoPatchWarn                = "未检测到包含 version.dll 的补丁源目录，请确保已完整解压桌面版 Release 压缩包 (ide-win-x64.zip)。"
        NoPatchCliOnlyWarn         = "⚠️ 当前目录仅包含 CLI 命令行补丁 (dbghelp.dll)，缺少桌面端所需的 version.dll！请下载 *-ide-win-x64.zip 发布包。"
        SourceInsideTargetWarn     = "补丁源目录不能位于 Gemini 安装目录内部，否则客户端自动更新时会连同补丁母本一起清空！请解压到独立目录。"
        AskCloseRunning            = "检测到 Gemini / 托盘助手正在运行并占用了文件，是否立即关闭相关进程后重试？[Y/n]: "
        ClosedRunning              = "已关闭运行中的 Gemini 相关进程。"
        AutoPortAdjusted           = "自动探测到本机代理 {0}://127.0.0.1:{1}，已写入 Gemini 配置。"
        LangMenuTitle              = "请选择界面语言 / Select Language / Выберите язык:"
        LangOptionZh               = "1. 简体中文 (Simplified Chinese)"
        LangOptionEn               = "2. English (英语)"
        LangOptionRu               = "3. Русский (Russian/俄语)"
        PortCurrentFile            = "当前配置文件: "
        PortCurrentVal             = "当前代理设置: "
        PortDetectedListening      = "探测到本机正在监听的常用代理端口: {0}"
        PortInputPrompt            = "请输入新的代理端口号 (直接按回车保持不变): "
        PortProtocolDetected       = "已自动识别端口 {0} 协议为 {1} 并同步更新 proxy.type。"
        PortSuccess                = "已成功更新代理设置为 {0}://127.0.0.1:{1}！已同步至本地补丁库与 Gemini 目录。"
        PortErr                    = "读取或修改 config.json 失败: "
        UninstallSuccess           = "已成功清理 Gemini 代理快捷方式并还原官方纯净状态！"
        ShortcutName               = "Gemini (代理).lnk"
        ShortcutDescription        = "Google Gemini (含代理自动恢复启动器)"
        MigratingLegacyShortcut    = "检测到旧版或其它语言的 Gemini 代理快捷方式，正在迁移..."
        PreservingOfficialShortcut = "已保留官方原生快捷方式不动，并创建独立代理入口: {0}"
        InheritedShortcutArguments = "已继承快捷方式启动参数: {0}"
        RemovingProxyShortcuts     = "正在清理 Gemini 代理快捷方式（不影响官方原生快捷方式）..."
    }
    "en" = @{
        TitleGemini                = "Gemini-Proxy Desktop Launcher Guard & Shortcut Wizard"
        TitleDiag                  = "Gemini-Proxy Environment & Proxy Diagnostics"
        ModeGemini                 = "[Mode: Google Gemini Desktop for Windows]"
        BoundTarget                = "Bound Gemini Directory: "
        PatchSource                = "Patch Source Directory: "
        OptAll                     = "[1] 🚀 One-Click Full Setup (Recommended: Desktop + Start Menu + Taskbar + Auto-Healing)"
        OptDesktop                 = "[2] 🖥️ Create [Desktop Shortcut] only"
        OptStartMenu               = "[3] 📂 Add to [Start Menu] only"
        OptTaskbar                 = "[4] 📌 Pin to [Taskbar]"
        OptSync                    = "[5] 🔄 Sync Patch files to Gemini directory immediately"
        OptDiag                    = "[6] 🔍 Run Gemini Doctor Diagnostics (gemini-doctor)"
        OptUninstall               = "[7] 🗑️ Uninstall proxy shortcuts and restore clean official Gemini state"
        OptUpdate                  = "[8] 🌐 Check & Update Patch to latest official Release online"
        OptPort                    = "[P] ⚙️ View or Modify local proxy port & protocol (Current: {0}://{1}:{2})"
        OptBind                    = "[B] 📁 Manually re-select Gemini.exe installation directory"
        OptLang                    = "[L] 🌐 Switch Language / 切换语言 / Сменить язык (Current: English)"
        OptExit                    = "[0] Exit"
        PromptChoice               = "Enter an option [Default 1]: "
        InvalidChoice              = "Invalid option, please try again."
        PressEnterReturn           = "Press Enter to return to main menu..."
        PressEnterClose            = "Press Enter to close window..."
        DoneAll                    = "🎉 Gemini setup completed! Dedicated anti-wipe entry 'Gemini (Proxy)' created."
        DoneHint                   = "Please launch via 'Gemini (Proxy)' from now on. Even if updates wipe proxy files, it auto-restores in milliseconds!"
        TrayRestartNotice          = "💡 Gemini / GeminiAppLauncher (Alt+Space tray helper) is running in the background: please quit Gemini from the System Tray and relaunch via 'Gemini (Proxy)'."
        TaskbarNotice              = "💡 Note: Right-click 'Gemini (Proxy)' on Desktop -> select [Pin to taskbar] for clean native pinning."
        UpdateNotice               = "💡 Note: After an official auto-update restart, quit Gemini completely (including system tray) and relaunch via 'Gemini (Proxy)'!"
        SelectGeminiTitle          = "Please select the Google Gemini Desktop Gemini.exe location (First time only)"
        NoGeminiWarn               = "Gemini.exe was not detected in default paths or registry. Please select manually..."
        ErrSelectedAntigravity     = "⚠️ You selected an Antigravity executable ({0}), while this wizard is dedicated to Google Gemini Desktop (Gemini.exe).`nTo configure Antigravity, please run setup.bat instead."
        ErrNoTargetDir             = "No valid Gemini.exe directory bound. Please install Google Gemini Desktop or select its path."
        ErrSyncFailed              = "Patch sync failed. Please check error details above, running processes, or folder permissions."
        ErrArchMismatch            = "Architecture mismatch: Gemini executable is {0}, whereas patch version.dll is {1}! Copy aborted to prevent launch failure."
        ErrArm64Hint               = "💡 Native ARM64 Gemini.exe detected: x64/x86 DLLs cannot load into ARM64 processes. Use the x64 Gemini build or TUN mode in your proxy client."
        TargetUnbound              = "[Gemini.exe not detected / Unbound]"
        NoPatchWarn                = "No patch directory containing version.dll detected. Please extract the full desktop Release zip (*-ide-win-x64.zip)."
        NoPatchCliOnlyWarn         = "⚠️ Only CLI patch (dbghelp.dll) found here; desktop version.dll is missing! Please download *-ide-win-x64.zip."
        SourceInsideTargetWarn     = "Patch source directory must NOT be inside the Gemini installation folder, or auto-updates will wipe it! Extract to a separate folder."
        AskCloseRunning            = "Gemini / Tray helper is running and locking files. Close running Gemini processes now and retry? [Y/n]: "
        ClosedRunning              = "Closed running Gemini processes."
        AutoPortAdjusted           = "Auto-detected local proxy {0}://127.0.0.1:{1} and updated Gemini config."
        LangMenuTitle              = "Select Language / 请选择界面语言 / Выберите язык:"
        LangOptionZh               = "1. 简体中文 (Simplified Chinese)"
        LangOptionEn               = "2. English (英语)"
        LangOptionRu               = "3. Русский (Russian/俄语)"
        PortCurrentFile            = "Current config file: "
        PortCurrentVal             = "Current proxy setting: "
        PortDetectedListening      = "Detected active local proxy ports: {0}"
        PortInputPrompt            = "Enter new proxy port (Press Enter to keep current): "
        PortProtocolDetected       = "Auto-detected protocol '{1}' on port {0} and updated proxy.type."
        PortSuccess                = "Successfully updated proxy to {0}://127.0.0.1:{1}! Synced to patch source and Gemini directory."
        PortErr                    = "Failed to read or modify config.json: "
        UninstallSuccess           = "Successfully uninstalled Gemini proxy shortcuts and restored clean official state!"
        ShortcutName               = "Gemini (Proxy).lnk"
        ShortcutDescription        = "Google Gemini (with proxy auto-healing launcher)"
        MigratingLegacyShortcut    = "Detected legacy/other-language Gemini proxy shortcut, migrating..."
        PreservingOfficialShortcut = "Preserved official native shortcut intact, created dedicated proxy entry: {0}"
        InheritedShortcutArguments = "Inherited shortcut launch arguments: {0}"
        RemovingProxyShortcuts     = "Cleaning up Gemini proxy shortcuts (official shortcuts are unaffected)..."
    }
    "ru" = @{
        TitleGemini                = "Мастер настройки и защиты Gemini-Proxy (Desktop)"
        TitleDiag                  = "Диагностика окружения и прокси Gemini-Proxy"
        ModeGemini                 = "[Режим: Google Gemini Desktop для Windows]"
        BoundTarget                = "Директория Gemini:  "
        PatchSource                = "Источник патча:     "
        OptAll                     = "[1] 🚀 Полная установка (Рекомендуется: Рабочий стол + Пуск + Панель задач + Автозащита)"
        OptDesktop                 = "[2] 🖥️ Создать только [Ярлык на рабочем столе]"
        OptStartMenu               = "[3] 📂 Добавить только в [Меню Пуск]"
        OptTaskbar                 = "[4] 📌 Закрепить на [Панели задач]"
        OptSync                    = "[5] 🔄 Немедленно синхронизировать патч в директорию Gemini"
        OptDiag                    = "[6] 🔍 Запустить диагностику Gemini (gemini-doctor)"
        OptUninstall               = "[7] 🗑️ Удалить прокси-ярлыки и восстановить чистый Gemini"
        OptUpdate                  = "[8] 🌐 Проверить и обновить патч до последнего релиза онлайн"
        OptPort                    = "[P] ⚙️ Просмотр и изменение порта/протокола прокси (Текущий: {0}://{1}:{2})"
        OptBind                    = "[B] 📁 Вручную указать папку установки Gemini.exe"
        OptLang                    = "[L] 🌐 Сменить язык / Switch Language / 切换语言 (Текущий: Русский)"
        OptExit                    = "[0] Выход"
        PromptChoice               = "Введите опцию [По умолчанию 1]: "
        InvalidChoice              = "Неверный выбор, попробуйте снова."
        PressEnterReturn           = "Нажмите Enter для возврата в главное меню..."
        PressEnterClose            = "Нажмите Enter для закрытия окна..."
        DoneAll                    = "🎉 Настройка Gemini завершена! Создан защищенный ярлык «Gemini (Прокси)»."
        DoneHint                   = "Запускайте программу через «Gemini (Прокси)». Даже после автообновления лаунчер восстановит прокси за миллисекунды!"
        TrayRestartNotice          = "💡 Обнаружен запущенный Gemini / GeminiAppLauncher в трее (Alt+Space): полностью закройте Gemini из системного трея и запустите через «Gemini (Прокси)»."
        TaskbarNotice              = "💡 Совет: Нажмите правой кнопкой на ярлык «Gemini (Прокси)» на Рабочем столе -> [Закрепить на панели задач]."
        UpdateNotice               = "💡 Внимание: После автоперезапуска при обновлении закройте Gemini из трея и откройте снова через «Gemini (Прокси)»!"
        SelectGeminiTitle          = "Укажите расположение Gemini.exe (Только в первый раз)"
        NoGeminiWarn               = "Gemini.exe не найден в стандартных папках. Выберите вручную..."
        ErrSelectedAntigravity     = "⚠️ Вы выбрали исполняемый файл Antigravity ({0}), а этот мастер предназначен для Google Gemini Desktop (Gemini.exe).`nДля настройки Antigravity запустите setup.bat."
        ErrNoTargetDir             = "Папка Gemini.exe не задана. Установите Google Gemini Desktop или укажите путь вручную."
        ErrSyncFailed              = "Ошибка синхронизации файлов патча. Проверьте права доступа или запущенные процессы."
        ErrArchMismatch            = "Несовпадение архитектур: Gemini — {0}, а version.dll — {1}! Копирование отменено."
        ErrArm64Hint               = "💡 Обнаружена ARM64-версия Gemini.exe: x64/x86 DLL не загружаются в ARM64. Используйте x64-версию клиента или TUN-режим."
        TargetUnbound              = "[Gemini.exe не обнаружен / Не привязано]"
        NoPatchWarn                = "Папка патча с version.dll не найдена. Распакуйте полный архив (*-ide-win-x64.zip)."
        NoPatchCliOnlyWarn         = "⚠️ Найден только CLI-патч (dbghelp.dll), отсутствует version.dll! Скачайте архив *-ide-win-x64.zip."
        SourceInsideTargetWarn     = "Папка патча не должна находиться внутри директории Gemini, иначе автообновление удалит ее!"
        AskCloseRunning            = "Процессы Gemini запущены и блокируют файлы. Закрыть их сейчас и повторить? [Y/n]: "
        ClosedRunning              = "Запущенные процессы Gemini закрыты."
        AutoPortAdjusted           = "Автоматически обнаружен локальный прокси {0}://127.0.0.1:{1}, сохранено в настройки."
        LangMenuTitle              = "Выберите язык / Select Language / 请选择界面语言:"
        LangOptionZh               = "1. 简体中文 (Simplified Chinese)"
        LangOptionEn               = "2. English (英语)"
        LangOptionRu               = "3. Русский (Russian/俄语)"
        PortCurrentFile            = "Текущий файл конфигурации: "
        PortCurrentVal             = "Текущие настройки прокси: "
        PortDetectedListening      = "Активные локальные порты прокси: {0}"
        PortInputPrompt            = "Введите новый порт прокси (Enter чтобы оставить прежний): "
        PortProtocolDetected       = "Определен протокол '{1}' на порту {0}, обновлено поле proxy.type."
        PortSuccess                = "Настройки прокси обновлены: {0}://127.0.0.1:{1}! Синхронизировано с папкой Gemini."
        PortErr                    = "Ошибка чтения или изменения config.json: "
        UninstallSuccess           = "Прокси-ярлыки Gemini удалены, чистое состояние восстановлено!"
        ShortcutName               = "Gemini (Прокси).lnk"
        ShortcutDescription        = "Google Gemini (с автовосстановлением прокси)"
        MigratingLegacyShortcut    = "Обнаружен старый прокси-ярлык Gemini, выполняется перенос..."
        PreservingOfficialShortcut = "Официальный ярлык сохранен, создан отдельный вход для прокси: {0}"
        InheritedShortcutArguments = "Унаследованы параметры запуска ярлыка: {0}"
        RemovingProxyShortcuts     = "Удаление прокси-ярлыков Gemini (официальные ярлыки не затрагиваются)..."
    }
}

# ============================================================================
# 语言探测与基础输出工具
# ============================================================================
function Get-InitialLanguage {
    if (-not [string]::IsNullOrWhiteSpace($Lang) -and $M.ContainsKey($Lang.ToLower())) {
        return $Lang.ToLower()
    }
    if (Test-Path -LiteralPath $LangPrefFile) {
        $saved = (Get-Content -LiteralPath $LangPrefFile -Raw -Encoding UTF8).Trim().ToLower()
        if ($M.ContainsKey($saved)) { return $saved }
    }
    $uiCulture = [System.Globalization.CultureInfo]::InstalledUICulture.Name.ToLower()
    if ($uiCulture -like "zh*") { return "zh" }
    if ($uiCulture -like "ru*") { return "ru" }
    return "en"
}

$CurrentLang = Get-InitialLanguage

function T([string]$Key) {
    if ($M[$CurrentLang].ContainsKey($Key)) {
        return $M[$CurrentLang][$Key]
    }
    return $M["en"][$Key]
}

function Write-Title([string]$Text) {
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor Cyan
}

function Write-Info([string]$Text) { Write-Host "[*] $Text" -ForegroundColor Yellow }
function Write-Ok([string]$Text)   { Write-Host "[✓] $Text" -ForegroundColor Green }
function Write-Warn([string]$Text) { Write-Host "[!] $Text" -ForegroundColor Magenta }
function Write-Err([string]$Text)  { Write-Host "[✗] $Text" -ForegroundColor Red }

# Gemini 桌面端主程序与关联进程名
$Script:GeminiExeNames = @("Gemini.exe", "Google Gemini.exe")
$Script:GeminiProcessNames = @("Gemini", "Google Gemini", "GeminiAppLauncher")
$Script:AntigravityExeNames = @("Antigravity.exe", "Antigravity IDE.exe", "agy.exe")

# 全局已知 Gemini 快捷方式候选名（涵盖三语代理入口与官方同名快捷方式）
$Global:AllKnownGeminiShortcutNames = @(
    "Gemini (代理).lnk",
    "Gemini (Proxy).lnk",
    "Gemini (Прокси).lnk",
    "Gemini.lnk",
    "Google Gemini.lnk"
)

function Get-NormalizedPath([AllowNull()][string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return "" }
    try {
        return [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    } catch {
        return $Path.TrimEnd('\', '/')
    }
}

function Test-PathInside([AllowNull()][string]$Child, [AllowNull()][string]$Parent) {
    $c = Get-NormalizedPath $Child
    $p = Get-NormalizedPath $Parent
    if ([string]::IsNullOrWhiteSpace($c) -or [string]::IsNullOrWhiteSpace($p)) { return $false }
    return $c.Equals($p, [System.StringComparison]::OrdinalIgnoreCase) -or
           $c.StartsWith("$p\", [System.StringComparison]::OrdinalIgnoreCase) -or
           $c.StartsWith("$p/", [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-PeArch([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return "" }
    $stream = $null
    try {
        $stream = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        $reader = New-Object System.IO.BinaryReader($stream)
        $stream = $null
        try {
            if ($reader.ReadInt16() -ne 0x5A4D) { return "NonPE" }
            $reader.BaseStream.Position = 0x3C
            $peOffset = $reader.ReadInt32()
            if ($peOffset -le 0 -or ($peOffset + 6) -gt $reader.BaseStream.Length) { return "NonPE" }
            $reader.BaseStream.Position = $peOffset
            if ($reader.ReadInt32() -ne 0x00004550) { return "NonPE" }
            $machine = $reader.ReadUInt16()
            switch ($machine) {
                0x014c { return "x86" }
                0x8664 { return "x64" }
                0xAA64 { return "ARM64" }
                default { return ("0x{0:X4}" -f $machine) }
            }
        } finally { $reader.Dispose() }
    } catch {
        return ""
    } finally {
        if ($stream) { $stream.Dispose() }
    }
}

function Test-TcpPort([string]$HostName = "127.0.0.1", [int]$Port = 0, [int]$TimeoutMs = 900) {
    if ($Port -le 0) { return $false }
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.ConnectAsync($HostName, $Port)
        if (-not $async.Wait($TimeoutMs)) { return $false }
        return $client.Connected
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Test-ProxyProtocol([string]$HostName = "127.0.0.1", [int]$Port = 0, [int]$TimeoutMs = 1500) {
    if ($Port -le 0) { return "" }
    $exchange = {
        param([byte[]]$Req)
        $c = New-Object System.Net.Sockets.TcpClient
        try {
            $a = $c.ConnectAsync($HostName, $Port)
            if (-not $a.Wait($TimeoutMs) -or -not $c.Connected) { return $null }
            $s = $c.GetStream()
            $s.ReadTimeout = $TimeoutMs
            $s.WriteTimeout = $TimeoutMs
            $s.Write($Req, 0, $Req.Length)
            $buf = New-Object byte[] 16
            $n = $s.Read($buf, 0, $buf.Length)
            if ($n -le 0) { return $null }
            return , ([byte[]]($buf[0..($n - 1)]))
        } catch {
            return $null
        } finally {
            $c.Close()
        }
    }
    $reply = & $exchange ([byte[]](5, 1, 0))
    if ($reply -and $reply[0] -eq 5) { return "socks5" }
    $connect = [System.Text.Encoding]::ASCII.GetBytes("CONNECT 127.0.0.1:9 HTTP/1.1`r`nHost: 127.0.0.1:9`r`n`r`n")
    $reply = & $exchange $connect
    if ($reply -and $reply.Length -ge 5 -and [System.Text.Encoding]::ASCII.GetString($reply, 0, 5) -eq "HTTP/") { return "http" }
    return ""
}

# ============================================================================
# Gemini 目录与补丁源探测逻辑
# ============================================================================
function Get-GeminiExePath([string]$Dir) {
    if ([string]::IsNullOrWhiteSpace($Dir) -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return "" }
    foreach ($name in $Script:GeminiExeNames) {
        $p = Join-Path $Dir $name
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    return ""
}

# 解析根目录或其常见版本子目录（Application / current / app-x.y.z），返回实际含 Gemini.exe 的目录
function Resolve-GeminiAppDir([AllowNull()][string]$BaseDir) {
    if ([string]::IsNullOrWhiteSpace($BaseDir)) { return "" }
    $clean = $BaseDir.Trim().Trim('"').TrimEnd('\', '/')
    if ([string]::IsNullOrWhiteSpace($clean) -or -not (Test-Path -LiteralPath $clean -PathType Container)) { return "" }
    if (Get-GeminiExePath $clean) { return (Get-NormalizedPath $clean) }

    foreach ($subName in @("Application", "current")) {
        $sub = Join-Path $clean $subName
        if (Get-GeminiExePath $sub) { return (Get-NormalizedPath $sub) }
    }

    $subDirs = @(Get-ChildItem -LiteralPath $clean -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending)
    foreach ($d in $subDirs) {
        if (Get-GeminiExePath $d.FullName) {
            return (Get-NormalizedPath $d.FullName)
        }
    }
    return ""
}

function Extract-DirFromIconValue([AllowNull()][string]$IconVal) {
    if ([string]::IsNullOrWhiteSpace($IconVal)) { return "" }
    $s = $IconVal.Trim()
    $commaIdx = $s.LastIndexOf(',')
    if ($commaIdx -gt 0) { $s = $s.Substring(0, $commaIdx) }
    $s = $s.Trim().Trim('"')
    if ($s -match '\.exe$' -and (Test-Path -LiteralPath $s -PathType Leaf)) {
        return (Split-Path -Parent $s)
    }
    return ""
}

# 读取快捷方式的目标与启动参数；文件不存在或读取失败时返回 $null
function Read-ShortcutInfo([string]$LnkPath) {
    if ([string]::IsNullOrWhiteSpace($LnkPath) -or -not (Test-Path -LiteralPath $LnkPath -PathType Leaf)) { return $null }
    try {
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($LnkPath)
        $info = @{ TargetPath = [string]$sc.TargetPath; Arguments = [string]$sc.Arguments }
        [System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc) | Out-Null
        [System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) | Out-Null
        return $info
    } catch {
        return $null
    }
}

# 校验快捷方式所有权：仅当目标指向 GeminiLauncher.exe 时才视为本向导管理的快捷方式
function Test-IsGeminiLauncherShortcut([string]$LnkPath, [string]$ExpectedLauncherPath) {
    $info = Read-ShortcutInfo $LnkPath
    if (-not $info -or [string]::IsNullOrWhiteSpace($info.TargetPath)) { return $false }
    if ($info.TargetPath -like "*GeminiLauncher.exe*") { return $true }
    if ($ExpectedLauncherPath -and ($info.TargetPath -eq $ExpectedLauncherPath)) { return $true }
    return $false
}

function Find-GeminiDir([bool]$AllowDialog = $false) {
    if (-not [string]::IsNullOrWhiteSpace($AppDir)) {
        $fromArg = Resolve-GeminiAppDir $AppDir
        if ($fromArg) { return $fromArg }
    }

    if (Test-Path -LiteralPath $GeminiPathFile -PathType Leaf) {
        $savedPath = (Get-Content -LiteralPath $GeminiPathFile -Raw -Encoding UTF8).Trim()
        if (-not [string]::IsNullOrWhiteSpace($savedPath)) {
            $resolvedSaved = Resolve-GeminiAppDir $savedPath
            if ($resolvedSaved) { return $resolvedSaved }
            # 若原路径为升级后被替换的 app-x.y.z 子目录，尝试从父目录追踪新版本
            $parentSaved = Split-Path -Parent $savedPath
            $resolvedParent = Resolve-GeminiAppDir $parentSaved
            if ($resolvedParent) { return $resolvedParent }
        }
    }

    # 优先检查当前正在运行的 Gemini / GeminiAppLauncher 进程
    foreach ($procName in $Script:GeminiProcessNames) {
        foreach ($proc in (Get-Process -Name $procName -ErrorAction SilentlyContinue)) {
            try {
                if ($proc.Path) {
                    $pDir = Split-Path -Parent $proc.Path
                    $resolvedProc = Resolve-GeminiAppDir $pDir
                    if ($resolvedProc) { return $resolvedProc }
                    $resolvedProcParent = Resolve-GeminiAppDir (Split-Path -Parent $pDir)
                    if ($resolvedProcParent) { return $resolvedProcParent }
                }
            } catch { }
        }
    }

    # 常见 Google Update / Omaha / Electron / Squirrel 安装路径
    $candidates = @(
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
        $candidates += @(
            (Join-Path ${env:ProgramFiles(x86)} "Google\Gemini\Application"),
            (Join-Path ${env:ProgramFiles(x86)} "Google\Gemini"),
            (Join-Path ${env:ProgramFiles(x86)} "Gemini")
        )
    }
    foreach ($dir in $candidates) {
        $resolved = Resolve-GeminiAppDir $dir
        if ($resolved) { return $resolved }
    }

    # 从开始菜单官方快捷方式反推安装目录（Google 官方安装器默认写入开始菜单 Gemini.lnk）
    $startMenuDirs = @(
        [Environment]::GetFolderPath("Programs"),
        [Environment]::GetFolderPath("CommonPrograms"),
        [Environment]::GetFolderPath("Desktop")
    )
    foreach ($smDir in $startMenuDirs) {
        if ([string]::IsNullOrWhiteSpace($smDir) -or -not (Test-Path -LiteralPath $smDir)) { continue }
        foreach ($lnkName in @("Gemini.lnk", "Google Gemini.lnk")) {
            $lnkPath = Join-Path $smDir $lnkName
            if (-not (Test-Path -LiteralPath $lnkPath -PathType Leaf)) { continue }
            if (Test-IsGeminiLauncherShortcut -LnkPath $lnkPath -ExpectedLauncherPath $LauncherExe) { continue }
            $info = Read-ShortcutInfo $lnkPath
            if ($info -and -not [string]::IsNullOrWhiteSpace($info.TargetPath) -and (Test-Path -LiteralPath $info.TargetPath -PathType Leaf)) {
                $lnkTargetDir = Split-Path -Parent $info.TargetPath
                $resolvedLnk = Resolve-GeminiAppDir $lnkTargetDir
                if ($resolvedLnk) { return $resolvedLnk }
            }
        }
    }

    # 从注册表 Uninstall 项探测（同时支持 InstallLocation 与 DisplayIcon）
    $regRoots = @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($rootKey in $regRoots) {
        $items = @(Get-ItemProperty -Path $rootKey -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -match '(?i)gemini' -and $_.DisplayName -notmatch '(?i)antigravity' })
        foreach ($item in $items) {
            if ($item.InstallLocation) {
                $resolvedLoc = Resolve-GeminiAppDir ([string]$item.InstallLocation)
                if ($resolvedLoc) { return $resolvedLoc }
            }
            if ($item.DisplayIcon) {
                $iconDir = Extract-DirFromIconValue ([string]$item.DisplayIcon)
                $resolvedIcon = Resolve-GeminiAppDir $iconDir
                if ($resolvedIcon) { return $resolvedIcon }
            }
        }
    }

    if ($AllowDialog) {
        Write-Warn (T "NoGeminiWarn")
        Add-Type -AssemblyName System.Windows.Forms
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = "Google Gemini (Gemini.exe)|Gemini.exe;Google Gemini.exe|All Exe (*.exe)|*.exe"
        $dlg.Title = T "SelectGeminiTitle"
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $selectedFile = [System.IO.Path]::GetFileName($dlg.FileName)
            if ($Script:AntigravityExeNames -contains $selectedFile) {
                $msg = [string]::Format((T "ErrSelectedAntigravity"), $selectedFile)
                Write-Host ""
                Write-Err $msg
                [System.Windows.Forms.MessageBox]::Show(
                    $msg,
                    (T "TitleGemini"),
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                ) | Out-Null
                return ""
            }
            $selectedDir = [System.IO.Path]::GetDirectoryName($dlg.FileName)
            $resolvedSel = Resolve-GeminiAppDir $selectedDir
            if ($resolvedSel) {
                $resolvedSel | Out-File -FilePath $GeminiPathFile -Encoding UTF8 -NoNewline
                return $resolvedSel
            }
            # 用户手动选中了自定义命名的 exe 时，也允许绑定所在目录
            if (Test-Path -LiteralPath $dlg.FileName -PathType Leaf) {
                $normSel = Get-NormalizedPath $selectedDir
                $normSel | Out-File -FilePath $GeminiPathFile -Encoding UTF8 -NoNewline
                return $normSel
            }
        }
    }
    return ""
}

function Find-GeminiPatchSourceDir {
    $candidates = @(
        (Join-Path $RootDir "gemini"),
        (Join-Path $RootDir "output\gemini"),
        (Join-Path $RootDir "ide"),
        (Join-Path $RootDir "output\ide"),
        (Join-Path $RootDir "Patch"),
        $RootDir
    )
    foreach ($dir in $candidates) {
        if ((Test-Path -LiteralPath $dir -PathType Container) -and (Test-Path -LiteralPath (Join-Path $dir "version.dll") -PathType Leaf)) {
            return (Get-NormalizedPath $dir)
        }
    }
    return ""
}

function Test-HasCliOnlyPatch {
    return (Test-Path -LiteralPath (Join-Path $RootDir "cli\dbghelp.dll") -PathType Leaf) -or
           (Test-Path -LiteralPath (Join-Path $RootDir "dbghelp.dll") -PathType Leaf)
}

# ============================================================================
# 原生无黑框 GUI 启动器保障 (GeminiLauncher.exe)
# ============================================================================
function Ensure-NativeGeminiLauncherExe([string]$TargetAppDir) {
    if (Test-Path -LiteralPath $LauncherExe -PathType Leaf) {
        Write-Ok "Launcher: $LauncherExe"
        return $LauncherExe
    }

    Write-Info "Compiling Native Win32 Launcher GeminiLauncher.exe..."
    $iconFile = Join-Path $LauncherDir "gemini.ico"
    $targetExePath = Get-GeminiExePath $TargetAppDir

    try {
        Add-Type -AssemblyName System.Drawing
        if ($targetExePath -and (Test-Path -LiteralPath $targetExePath -PathType Leaf)) {
            $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($targetExePath)
            if ($ico) {
                $fs = New-Object System.IO.FileStream($iconFile, [System.IO.FileMode]::Create)
                $ico.Save($fs)
                $fs.Close()
                $ico.Dispose()
            }
        }
    } catch { }

    $csharpSource = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Windows.Forms;

public static class GeminiLauncher {
    static string FindGeminiExe(string dir) {
        if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) return null;
        foreach (string name in new string[] { "Gemini.exe", "Google Gemini.exe" }) {
            string p = Path.Combine(dir, name);
            if (File.Exists(p)) return p;
        }
        return null;
    }

    static string ResolveGeminiDir(string baseDir) {
        if (string.IsNullOrEmpty(baseDir) || !Directory.Exists(baseDir)) return null;
        if (FindGeminiExe(baseDir) != null) return baseDir;
        foreach (string sub in new string[] { "Application", "current" }) {
            string candidate = Path.Combine(baseDir, sub);
            if (FindGeminiExe(candidate) != null) return candidate;
        }
        try {
            DirectoryInfo best = null;
            foreach (string subDir in Directory.GetDirectories(baseDir)) {
                if (FindGeminiExe(subDir) != null) {
                    DirectoryInfo di = new DirectoryInfo(subDir);
                    if (best == null || di.LastWriteTimeUtc > best.LastWriteTimeUtc) best = di;
                }
            }
            if (best != null) return best.FullName;
        } catch { }
        return null;
    }

    [STAThread]
    public static int Main(string[] args) {
        try {
            string exeDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\', '/');
            string rootDir = exeDir;
            DirectoryInfo pInfo = Directory.GetParent(exeDir);
            string parentDir = (pInfo != null) ? pInfo.FullName : exeDir;
            if (!File.Exists(Path.Combine(exeDir, "gemini_path.txt")) &&
                (File.Exists(Path.Combine(parentDir, "gemini_path.txt")) ||
                 Directory.Exists(Path.Combine(parentDir, "ide")) ||
                 Directory.Exists(Path.Combine(parentDir, "gemini")) ||
                 Directory.Exists(Path.Combine(parentDir, "Patch")))) {
                rootDir = parentDir;
            }

            string appDir = null;
            string savedCfg = Path.Combine(rootDir, "gemini_path.txt");
            if (File.Exists(savedCfg)) {
                string line = File.ReadAllText(savedCfg, Encoding.UTF8).Trim();
                appDir = ResolveGeminiDir(line);
                if (string.IsNullOrEmpty(appDir) && !string.IsNullOrEmpty(line)) {
                    DirectoryInfo savedParent = Directory.GetParent(line.TrimEnd('\\', '/'));
                    if (savedParent != null) appDir = ResolveGeminiDir(savedParent.FullName);
                }
                if (!string.IsNullOrEmpty(appDir) && !string.Equals(appDir, line, StringComparison.OrdinalIgnoreCase)) {
                    try { File.WriteAllText(savedCfg, appDir, new UTF8Encoding(false)); } catch { }
                }
            }

            if (string.IsNullOrEmpty(appDir)) {
                string localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                string progFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
                string[] candidates = new string[] {
                    Path.Combine(localApp, @"Google\Gemini\Application"),
                    Path.Combine(localApp, @"Google\Gemini"),
                    Path.Combine(localApp, @"Programs\Gemini"),
                    Path.Combine(localApp, @"Programs\Google Gemini"),
                    Path.Combine(localApp, @"Gemini"),
                    Path.Combine(progFiles, @"Google\Gemini\Application"),
                    Path.Combine(progFiles, @"Google\Gemini"),
                    Path.Combine(progFiles, @"Gemini")
                };
                foreach (string c in candidates) {
                    appDir = ResolveGeminiDir(c);
                    if (!string.IsNullOrEmpty(appDir)) break;
                }
            }

            if (string.IsNullOrEmpty(appDir)) {
                OpenFileDialog dlg = new OpenFileDialog();
                dlg.Filter = "Google Gemini|Gemini.exe;Google Gemini.exe|All Exe|*.exe";
                dlg.Title = "Select Gemini.exe location";
                if (dlg.ShowDialog() == DialogResult.OK) {
                    appDir = Path.GetDirectoryName(dlg.FileName);
                    File.WriteAllText(savedCfg, appDir, new UTF8Encoding(false));
                } else {
                    return 1;
                }
            }

            string patchDir = "";
            string[] patchCandidates = new string[] {
                Path.Combine(rootDir, "gemini"), Path.Combine(rootDir, "ide"), Path.Combine(rootDir, "Patch"), rootDir
            };
            foreach (string p in patchCandidates) {
                if (Directory.Exists(p) && File.Exists(Path.Combine(p, "version.dll"))) {
                    patchDir = p; break;
                }
            }

            if (!string.IsNullOrEmpty(patchDir) && Directory.Exists(patchDir) && Directory.Exists(appDir)) {
                foreach (string srcFile in Directory.GetFiles(patchDir, "*.*", SearchOption.AllDirectories)) {
                    if (srcFile.EndsWith(".vsix", StringComparison.OrdinalIgnoreCase)) continue;
                    string rel = srcFile.Substring(patchDir.Length).TrimStart('\\', '/');
                    string dstFile = Path.Combine(appDir, rel);
                    string dstSubDir = Path.GetDirectoryName(dstFile);
                    if (!Directory.Exists(dstSubDir)) Directory.CreateDirectory(dstSubDir);

                    bool copy = true;
                    if (File.Exists(dstFile)) {
                        string fn = Path.GetFileName(dstFile);
                        if (string.Equals(fn, "config.json", StringComparison.OrdinalIgnoreCase)) {
                            copy = false;
                        } else {
                            FileInfo fiSrc = new FileInfo(srcFile);
                            FileInfo fiDst = new FileInfo(dstFile);
                            if (fiSrc.Length == fiDst.Length && fiSrc.LastWriteTimeUtc <= fiDst.LastWriteTimeUtc) {
                                copy = false;
                            }
                        }
                    }
                    if (copy) {
                        try { File.Copy(srcFile, dstFile, true); } catch { }
                    }
                }
            }

            string targetExe = FindGeminiExe(appDir) ?? Path.Combine(appDir, "Gemini.exe");
            ProcessStartInfo psi = new ProcessStartInfo(targetExe);
            psi.WorkingDirectory = appDir;
            if (args != null && args.Length > 0) {
                psi.Arguments = string.Join(" ", args);
            }
            Process.Start(psi);
            return 0;
        } catch (Exception ex) {
            MessageBox.Show("Launch failed: " + ex.Message, "Gemini-Proxy", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
'@

    $compilerOpts = "/target:winexe /optimize+"
    if (Test-Path -LiteralPath $iconFile -PathType Leaf) {
        $compilerOpts += " /win32icon:`"$iconFile`""
    }

    $provider = New-Object Microsoft.CSharp.CSharpCodeProvider
    $cp = New-Object System.CodeDom.Compiler.CompilerParameters
    $cp.GenerateExecutable = $true
    $cp.OutputAssembly = $LauncherExe
    $cp.CompilerOptions = $compilerOpts
    [void]$cp.ReferencedAssemblies.Add("System.dll")
    [void]$cp.ReferencedAssemblies.Add("System.Windows.Forms.dll")
    [void]$cp.ReferencedAssemblies.Add("System.Drawing.dll")

    $results = $provider.CompileAssemblyFromSource($cp, $csharpSource)
    if ($results.Errors.HasErrors) {
        $errMsgs = ($results.Errors | ForEach-Object { $_.ToString() }) -join "`n"
        throw "Compile GeminiLauncher Error:`n$errMsgs"
    }

    Write-Ok "Launcher compiled: $LauncherExe"
    return $LauncherExe
}

# ============================================================================
# 进程检查、配置合并与补丁同步模块
# ============================================================================
function Get-RunningGeminiProcs([string]$TargetAppDir) {
    $list = @()
    $parentScope = if ($TargetAppDir) { Split-Path -Parent $TargetAppDir } else { "" }
    foreach ($name in $Script:GeminiProcessNames) {
        foreach ($p in (Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            $pPath = ""
            try { $pPath = [string]$p.Path } catch { }
            if ($pPath -and $TargetAppDir) {
                if (-not (Test-PathInside $pPath $TargetAppDir) -and
                    (-not $parentScope -or -not (Test-PathInside $pPath $parentScope))) {
                    continue
                }
            }
            $list += $p
        }
    }
    return $list
}

function Merge-ExistingProxySettings($SourceProxy, $ExistingProxy) {
    foreach ($name in @("host", "port", "type", "username", "password", "user", "pass")) {
        if ($ExistingProxy.PSObject.Properties.Name -contains $name) {
            $SourceProxy | Add-Member -NotePropertyName $name -NotePropertyValue $ExistingProxy.$name -Force
        }
    }
}

# 确保 filtered 模式下 target_processes 包含 Gemini.exe 与 GeminiAppLauncher.exe
function Ensure-GeminiTargetProcesses($ConfigObj) {
    if (-not $ConfigObj) { return }
    $mode = if ($ConfigObj.PSObject.Properties.Name -contains "child_injection_mode") {
        ([string]$ConfigObj.child_injection_mode).Trim().ToLowerInvariant()
    } else {
        "filtered"
    }
    if ($mode -eq "inherit") { return }

    if ($ConfigObj.PSObject.Properties.Name -notcontains "target_processes") { return }
    $targets = @($ConfigObj.target_processes | ForEach-Object { [string]$_ } | Where-Object { $_ })
    # 空数组在 DLL 中表示注入全部子进程，保持用户意图不改写
    if ($targets.Count -eq 0) { return }

    $changed = $false
    foreach ($reqExe in @("Gemini.exe", "GeminiAppLauncher.exe")) {
        $exists = @($targets | Where-Object { $_ -ieq $reqExe }).Count -gt 0
        if (-not $exists) {
            $targets += $reqExe
            $changed = $true
        }
    }
    if ($changed) {
        $ConfigObj | Add-Member -NotePropertyName "target_processes" -NotePropertyValue $targets -Force
    }
}

function Sync-GeminiPatchFiles([string]$TargetAppDir) {
    if ([string]::IsNullOrWhiteSpace($TargetAppDir) -or -not (Test-Path -LiteralPath $TargetAppDir -PathType Container)) {
        Write-Err (T "ErrNoTargetDir")
        return $false
    }
    $patchDir = Find-GeminiPatchSourceDir
    if ([string]::IsNullOrWhiteSpace($patchDir)) {
        if (Test-HasCliOnlyPatch) {
            Write-Err (T "NoPatchCliOnlyWarn")
        } else {
            Write-Warn (T "NoPatchWarn")
        }
        return $false
    }
    if (Test-PathInside $patchDir $TargetAppDir) {
        Write-Err (T "SourceInsideTargetWarn")
        return $false
    }

    # 校验主程序与 version.dll 的 PE 架构一致性（防止 x64 DLL 拷入 ARM64 / x86 Gemini 目录）
    $geminiExe = Get-GeminiExePath $TargetAppDir
    $srcDll = Join-Path $patchDir "version.dll"
    if ($geminiExe -and (Test-Path -LiteralPath $srcDll -PathType Leaf)) {
        $exeArch = Get-PeArch $geminiExe
        $dllArch = Get-PeArch $srcDll
        if ($exeArch -and $dllArch -and $exeArch -ne "NonPE" -and $dllArch -ne "NonPE" -and ($exeArch -ne $dllArch)) {
            Write-Err ([string]::Format((T "ErrArchMismatch"), $exeArch, $dllArch))
            if ($exeArch -eq "ARM64") {
                Write-Warn (T "ErrArm64Hint")
            }
            return $false
        }
    }

    Write-Info "Syncing: [$patchDir] -> [$TargetAppDir]..."
    $copiedCount = 0
    $copyError = $null
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    $items = @(Get-ChildItem -LiteralPath $patchDir -Recurse)
    foreach ($item in $items) {
        # Gemini 桌面端无需 VS Code 的 .vsix 插件包
        if (-not $item.PSIsContainer -and $item.Extension -ieq ".vsix") { continue }

        $rel = $item.FullName.Substring($patchDir.Length).TrimStart('\', '/')
        $dest = Join-Path $TargetAppDir $rel
        if ($item.PSIsContainer) {
            if (-not (Test-Path -LiteralPath $dest -PathType Container)) {
                New-Item -ItemType Directory -Path $dest -Force | Out-Null
            }
            continue
        }

        if ($item.Name -ieq "config.json") {
            try {
                $sourceJson = Get-Content -LiteralPath $item.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                if (Test-Path -LiteralPath $dest -PathType Leaf) {
                    $existingJson = Get-Content -LiteralPath $dest -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($existingJson -and $existingJson.proxy -and $sourceJson.proxy) {
                        Merge-ExistingProxySettings $sourceJson.proxy $existingJson.proxy
                    }
                    # 保留用户原有的自定义 target_processes 并补齐 Gemini 进程名
                    if ($existingJson -and ($existingJson.PSObject.Properties.Name -contains "target_processes")) {
                        $sourceJson | Add-Member -NotePropertyName "target_processes" -NotePropertyValue $existingJson.target_processes -Force
                    }
                } else {
                    # 首次部署：若默认端口不可达，自动探测本机常用代理端口与协议
                    $pHost = if ($sourceJson.proxy -and $sourceJson.proxy.host) { [string]$sourceJson.proxy.host } else { "127.0.0.1" }
                    $pPort = if ($sourceJson.proxy -and $sourceJson.proxy.port) { [int]$sourceJson.proxy.port } else { 7890 }
                    if (-not (Test-TcpPort -HostName $pHost -Port $pPort)) {
                        $activePorts = @($Script:CommonProxyPorts | Where-Object { Test-TcpPort -HostName $pHost -Port $_ })
                        if ($activePorts.Count -gt 0) {
                            $pPort = $activePorts[0]
                            $sourceJson.proxy.port = $pPort
                            $detProto = Test-ProxyProtocol -HostName $pHost -Port $pPort
                            if ($detProto) { $sourceJson.proxy.type = $detProto }
                            Write-Info ([string]::Format((T "AutoPortAdjusted"), $sourceJson.proxy.type, $pPort))
                        }
                    } else {
                        $detProto = Test-ProxyProtocol -HostName $pHost -Port $pPort
                        if ($detProto -and $sourceJson.proxy.type -ne $detProto) {
                            $sourceJson.proxy.type = $detProto
                        }
                    }
                }
                Ensure-GeminiTargetProcesses $sourceJson
                [System.IO.File]::WriteAllText($dest, ($sourceJson | ConvertTo-Json -Depth 10), $utf8NoBom)
                $copiedCount++
                continue
            } catch { }
        }

        $needCopy = $true
        if (Test-Path -LiteralPath $dest -PathType Leaf) {
            $dstItem = Get-Item -LiteralPath $dest
            if ($item.Length -eq $dstItem.Length -and $item.LastWriteTimeUtc -le $dstItem.LastWriteTimeUtc) {
                $needCopy = $false
            }
        }
        if ($needCopy) {
            try {
                Copy-Item -LiteralPath $item.FullName -Destination $dest -Force
                $copiedCount++
            } catch {
                $copyError = $_
            }
        }
    }

    # 如果因 Gemini / 托盘进程正在运行占用 version.dll 导致写入失败，交互式询问关闭后重试一次
    if ($copyError) {
        $running = @(Get-RunningGeminiProcs $TargetAppDir)
        if ($running.Count -gt 0 -and $Mode -eq "Interactive" -and [Environment]::UserInteractive) {
            $ans = Read-Host (T "AskCloseRunning")
            if ([string]::IsNullOrWhiteSpace($ans) -or $ans -match '^\s*[yY]') {
                foreach ($rp in $running) {
                    try { Stop-Process -Id $rp.Id -Force -ErrorAction SilentlyContinue } catch { }
                }
                Start-Sleep -Milliseconds 600
                Write-Info (T "ClosedRunning")
                try {
                    Copy-Item -LiteralPath (Join-Path $patchDir "version.dll") -Destination (Join-Path $TargetAppDir "version.dll") -Force
                    $copiedCount++
                    $copyError = $null
                } catch {
                    $copyError = $_
                }
            }
        }
    }

    if ($copyError) {
        Write-Err "$($copyError.Exception.Message)"
        return $false
    }

    Write-Ok "Synced ($copiedCount files updated)."
    $stillRunning = @(Get-RunningGeminiProcs $TargetAppDir)
    if ($stillRunning.Count -gt 0) {
        Write-Warn (T "TrayRestartNotice")
    }
    return $true
}

# ============================================================================
# 快捷方式创建与卸载模块
# ============================================================================
function Resolve-GeminiShortcutArguments([string]$Dir, [string]$TargetLnkPath, [string]$LauncherPath) {
    $current = Read-ShortcutInfo $TargetLnkPath
    if ($current -and -not [string]::IsNullOrWhiteSpace($current.Arguments)) { return "" }

    foreach ($known in $Global:AllKnownGeminiShortcutNames) {
        $legacyPath = Join-Path $Dir $known
        if ($legacyPath -eq $TargetLnkPath) { continue }
        if (-not (Test-IsGeminiLauncherShortcut -LnkPath $legacyPath -ExpectedLauncherPath $LauncherPath)) { continue }
        $legacy = Read-ShortcutInfo $legacyPath
        if ($legacy -and -not [string]::IsNullOrWhiteSpace($legacy.Arguments)) { return $legacy.Arguments }
    }

    foreach ($officialName in @("Gemini.lnk", "Google Gemini.lnk")) {
        $official = Read-ShortcutInfo (Join-Path $Dir $officialName)
        if ($official -and -not [string]::IsNullOrWhiteSpace($official.Arguments)) {
            # 仅当官方快捷方式直接指向 Gemini 主程序时继承参数，避免把 Update.exe 参数误传给 Gemini.exe
            $leaf = [System.IO.Path]::GetFileName($official.TargetPath)
            if ($Script:GeminiExeNames -contains $leaf) { return $official.Arguments }
        }
    }
    return ""
}

function New-LauncherShortcut([string]$ShortcutPath, [string]$TargetExe, [string]$WorkingDir, [string]$IconSourceExe, [string]$Description = "", [string]$Arguments = "") {
    $parentDir = Split-Path -Parent $ShortcutPath
    if (-not (Test-Path -LiteralPath $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    $wsh = New-Object -ComObject WScript.Shell
    $shortcut = $wsh.CreateShortcut($ShortcutPath)
    $shortcut.TargetPath = $TargetExe
    $shortcut.WorkingDirectory = $WorkingDir
    if (-not [string]::IsNullOrWhiteSpace($Arguments)) {
        $shortcut.Arguments = $Arguments
        Write-Host "   $([string]::Format((T 'InheritedShortcutArguments'), $Arguments))" -ForegroundColor Gray
    }
    if (-not [string]::IsNullOrWhiteSpace($Description)) {
        $shortcut.Description = $Description
    } else {
        $shortcut.Description = (T "ShortcutDescription")
    }
    if ($IconSourceExe -and (Test-Path -LiteralPath $IconSourceExe -PathType Leaf)) {
        $shortcut.IconLocation = "$IconSourceExe,0"
    }
    $shortcut.Save()
    [System.Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut) | Out-Null
    [System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) | Out-Null
}

function Install-DesktopShortcut([string]$LauncherPath, [string]$TargetAppDir) {
    $desktop = [Environment]::GetFolderPath("Desktop")
    $targetLnkName = (T "ShortcutName")
    $targetLnkPath = Join-Path $desktop $targetLnkName
    $origExe = Get-GeminiExePath $TargetAppDir
    $shortcutArgs = Resolve-GeminiShortcutArguments -Dir $desktop -TargetLnkPath $targetLnkPath -LauncherPath $LauncherPath

    foreach ($known in $Global:AllKnownGeminiShortcutNames) {
        $checkPath = Join-Path $desktop $known
        if ((Test-Path -LiteralPath $checkPath) -and ($checkPath -ne $targetLnkPath)) {
            if (Test-IsGeminiLauncherShortcut -LnkPath $checkPath -ExpectedLauncherPath $LauncherPath) {
                Write-Info (T "MigratingLegacyShortcut")
                try { Remove-Item -LiteralPath $checkPath -Force } catch { }
            } else {
                Write-Host "   $([string]::Format((T 'PreservingOfficialShortcut'), $known))" -ForegroundColor Gray
            }
        }
    }

    New-LauncherShortcut -ShortcutPath $targetLnkPath -TargetExe $LauncherPath -WorkingDir $RootDir -IconSourceExe $origExe -Description (T "ShortcutDescription") -Arguments $shortcutArgs
    Write-Ok "Desktop Shortcut: $targetLnkPath"
}

function Install-StartMenuShortcut([string]$LauncherPath, [string]$TargetAppDir) {
    $programs = [Environment]::GetFolderPath("Programs")
    $targetLnkName = (T "ShortcutName")
    $targetLnkPath = Join-Path $programs $targetLnkName
    $origExe = Get-GeminiExePath $TargetAppDir
    $shortcutArgs = Resolve-GeminiShortcutArguments -Dir $programs -TargetLnkPath $targetLnkPath -LauncherPath $LauncherPath

    foreach ($known in $Global:AllKnownGeminiShortcutNames) {
        $checkPath = Join-Path $programs $known
        if ((Test-Path -LiteralPath $checkPath) -and ($checkPath -ne $targetLnkPath)) {
            if (Test-IsGeminiLauncherShortcut -LnkPath $checkPath -ExpectedLauncherPath $LauncherPath) {
                Write-Info (T "MigratingLegacyShortcut")
                try { Remove-Item -LiteralPath $checkPath -Force } catch { }
            } else {
                Write-Host "   $([string]::Format((T 'PreservingOfficialShortcut'), $known))" -ForegroundColor Gray
            }
        }
    }

    New-LauncherShortcut -ShortcutPath $targetLnkPath -TargetExe $LauncherPath -WorkingDir $RootDir -IconSourceExe $origExe -Description (T "ShortcutDescription") -Arguments $shortcutArgs
    Write-Ok "Start Menu Shortcut: $targetLnkPath"
}

function Install-TaskbarPin([string]$LauncherPath, [string]$TargetAppDir) {
    $origExe = Get-GeminiExePath $TargetAppDir
    $tbDir = Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
    $targetLnkName = (T "ShortcutName")
    if (Test-Path -LiteralPath $tbDir) {
        $tbLnk = Join-Path $tbDir $targetLnkName
        $shortcutArgs = Resolve-GeminiShortcutArguments -Dir $tbDir -TargetLnkPath $tbLnk -LauncherPath $LauncherPath
        New-LauncherShortcut -ShortcutPath $tbLnk -TargetExe $LauncherPath -WorkingDir $RootDir -IconSourceExe $origExe -Description (T "ShortcutDescription") -Arguments $shortcutArgs
    }
    Write-Ok "Launcher executable ready for Taskbar pin."
    Write-Host "   $((T 'TaskbarNotice'))" -ForegroundColor Yellow
    Write-Host "   $((T 'UpdateNotice'))" -ForegroundColor Cyan
}

function Invoke-Uninstall-Gemini([string]$TargetAppDir) {
    Write-Info (T "RemovingProxyShortcuts")
    $desktop = [Environment]::GetFolderPath("Desktop")
    $programs = [Environment]::GetFolderPath("Programs")
    $tbDir = Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"

    $targetDirs = @($desktop, $programs)
    if (Test-Path -LiteralPath $tbDir) { $targetDirs += $tbDir }

    foreach ($d in $targetDirs) {
        foreach ($known in $Global:AllKnownGeminiShortcutNames) {
            $lnk = Join-Path $d $known
            if (Test-Path -LiteralPath $lnk) {
                if (Test-IsGeminiLauncherShortcut -LnkPath $lnk -ExpectedLauncherPath $LauncherExe) {
                    try {
                        Remove-Item -LiteralPath $lnk -Force
                        Write-Ok "Removed Proxy Shortcut: $lnk"
                    } catch {
                        Write-Warn "Failed to remove shortcut: $lnk"
                    }
                } else {
                    Write-Host "   $([string]::Format((T 'PreservingOfficialShortcut'), $known))" -ForegroundColor Gray
                }
            }
        }
    }

    if ($TargetAppDir -and (Test-Path -LiteralPath $TargetAppDir -PathType Container)) {
        $vDll = Join-Path $TargetAppDir "version.dll"
        if (Test-Path -LiteralPath $vDll -PathType Leaf) {
            try {
                Remove-Item -LiteralPath $vDll -Force
                Write-Ok "Removed version.dll from Gemini dir"
            } catch {
                $running = @(Get-RunningGeminiProcs $TargetAppDir)
                if ($running.Count -gt 0 -and $Mode -eq "Interactive" -and [Environment]::UserInteractive) {
                    $ans = Read-Host (T "AskCloseRunning")
                    if ([string]::IsNullOrWhiteSpace($ans) -or $ans -match '^\s*[yY]') {
                        foreach ($rp in $running) {
                            try { Stop-Process -Id $rp.Id -Force -ErrorAction SilentlyContinue } catch { }
                        }
                        Start-Sleep -Milliseconds 600
                        try {
                            Remove-Item -LiteralPath $vDll -Force
                            Write-Ok "Removed version.dll from Gemini dir"
                        } catch {
                            Write-Warn "version.dll is still locked by a running process."
                        }
                    } else {
                        Write-Warn "version.dll is locked by running Gemini process."
                    }
                } else {
                    Write-Warn "version.dll is locked by running Gemini process."
                }
            }
        }
    }
    Write-Ok (T "UninstallSuccess")
}

# ============================================================================
# 代理端口查看与修改交互（支持自动探测端口协议）
# ============================================================================
function Invoke-PortSetting([string]$CurrentTargetDir) {
    $patchDir = Find-GeminiPatchSourceDir
    $cfgFile = ""
    $candidates = @()
    if ($CurrentTargetDir) { $candidates += (Join-Path $CurrentTargetDir "config.json") }
    if ($patchDir) { $candidates += (Join-Path $patchDir "config.json") }
    $candidates += @(
        (Join-Path $RootDir "gemini\config.json"),
        (Join-Path $RootDir "ide\config.json"),
        (Join-Path $RootDir "Patch\config.json"),
        (Join-Path $RootDir "config.json")
    )

    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c -PathType Leaf) { $cfgFile = $c; break }
    }

    if ($cfgFile -and (Test-Path -LiteralPath $cfgFile -PathType Leaf)) {
        try {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            $cObj = Get-Content -LiteralPath $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $curHost = if ($cObj.proxy -and $cObj.proxy.host) { [string]$cObj.proxy.host } else { "127.0.0.1" }
            $curPort = if ($cObj.proxy -and $cObj.proxy.port) { [int]$cObj.proxy.port } else { 7890 }
            $curType = if ($cObj.proxy -and $cObj.proxy.type) { [string]$cObj.proxy.type } else { "socks5" }

            Write-Host ""
            Write-Host "  $((T 'PortCurrentFile'))$cfgFile" -ForegroundColor Gray
            Write-Host "  $((T 'PortCurrentVal'))$($curType)://$($curHost):$($curPort)" -ForegroundColor Cyan

            $listening = @($Script:CommonProxyPorts | Where-Object { Test-TcpPort -HostName $curHost -Port $_ })
            if ($listening.Count -gt 0) {
                Write-Host "  $([string]::Format((T 'PortDetectedListening'), ($listening -join ', ')))" -ForegroundColor Green
            }

            $newPort = Read-Host "  $((T 'PortInputPrompt'))"
            if (-not [string]::IsNullOrWhiteSpace($newPort) -and ($newPort -match '^\d+$')) {
                $portInt = [int]$newPort
                $cObj.proxy.port = $portInt
                $detectedProto = Test-ProxyProtocol -HostName $curHost -Port $portInt
                if ($detectedProto) {
                    $cObj.proxy.type = $detectedProto
                    Write-Info ([string]::Format((T "PortProtocolDetected"), $portInt, $detectedProto))
                }
                Ensure-GeminiTargetProcesses $cObj
                $jsonText = $cObj | ConvertTo-Json -Depth 10
                [System.IO.File]::WriteAllText($cfgFile, $jsonText, $utf8NoBom)

                if ($patchDir -and (Test-Path -LiteralPath (Join-Path $patchDir "config.json") -PathType Leaf) -and
                    ((Get-NormalizedPath (Join-Path $patchDir "config.json")) -ne (Get-NormalizedPath $cfgFile))) {
                    [System.IO.File]::WriteAllText((Join-Path $patchDir "config.json"), $jsonText, $utf8NoBom)
                }
                if ($CurrentTargetDir -and (Test-Path -LiteralPath $CurrentTargetDir -PathType Container)) {
                    [System.IO.File]::WriteAllText((Join-Path $CurrentTargetDir "config.json"), $jsonText, $utf8NoBom)
                }
                Write-Ok ([string]::Format((T "PortSuccess"), $cObj.proxy.type, $portInt))
            }
        } catch {
            Write-Err "$((T 'PortErr'))$_"
        }
    } else {
        Write-Warn (T "NoPatchWarn")
    }
    Write-Host ""
    Read-Host (T "PressEnterReturn")
}

function Invoke-GeminiDiagnostics([string]$CurrentTargetDir) {
    $doctorCandidates = @(
        (Join-Path $RootDir "gemini-doctor.ps1"),
        (Join-Path $RootDir "scripts\gemini-doctor.ps1"),
        (Join-Path $ScriptDir "..\gemini-doctor.ps1")
    )
    $doctorScript = ""
    foreach ($dc in $doctorCandidates) {
        if (Test-Path -LiteralPath $dc -PathType Leaf) {
            $doctorScript = (Get-NormalizedPath $dc)
            break
        }
    }

    if ($doctorScript) {
        if ($CurrentTargetDir -and (Test-Path -LiteralPath $CurrentTargetDir -PathType Container)) {
            & $doctorScript -Action Diagnose -InstallDir $CurrentTargetDir
        } else {
            & $doctorScript -Action Diagnose
        }
    } else {
        Write-Title (T "TitleDiag")
        Write-Host "  Gemini Exe : $(Get-GeminiExePath $CurrentTargetDir)"
        Write-Host "  version.dll: $(if ($CurrentTargetDir) { Test-Path (Join-Path $CurrentTargetDir 'version.dll') } else { $false })"
        Write-Host "  config.json: $(if ($CurrentTargetDir) { Test-Path (Join-Path $CurrentTargetDir 'config.json') } else { $false })"
    }
}

function Invoke-LanguageSwitch {
    Write-Host ""
    Write-Host (T "LangMenuTitle") -ForegroundColor Cyan
    Write-Host "  $((T 'LangOptionZh'))"
    Write-Host "  $((T 'LangOptionEn'))"
    Write-Host "  $((T 'LangOptionRu'))"
    Write-Host ""
    $lChoice = Read-Host "Select (1/2/3)"
    switch ($lChoice.Trim()) {
        "1" { $Global:CurrentLang = "zh" }
        "2" { $Global:CurrentLang = "en" }
        "3" { $Global:CurrentLang = "ru" }
    }
    $Global:CurrentLang | Out-File -FilePath $LangPrefFile -Encoding UTF8 -NoNewline
    Write-Ok "Language set to: $Global:CurrentLang"
}

# ============================================================================
# 主执行入口
# ============================================================================
if ($LibraryOnly) {
    return
}

$targetDir = Find-GeminiDir -AllowDialog ($Mode -eq "Interactive")
if ($targetDir) {
    $targetDir | Out-File -FilePath $GeminiPathFile -Encoding UTF8 -NoNewline
}
$patchSourceDir = Find-GeminiPatchSourceDir

# 非交互快捷模式处理
if ($Mode -ne "Interactive") {
    if ($Mode -eq "Diagnostics") {
        Invoke-GeminiDiagnostics -CurrentTargetDir $targetDir
        exit $LASTEXITCODE
    }
    if ($Mode -eq "Uninstall") {
        Invoke-Uninstall-Gemini -TargetAppDir $targetDir
        exit 0
    }
    if ([string]::IsNullOrWhiteSpace($targetDir) -or -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
        Write-Err (T "ErrNoTargetDir")
        exit 1
    }
    $synced = Sync-GeminiPatchFiles -TargetAppDir $targetDir
    if (-not $synced) { exit 1 }
    if ($Mode -eq "SyncOnly") { exit 0 }

    $exePath = Ensure-NativeGeminiLauncherExe -TargetAppDir $targetDir
    switch ($Mode) {
        "All" {
            Install-DesktopShortcut -LauncherPath $exePath -TargetAppDir $targetDir
            Install-StartMenuShortcut -LauncherPath $exePath -TargetAppDir $targetDir
            Install-TaskbarPin -LauncherPath $exePath -TargetAppDir $targetDir
        }
        "Desktop"   { Install-DesktopShortcut -LauncherPath $exePath -TargetAppDir $targetDir }
        "StartMenu" { Install-StartMenuShortcut -LauncherPath $exePath -TargetAppDir $targetDir }
        "Taskbar"   { Install-TaskbarPin -LauncherPath $exePath -TargetAppDir $targetDir }
    }
    exit 0
}

# ============================================================================
# 交互式菜单循环
# ============================================================================
while ($true) {
    Write-Title (T "TitleGemini")

    Write-Host "  $((T 'ModeGemini'))" -ForegroundColor Yellow
    $displayTarget = if ($targetDir) { $targetDir } else { T "TargetUnbound" }
    Write-Host "  $((T 'BoundTarget'))$displayTarget"
    Write-Host "  $((T 'PatchSource'))$patchSourceDir"
    Write-Host ""

    $curHostStr = "127.0.0.1"
    $curPortStr = "7890"
    $curTypeStr = "socks5"
    $cfgCheckList = @()
    if ($targetDir) { $cfgCheckList += (Join-Path $targetDir "config.json") }
    if ($patchSourceDir) { $cfgCheckList += (Join-Path $patchSourceDir "config.json") }
    foreach ($cfgCandidate in $cfgCheckList) {
        if ($cfgCandidate -and (Test-Path -LiteralPath $cfgCandidate -PathType Leaf)) {
            try {
                $c = Get-Content -LiteralPath $cfgCandidate -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($c.proxy.host) { $curHostStr = $c.proxy.host }
                if ($c.proxy.port) { $curPortStr = $c.proxy.port }
                if ($c.proxy.type) { $curTypeStr = $c.proxy.type }
                break
            } catch { }
        }
    }

    Write-Host "  $((T 'OptAll'))"
    Write-Host "  $((T 'OptDesktop'))"
    Write-Host "  $((T 'OptStartMenu'))"
    Write-Host "  $((T 'OptTaskbar'))"
    Write-Host "  $((T 'OptSync'))"
    Write-Host "  $((T 'OptDiag'))"
    Write-Host "  $((T 'OptUninstall'))"
    Write-Host "  $((T 'OptUpdate'))"
    Write-Host "  $([string]::Format((T 'OptPort'), $curTypeStr, $curHostStr, $curPortStr))"
    Write-Host "  $((T 'OptBind'))"
    Write-Host "  $((T 'OptLang'))"
    Write-Host "  $((T 'OptExit'))"
    Write-Host ""

    $choice = Read-Host (T "PromptChoice")
    if ([string]::IsNullOrWhiteSpace($choice)) { $choice = "1" }

    switch ($choice.Trim().ToUpperInvariant()) {
        "1" {
            if ([string]::IsNullOrWhiteSpace($targetDir) -or -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                $targetDir = Find-GeminiDir -AllowDialog $true
                if ($targetDir) { $targetDir | Out-File -FilePath $GeminiPathFile -Encoding UTF8 -NoNewline }
            }
            if ([string]::IsNullOrWhiteSpace($targetDir) -or -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                Write-Host ""
                Write-Err (T "ErrNoTargetDir")
                Read-Host (T "PressEnterReturn")
                continue
            }
            $exePath = Ensure-NativeGeminiLauncherExe -TargetAppDir $targetDir
            $synced = Sync-GeminiPatchFiles -TargetAppDir $targetDir
            if ($synced) {
                Install-DesktopShortcut -LauncherPath $exePath -TargetAppDir $targetDir
                Install-StartMenuShortcut -LauncherPath $exePath -TargetAppDir $targetDir
                Install-TaskbarPin -LauncherPath $exePath -TargetAppDir $targetDir
                Write-Host ""
                Write-Ok (T "DoneAll")
                Write-Host "   $((T 'DoneHint'))" -ForegroundColor Cyan
                break
            } else {
                Write-Host ""
                Write-Err (T "ErrSyncFailed")
                Read-Host (T "PressEnterReturn")
                continue
            }
        }
        "2" {
            if ([string]::IsNullOrWhiteSpace($targetDir) -or -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                $targetDir = Find-GeminiDir -AllowDialog $true
                if ($targetDir) { $targetDir | Out-File -FilePath $GeminiPathFile -Encoding UTF8 -NoNewline }
            }
            if ([string]::IsNullOrWhiteSpace($targetDir) -or -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                Write-Err (T "ErrNoTargetDir")
                Read-Host (T "PressEnterReturn")
                continue
            }
            $exePath = Ensure-NativeGeminiLauncherExe -TargetAppDir $targetDir
            if (Sync-GeminiPatchFiles -TargetAppDir $targetDir) {
                Install-DesktopShortcut -LauncherPath $exePath -TargetAppDir $targetDir
            }
        }
        "3" {
            if ([string]::IsNullOrWhiteSpace($targetDir) -or -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                $targetDir = Find-GeminiDir -AllowDialog $true
                if ($targetDir) { $targetDir | Out-File -FilePath $GeminiPathFile -Encoding UTF8 -NoNewline }
            }
            if ([string]::IsNullOrWhiteSpace($targetDir) -or -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                Write-Err (T "ErrNoTargetDir")
                Read-Host (T "PressEnterReturn")
                continue
            }
            $exePath = Ensure-NativeGeminiLauncherExe -TargetAppDir $targetDir
            if (Sync-GeminiPatchFiles -TargetAppDir $targetDir) {
                Install-StartMenuShortcut -LauncherPath $exePath -TargetAppDir $targetDir
            }
        }
        "4" {
            if ([string]::IsNullOrWhiteSpace($targetDir) -or -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
                $targetDir = Find-GeminiDir -AllowDialog $true
                if ($targetDir) { $targetDir | Out-File -FilePath $GeminiPathFile -Encoding UTF8 -NoNewline }
            }
            if (-not [string]::IsNullOrWhiteSpace($targetDir)) {
                $exePath = Ensure-NativeGeminiLauncherExe -TargetAppDir $targetDir
                Install-TaskbarPin -LauncherPath $exePath -TargetAppDir $targetDir
            }
        }
        "5" {
            Sync-GeminiPatchFiles -TargetAppDir $targetDir | Out-Null
        }
        "6" {
            Invoke-GeminiDiagnostics -CurrentTargetDir $targetDir
            Write-Host ""
            Read-Host (T "PressEnterReturn")
        }
        "7" {
            Invoke-Uninstall-Gemini -TargetAppDir $targetDir
            break
        }
        "8" {
            $upScript = Join-Path $LauncherDir "update-patch.ps1"
            if (Test-Path -LiteralPath $upScript -PathType Leaf) {
                & $upScript -Lang $CurrentLang -NoPause
                $patchSourceDir = Find-GeminiPatchSourceDir
                if ($targetDir -and (Test-Path -LiteralPath $targetDir -PathType Container)) {
                    Sync-GeminiPatchFiles -TargetAppDir $targetDir | Out-Null
                }
            }
            Read-Host (T "PressEnterReturn")
        }
        "P" {
            Invoke-PortSetting -CurrentTargetDir $targetDir
        }
        "B" {
            if (Test-Path -LiteralPath $GeminiPathFile -PathType Leaf) {
                Remove-Item -LiteralPath $GeminiPathFile -Force -ErrorAction SilentlyContinue
            }
            $rebound = Find-GeminiDir -AllowDialog $true
            if ($rebound) {
                $targetDir = $rebound
                $targetDir | Out-File -FilePath $GeminiPathFile -Encoding UTF8 -NoNewline
                Write-Ok "Bound Gemini directory: $targetDir"
            }
        }
        "L" {
            Invoke-LanguageSwitch
        }
        "0" { break }
        default { Write-Warn (T "InvalidChoice") }
    }

    if ($choice.Trim() -in @("1", "7", "0")) {
        break
    }
}

if (-not $NoPause) {
    Write-Host ""
    Read-Host (T "PressEnterClose")
}
