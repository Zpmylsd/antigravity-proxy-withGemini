// ============================================================================
// GeminiLauncher.cpp
// 专为 Google Gemini Windows 桌面端设计的零黑框、毫秒级防更新覆盖原生 Win32 GUI 启动器
// ============================================================================
// 功能特性:
// 1. 采用 WIN32 GUI 子系统 (wWinMain)，天然零 CMD 黑框、零闪烁
// 2. 自动探测 Gemini.exe 安装路径（gemini_path.txt -> 常见目录/Squirrel/Omaha 版本子目录 -> 注册表 -> 文件选择框）
// 3. 每次启动前自动校验并增量恢复 version.dll 与 config.json（保留已有配置、跳过 .vsix 插件包）
// 4. 若客户端自动升级迁移到了新的版本子目录（如 app-1.x.y），自动追踪并更新绑定路径
// 5. 完整透传命令行参数，支持固定到任务栏 (Taskbar)、开始菜单 (Start Menu) 与桌面快捷方式
// ============================================================================

#include <windows.h>
#include <shlobj.h>
#include <commdlg.h>
#include <shellapi.h>
#include <cwctype>
#include <string>
#include <vector>

#ifdef _MSC_VER
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "comdlg32.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "user32.lib")
#endif

namespace {

enum class AppLang { Zh, Ru, En };

AppLang DetectAppLang() {
    LANGID lang = GetUserDefaultUILanguage();
    WORD pri = PRIMARYLANGID(lang);
    if (pri == LANG_CHINESE) return AppLang::Zh;
    if (pri == LANG_RUSSIAN) return AppLang::Ru;
    return AppLang::En;
}

const wchar_t* GetMsgNotFound(AppLang lang) {
    switch (lang) {
        case AppLang::Zh: return L"未能定位到 Gemini.exe 安装目录，启动已取消。";
        case AppLang::Ru: return L"Не удалось найти директорию Gemini.exe. Запуск отменен.";
        default: return L"Failed to locate the Gemini.exe installation directory. Launch aborted.";
    }
}

const wchar_t* GetMsgLaunchFail(AppLang lang) {
    switch (lang) {
        case AppLang::Zh: return L"无法启动 Gemini 主程序：\n";
        case AppLang::Ru: return L"Не удалось запустить Gemini:\n";
        default: return L"Failed to launch Gemini executable:\n";
    }
}

const wchar_t* GetMsgDialogTitle(AppLang lang) {
    switch (lang) {
        case AppLang::Zh: return L"请选择 Gemini.exe 所在位置（仅首次需要）";
        case AppLang::Ru: return L"Выберите расположение Gemini.exe";
        default: return L"Please select the Gemini.exe location (First time only)";
    }
}

const wchar_t* GetMsgBoxTitle(AppLang lang) {
    switch (lang) {
        case AppLang::Zh: return L"Gemini-Proxy 启动守护";
        case AppLang::Ru: return L"Запуск и защита Gemini-Proxy";
        default: return L"Gemini-Proxy Launcher Guard";
    }
}

std::wstring GetExecutableDir() {
    wchar_t buffer[MAX_PATH] = {0};
    GetModuleFileNameW(nullptr, buffer, MAX_PATH);
    std::wstring path(buffer);
    size_t pos = path.find_last_of(L"\\/");
    return (pos != std::wstring::npos) ? path.substr(0, pos) : L".";
}

bool FileExists(const std::wstring& path) {
    DWORD attr = GetFileAttributesW(path.c_str());
    return (attr != INVALID_FILE_ATTRIBUTES) && !(attr & FILE_ATTRIBUTE_DIRECTORY);
}

bool DirExists(const std::wstring& path) {
    DWORD attr = GetFileAttributesW(path.c_str());
    return (attr != INVALID_FILE_ATTRIBUTES) && (attr & FILE_ATTRIBUTE_DIRECTORY);
}

std::wstring JoinPath(const std::wstring& base, const std::wstring& sub) {
    if (base.empty()) return sub;
    if (base.back() == L'\\' || base.back() == L'/') return base + sub;
    return base + L"\\" + sub;
}

std::wstring GetParentDir(const std::wstring& path) {
    size_t pos = path.find_last_of(L"\\/");
    return (pos != std::wstring::npos) ? path.substr(0, pos) : L"";
}

std::wstring GetEnvVar(const wchar_t* name) {
    wchar_t buffer[MAX_PATH] = {0};
    DWORD len = GetEnvironmentVariableW(name, buffer, MAX_PATH);
    return (len > 0 && len < MAX_PATH) ? std::wstring(buffer, len) : L"";
}

std::wstring Trim(const std::wstring& str) {
    size_t first = str.find_first_not_of(L" \t\r\n\"");
    if (first == std::wstring::npos) return L"";
    size_t last = str.find_last_not_of(L" \t\r\n\"");
    return str.substr(first, (last - first + 1));
}

bool ContainsIgnoreCase(const std::wstring& haystack, const std::wstring& needle) {
    if (needle.empty() || haystack.size() < needle.size()) return false;
    for (size_t i = 0; i + needle.size() <= haystack.size(); ++i) {
        bool match = true;
        for (size_t j = 0; j < needle.size(); ++j) {
            if (std::towlower(haystack[i + j]) != std::towlower(needle[j])) {
                match = false;
                break;
            }
        }
        if (match) return true;
    }
    return false;
}

bool EndsWithIgnoreCase(const std::wstring& str, const std::wstring& suffix) {
    if (str.size() < suffix.size()) return false;
    size_t offset = str.size() - suffix.size();
    for (size_t i = 0; i < suffix.size(); ++i) {
        if (std::towlower(str[offset + i]) != std::towlower(suffix[i])) return false;
    }
    return true;
}

std::wstring ReadUtf8FileFirstLine(const std::wstring& filePath) {
    HANDLE hFile = CreateFileW(filePath.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                               OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (hFile == INVALID_HANDLE_VALUE) return L"";

    char buf[2048] = {0};
    DWORD bytesRead = 0;
    ReadFile(hFile, buf, sizeof(buf) - 1, &bytesRead, nullptr);
    CloseHandle(hFile);
    if (bytesRead == 0) return L"";

    const char* start = buf;
    if (bytesRead >= 3 &&
        static_cast<unsigned char>(buf[0]) == 0xEF &&
        static_cast<unsigned char>(buf[1]) == 0xBB &&
        static_cast<unsigned char>(buf[2]) == 0xBF) {
        start += 3;
    }

    int wlen = MultiByteToWideChar(CP_UTF8, 0, start, -1, nullptr, 0);
    if (wlen <= 0) return L"";
    std::wstring wstr(wlen, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, start, -1, &wstr[0], wlen);
    if (!wstr.empty() && wstr.back() == L'\0') wstr.pop_back();
    size_t newlinePos = wstr.find_first_of(L"\r\n");
    if (newlinePos != std::wstring::npos) wstr = wstr.substr(0, newlinePos);
    return Trim(wstr);
}

void WriteUtf8File(const std::wstring& filePath, const std::wstring& content) {
    int u8len = WideCharToMultiByte(CP_UTF8, 0, content.c_str(), -1, nullptr, 0, nullptr, nullptr);
    if (u8len <= 1) return;
    std::string u8str(u8len - 1, '\0');
    WideCharToMultiByte(CP_UTF8, 0, content.c_str(), -1, &u8str[0], u8len - 1, nullptr, nullptr);

    HANDLE hFile = CreateFileW(filePath.c_str(), GENERIC_WRITE, 0, nullptr,
                               CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (hFile != INVALID_HANDLE_VALUE) {
        DWORD written = 0;
        WriteFile(hFile, u8str.data(), static_cast<DWORD>(u8str.size()), &written, nullptr);
        CloseHandle(hFile);
    }
}

bool ShouldSyncFile(const std::wstring& srcPath, const std::wstring& dstPath) {
    size_t lastSlash = dstPath.find_last_of(L"\\/");
    std::wstring fileName = (lastSlash != std::wstring::npos) ? dstPath.substr(lastSlash + 1) : dstPath;

    // Gemini 桌面端不是 VS Code 二开，跳过 IDE 专用 .vsix 插件包
    if (EndsWithIgnoreCase(fileName, L".vsix")) {
        return false;
    }

    WIN32_FILE_ATTRIBUTE_DATA srcInfo = {};
    if (!GetFileAttributesExW(srcPath.c_str(), GetFileExInfoStandard, &srcInfo)) {
        return false;
    }
    WIN32_FILE_ATTRIBUTE_DATA dstInfo = {};
    if (!GetFileAttributesExW(dstPath.c_str(), GetFileExInfoStandard, &dstInfo)) {
        return true; // 目标文件被自动更新删除或不存在，立即恢复
    }

    // 保护用户的配置文件：如果目标 config.json 已经存在，保留现有配置，不覆盖
    if (_wcsicmp(fileName.c_str(), L"config.json") == 0) {
        return false;
    }

    if (srcInfo.nFileSizeHigh != dstInfo.nFileSizeHigh ||
        srcInfo.nFileSizeLow != dstInfo.nFileSizeLow) {
        return true;
    }
    if (CompareFileTime(&srcInfo.ftLastWriteTime, &dstInfo.ftLastWriteTime) > 0) {
        return true;
    }
    return false;
}

void SyncFileIfNeeded(const std::wstring& srcPath, const std::wstring& dstPath) {
    if (ShouldSyncFile(srcPath, dstPath)) {
        CopyFileW(srcPath.c_str(), dstPath.c_str(), FALSE);
    }
}

void SyncDirectoryFiles(const std::wstring& srcDir, const std::wstring& dstDir) {
    if (!DirExists(srcDir) || !DirExists(dstDir)) return;

    std::wstring searchPattern = JoinPath(srcDir, L"*");
    WIN32_FIND_DATAW findData;
    HANDLE hFind = FindFirstFileW(searchPattern.c_str(), &findData);
    if (hFind == INVALID_HANDLE_VALUE) return;

    do {
        const std::wstring name = findData.cFileName;
        if (name == L"." || name == L"..") continue;

        std::wstring sPath = JoinPath(srcDir, name);
        std::wstring dPath = JoinPath(dstDir, name);

        if (findData.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
            CreateDirectoryW(dPath.c_str(), nullptr);
            SyncDirectoryFiles(sPath, dPath);
        } else {
            SyncFileIfNeeded(sPath, dPath);
        }
    } while (FindNextFileW(hFind, &findData));

    FindClose(hFind);
}

// 返回目录中存在的 Gemini 主程序完整路径；不存在时返回空串
std::wstring FindGeminiExe(const std::wstring& dir) {
    if (dir.empty()) return L"";
    for (const wchar_t* name : { L"Gemini.exe", L"Google Gemini.exe" }) {
        std::wstring candidate = JoinPath(dir, name);
        if (FileExists(candidate)) return candidate;
    }
    return L"";
}

// 解析根目录或其常见版本子目录（如 current / Application / app-x.y.z），返回实际含 Gemini.exe 的目录
std::wstring ResolveGeminiAppDir(const std::wstring& baseDir) {
    if (baseDir.empty() || !DirExists(baseDir)) return L"";
    if (!FindGeminiExe(baseDir).empty()) return baseDir;

    for (const wchar_t* fixedSub : { L"Application", L"current" }) {
        std::wstring sub = JoinPath(baseDir, fixedSub);
        if (!FindGeminiExe(sub).empty()) return sub;
    }

    // 扫描一级子目录（兼容 Squirrel app-x.y.z 或 Google Update 版本号子目录），取最新写入的目录
    std::wstring pattern = JoinPath(baseDir, L"*");
    WIN32_FIND_DATAW fd;
    HANDLE hFind = FindFirstFileW(pattern.c_str(), &fd);
    if (hFind == INVALID_HANDLE_VALUE) return L"";

    std::wstring bestDir;
    FILETIME bestTime = {0, 0};
    do {
        if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) continue;
        std::wstring name = fd.cFileName;
        if (name == L"." || name == L"..") continue;
        std::wstring subDir = JoinPath(baseDir, name);
        if (!FindGeminiExe(subDir).empty()) {
            if (bestDir.empty() || CompareFileTime(&fd.ftLastWriteTime, &bestTime) > 0) {
                bestDir = subDir;
                bestTime = fd.ftLastWriteTime;
            }
        }
    } while (FindNextFileW(hFind, &fd));

    FindClose(hFind);
    return bestDir;
}

// 从 DisplayIcon（如 `"C:\...\Gemini.exe",0`）提取目录
std::wstring ExtractDirFromIconString(const std::wstring& rawIcon) {
    if (rawIcon.empty()) return L"";
    std::wstring s = rawIcon;
    size_t commaPos = s.rfind(L',');
    if (commaPos != std::wstring::npos) {
        s = s.substr(0, commaPos);
    }
    s = Trim(s);
    if (s.empty() || !EndsWithIgnoreCase(s, L".exe")) return L"";
    return GetParentDir(s);
}

std::wstring FindGeminiInRegistry(HKEY hRootKey, const wchar_t* subKey) {
    HKEY hKey = nullptr;
    if (RegOpenKeyExW(hRootKey, subKey, 0, KEY_READ, &hKey) != ERROR_SUCCESS) {
        return L"";
    }

    wchar_t keyName[256];
    DWORD index = 0;
    DWORD keyNameLen = 256;
    std::wstring result;

    while (RegEnumKeyExW(hKey, index++, keyName, &keyNameLen, nullptr, nullptr, nullptr, nullptr) == ERROR_SUCCESS) {
        HKEY hItem = nullptr;
        if (RegOpenKeyExW(hKey, keyName, 0, KEY_READ, &hItem) == ERROR_SUCCESS) {
            wchar_t displayName[256] = {0};
            DWORD size = sizeof(displayName);
            RegQueryValueExW(hItem, L"DisplayName", nullptr, nullptr, reinterpret_cast<LPBYTE>(displayName), &size);
            std::wstring disp(displayName);

            if (ContainsIgnoreCase(disp, L"Gemini") && !ContainsIgnoreCase(disp, L"Antigravity")) {
                wchar_t installLoc[MAX_PATH] = {0};
                DWORD locSize = sizeof(installLoc);
                if (RegQueryValueExW(hItem, L"InstallLocation", nullptr, nullptr, reinterpret_cast<LPBYTE>(installLoc), &locSize) == ERROR_SUCCESS) {
                    std::wstring resolved = ResolveGeminiAppDir(Trim(installLoc));
                    if (!resolved.empty()) {
                        result = resolved;
                        RegCloseKey(hItem);
                        break;
                    }
                }

                wchar_t displayIcon[MAX_PATH] = {0};
                DWORD iconSize = sizeof(displayIcon);
                if (RegQueryValueExW(hItem, L"DisplayIcon", nullptr, nullptr, reinterpret_cast<LPBYTE>(displayIcon), &iconSize) == ERROR_SUCCESS) {
                    std::wstring iconDir = ExtractDirFromIconString(displayIcon);
                    std::wstring resolved = ResolveGeminiAppDir(iconDir);
                    if (!resolved.empty()) {
                        result = resolved;
                        RegCloseKey(hItem);
                        break;
                    }
                }
            }
            RegCloseKey(hItem);
        }
        keyNameLen = 256;
    }

    RegCloseKey(hKey);
    return result;
}

// 自动探测 Gemini.exe 主程序目录
std::wstring DetectGeminiDir(const std::wstring& rootDir, AppLang lang) {
    std::wstring configFile = JoinPath(rootDir, L"gemini_path.txt");
    if (FileExists(configFile)) {
        std::wstring saved = ReadUtf8FileFirstLine(configFile);
        if (!saved.empty()) {
            std::wstring resolved = ResolveGeminiAppDir(saved);
            if (!resolved.empty()) {
                if (resolved != saved) WriteUtf8File(configFile, resolved);
                return resolved;
            }
            // 若旧路径是已被升级清理的 app-x.y.z 子目录，从父目录重新追踪最新版本子目录
            std::wstring parentResolved = ResolveGeminiAppDir(GetParentDir(saved));
            if (!parentResolved.empty()) {
                WriteUtf8File(configFile, parentResolved);
                return parentResolved;
            }
        }
    }

    std::wstring localAppData = GetEnvVar(L"LOCALAPPDATA");
    std::wstring programFiles = GetEnvVar(L"ProgramFiles");
    std::wstring programFilesX86 = GetEnvVar(L"ProgramFiles(x86)");

    std::vector<std::wstring> candidates = {
        JoinPath(localAppData, L"Google\\Gemini\\Application"),
        JoinPath(localAppData, L"Google\\Gemini"),
        JoinPath(localAppData, L"Programs\\Gemini"),
        JoinPath(localAppData, L"Programs\\Google Gemini"),
        JoinPath(localAppData, L"Gemini"),
        JoinPath(programFiles, L"Google\\Gemini\\Application"),
        JoinPath(programFiles, L"Google\\Gemini"),
        JoinPath(programFiles, L"Gemini"),
        JoinPath(programFilesX86, L"Google\\Gemini\\Application"),
        JoinPath(programFilesX86, L"Google\\Gemini")
    };

    for (const auto& dir : candidates) {
        std::wstring resolved = ResolveGeminiAppDir(dir);
        if (!resolved.empty()) {
            return resolved;
        }
    }

    std::wstring regDir = FindGeminiInRegistry(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall");
    if (!regDir.empty()) return regDir;
    regDir = FindGeminiInRegistry(HKEY_LOCAL_MACHINE, L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall");
    if (!regDir.empty()) return regDir;
    regDir = FindGeminiInRegistry(HKEY_LOCAL_MACHINE, L"Software\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall");
    if (!regDir.empty()) return regDir;

    // 兜底：弹出系统文件选择框
    wchar_t filePath[MAX_PATH] = {};
    OPENFILENAMEW ofn = {};
    ofn.lStructSize = sizeof(ofn);
    ofn.lpstrFilter = L"Gemini (Gemini.exe)\0Gemini.exe;Google Gemini.exe\0*.exe\0*.exe\0";
    ofn.lpstrFile = filePath;
    ofn.nMaxFile = MAX_PATH;
    ofn.lpstrTitle = GetMsgDialogTitle(lang);
    ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_HIDEREADONLY;

    if (GetOpenFileNameW(&ofn)) {
        std::wstring selectedDir = GetParentDir(filePath);
        if (!FindGeminiExe(selectedDir).empty()) {
            WriteUtf8File(configFile, selectedDir);
            return selectedDir;
        }
    }

    return L"";
}

// 定位补丁源目录（兼容 gemini/、官方 Release 的 ide/ 目录以及用户自定义的 Patch/ 目录）
std::wstring FindPatchSourceDir(const std::wstring& exeDir) {
    std::wstring parentDir = GetParentDir(exeDir);
    std::vector<std::wstring> searchDirs = {
        JoinPath(exeDir, L"gemini"),
        JoinPath(parentDir, L"gemini"),
        JoinPath(exeDir, L"ide"),
        JoinPath(parentDir, L"ide"),
        JoinPath(exeDir, L"Patch"),
        JoinPath(parentDir, L"Patch"),
        exeDir
    };

    for (const auto& dir : searchDirs) {
        if (FileExists(JoinPath(dir, L"version.dll"))) {
            return dir;
        }
    }
    return L"";
}

} // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, LPWSTR lpCmdLine, int) {
    std::wstring exeDir = GetExecutableDir();
    std::wstring rootDir = exeDir;
    std::wstring parentDir = GetParentDir(exeDir);
    if (!FileExists(JoinPath(exeDir, L"gemini_path.txt")) &&
        (FileExists(JoinPath(parentDir, L"gemini_path.txt")) ||
         DirExists(JoinPath(parentDir, L"ide")) ||
         DirExists(JoinPath(parentDir, L"gemini")) ||
         DirExists(JoinPath(parentDir, L"Patch")))) {
        rootDir = parentDir;
    }

    AppLang lang = DetectAppLang();
    std::wstring appDir = DetectGeminiDir(rootDir, lang);
    if (appDir.empty()) {
        MessageBoxW(nullptr,
                    GetMsgNotFound(lang),
                    GetMsgBoxTitle(lang),
                    MB_ICONERROR | MB_OK);
        return 1;
    }

    std::wstring patchDir = FindPatchSourceDir(exeDir);
    if (!patchDir.empty()) {
        SyncDirectoryFiles(patchDir, appDir);
    }

    std::wstring targetExe = FindGeminiExe(appDir);
    std::wstring cmdArgs = (lpCmdLine != nullptr) ? lpCmdLine : L"";

    SHELLEXECUTEINFOW sei = {};
    sei.cbSize = sizeof(sei);
    sei.fMask = SEE_MASK_NOASYNC;
    sei.lpVerb = L"open";
    sei.lpFile = targetExe.c_str();
    sei.lpParameters = cmdArgs.empty() ? nullptr : cmdArgs.c_str();
    sei.lpDirectory = appDir.c_str();
    sei.nShow = SW_SHOWNORMAL;

    if (!ShellExecuteExW(&sei)) {
        MessageBoxW(nullptr,
                    (std::wstring(GetMsgLaunchFail(lang)) + targetExe).c_str(),
                    GetMsgBoxTitle(lang),
                    MB_ICONERROR | MB_OK);
        return 1;
    }

    return 0;
}
