import Foundation
import LandlordCore

/// Type-safe EN/ZH UI copy (English by default, switchable live in Settings).
struct L10n {
    let lang: AppLanguage

    private func t(_ en: String, _ zh: String) -> String {
        lang == .english ? en : zh
    }

    // Menu bar & Header
    func menuBarAccessibility(devCount: Int) -> String {
        t("Landlord, \(devCount) dev services", "Landlord，\(devCount) 个开发服务")
    }
    func devCountBadge(_ count: Int) -> String {
        t("\(count) dev", "\(count) 开发服务")
    }
    var tabRunning: String { t("Running", "运行中") }
    var tabSaved: String { t("Saved", "常用服务") }
    var refreshTooltip: String { t("Refresh (⌘R)", "手动刷新 (⌘R)") }
    var settingsTooltip: String { t("Settings", "偏好设置") }
    var backToListTooltip: String { t("Back to list", "返回列表") }

    // Search & Filters
    var searchPlaceholder: String { t("Search port, process, command, folder…", "搜索端口、进程名、命令、目录…") }
    var devOnlyToggle: String { t("Dev only", "仅开发服务") }
    var noDevServicesTitle: String { t("No dev services listening", "当前没有运行中的开发服务") }
    var noSearchMatchInDev: String { t("No matching dev services", "开发服务中未找到匹配项") }
    var noSearchMatchAll: String { t("No matching listening ports", "未找到匹配的监听端口") }
    var noMatchesInGroup: String { t("No matching services", "无匹配服务") }
    func hiddenMatchesPrompt(_ count: Int) -> String {
        t("\(count) match(es) in hidden containers/apps — Show all", "在已隐藏的容器/系统端口中发现 \(count) 项，点击查看")
    }
    func hiddenSummary(containers: Int, system: Int) -> String {
        var parts: [String] = []
        if containers > 0 {
            parts.append(t("\(containers) container\(containers == 1 ? "" : "s")", "\(containers) 容器"))
        }
        if system > 0 {
            parts.append(t("\(system) system/app", "\(system) 系统/应用"))
        }
        return t("Hidden: ", "已隐藏 ") + parts.joined(separator: " · ")
    }
    var showAllButton: String { t("Show All", "展开全部") }

    // Row & Badges
    var lanBadge: String { t("LAN", "局域网可见") }
    var lanBadgeTooltip: String {
        t("Listening on * / 0.0.0.0 — reachable from LAN", "监听 * / 0.0.0.0，局域网内其他设备可访问")
    }
    var readOnlyTag: String { t("· read-only", "· 只读") }
    func allPortsTooltip(_ ports: [Int]) -> String {
        let joined = ports.map { ":\($0)" }.joined(separator: ", ")
        return t("All listening ports: \(joined)", "全部监听端口：\(joined)")
    }

    // Row Actions
    func openBrowserTooltip(port: Int) -> String {
        t("Open http://localhost:\(port) in default browser", "在默认浏览器中打开 http://localhost:\(port)")
    }
    var openFinderTooltip: String { t("Reveal CWD in Finder", "在 Finder 中打开目录") }
    var openTerminalTooltip: String { t("Open CWD in Terminal", "在终端中打开目录") }
    var noCwdTooltip: String { t("Working directory unavailable", "无可读工作目录") }
    var copyCommandTooltip: String { t("Copy full launch command", "复制完整启动命令") }
    var stopTooltip: String { t("Stop service (SIGTERM)", "停止服务 (SIGTERM)") }
    var forceKillButton: String { t("Force Kill", "强杀") }
    var forceKillTooltip: String { t("Force kill process (SIGKILL), requires confirmation", "强制结束进程 (SIGKILL)，需二次确认") }
    var forceKillDetailLabel: String { t("Force Kill (SIGKILL)", "强杀 (SIGKILL)") }
    func confirmForceKillPrompt(pid: Int32) -> String {
        t("Force kill PID \(pid) with SIGKILL?", "确认强杀 PID \(pid) (SIGKILL)？")
    }
    var cancel: String { t("Cancel", "取消") }
    var confirmKill: String { t("Confirm Kill", "确认强杀") }
    func restartTooltip(command: String) -> String {
        t("Restart service: \(command)", "重启服务：\(command)")
    }
    var saveServiceTooltip: String { t("Save to Quick Launch", "收藏到常用服务") }
    var savedServiceTooltip: String { t("Already in Saved Services", "已在常用服务中") }

    // Detail Drawer
    var fullCommandTitle: String { t("Full Command", "完整命令") }
    func parentCommandTitle(ppid: Int32) -> String {
        t("Parent Command (PPID \(ppid))", "父进程命令 (PPID \(ppid))")
    }
    var cwdTitle: String { t("Working Directory (CWD)", "工作目录 (CWD)") }
    var cwdUnavailable: String { t("Unavailable (system or another user's process)", "不可读取（系统或非当前用户进程）") }
    var processIdentityTitle: String { t("Process", "进程标识") }
    var listenAddressesTitle: String { t("Listening Addresses", "监听地址") }
    var copyButton: String { t("Copy", "复制") }
    var restartCommandPreview: String { t("Restart Command", "重启命令") }

    // Saved Services Tab
    var addSavedServiceButton: String { t("Add Service", "添加服务") }
    var savedEmptyTitle: String { t("No saved services yet", "暂无常用服务") }
    var savedEmptySubtitle: String {
        t("Click ★ on any running dev service or add a custom launch command below.", "点击运行中服务的 ★ 一键收藏，或手动配置启动命令，下次一键启动。")
    }
    var statusRunning: String { t("Running", "运行中") }
    var statusStopped: String { t("Stopped", "已停止") }
    var statusStarting: String { t("Starting…", "启动中…") }
    var statusRestarting: String { t("Restarting…", "重启中…") }
    var statusPortInUse: String { t("Port in use", "端口被占用") }
    func portHeldByOther(port: Int, name: String, pid: Int32) -> String {
        t(":\(port) is held by \(name) (PID \(pid)), not this service",
          ":\(port) 正被 \(name) (PID \(pid)) 占用，并非此服务")
    }
    var startButton: String { t("Start", "启动") }
    var restartButton: String { t("Restart", "重启") }
    var stopButton: String { t("Stop", "停止") }
    var editButton: String { t("Edit", "编辑") }
    var deleteButton: String { t("Delete", "删除") }
    var reorderTooltip: String { t("Drag to reorder", "拖动排序") }
    var saveButton: String { t("Save", "保存") }
    var browseButton: String { t("Browse…", "选择…") }
    var formTitleAdd: String { t("Add Saved Service", "添加常用服务") }
    var formTitleEdit: String { t("Edit Saved Service", "编辑常用服务") }
    var fieldName: String { t("Name", "名称") }
    var fieldNamePlaceholder: String { t("e.g. Web Dashboard", "例如：Web 后台") }
    var fieldCwd: String { t("Working Directory", "工作目录") }
    var fieldCwdPlaceholder: String { t("/path/to/project", "/项目/目录/路径") }
    var fieldCommand: String { t("Start Command", "启动命令") }
    var fieldCommandPlaceholder: String { t("e.g. npm run dev / python app.py", "例如：npm run dev 或 python app.py") }
    var fieldPort: String { t("Expected Port (Optional)", "预期端口（可选）") }
    var fieldPortPlaceholder: String { t("e.g. 3000", "例如：3000") }
    var fieldEnv: String { t("Environment Variables (Optional, KEY=VALUE per line)", "环境变量（可选，每行 KEY=VALUE）") }
    var fieldEnvPlaceholder: String { t("PORT=3000\nNODE_ENV=development", "PORT=3000\nNODE_ENV=development") }
    var lastOutputTitle: String { t("Recent Output (In-Memory)", "最近输出（仅内存，不写文件）") }
    var viewOutputButton: String { t("Output", "输出") }
    var hideOutputButton: String { t("Hide", "收起") }

    // Settings
    var languageTitle: String { t("Language", "界面语言") }
    var terminalTitle: String { t("Default Terminal", "默认终端应用") }
    var terminalSubtitle: String {
        t("Opens folders via NSWorkspace — no AppleScript or Automation permission required.", "通过系统 NSWorkspace 打开目录，无需 AppleScript 或「自动化」隐私权限。")
    }
    var installed: String { t("Installed", "已安装") }
    var notInstalled: String { t("Not installed", "未安装") }
    var themeTitle: String { t("Appearance", "外观主题") }
    var complianceTitle: String { t("Security & Compliance", "安全与合规说明") }
    var complianceLines: [String] {
        [
            t("Scanning exclusively uses /usr/sbin/lsof and /bin/ps (absolute paths)", "数据采集仅调用 /usr/sbin/lsof 与 /bin/ps（绝对路径）"),
            t("Only signals or launches processes under your own user UID (no root)", "仅向当前用户进程发信号或启动本地服务（无 root 提权）"),
            t("Zero outbound network connections, zero telemetry, zero auto-updates", "零外网连接、零遥测、零自动更新"),
            t("Zero disk log files; settings & saved commands stay in UserDefaults", "不写日志文件；设置与常用服务仅存于 macOS UserDefaults")
        ]
    }

    // Footer & Toasts
    func footerStats(total: Int, durationMs: Int) -> String {
        t("\(total) listeners · \(durationMs)ms · Local-only", "共 \(total) 监听 · \(durationMs)ms · 纯本地")
    }
    var footerLocalOnly: String { t("100% Local · Zero Network", "纯本地运行 · 零外网连接") }
    var quitButton: String { t("Quit", "退出") }

    func toastCannotOpenBrowser(port: Int) -> String {
        t("Failed to open http://localhost:\(port)", "无法打开 http://localhost:\(port)")
    }
    var toastNoCwd: String { t("No readable working directory", "该进程无可读工作目录") }
    func toastDirNotFound(_ path: String) -> String { t("Directory not found: \(path)", "目录不存在: \(path)") }
    var toastCopiedCommand: String { t("Copied full command", "已复制完整命令") }
    var toastCopiedCwd: String { t("Copied working directory", "已复制工作目录") }
    func toastStopped(port: Int, name: String) -> String { t("Stopped :\(port) (\(name))", "已停止 :\(port) (\(name))") }
    func toastPortReleased(port: Int) -> String { t("Port :\(port) already released", "端口 :\(port) 已释放") }
    func toastTimedOut(pid: Int32) -> String {
        t("PID \(pid) did not exit in 3s — Force Kill ready", "PID \(pid) 3 秒内未退出，可使用「强杀」")
    }
    func toastPidChanged(pid: Int32) -> String {
        t("PID \(pid) changed port — action cancelled & refreshed", "PID \(pid) 监听端口已变化，已取消操作并刷新")
    }
    func toastForceKilled(port: Int, pid: Int32) -> String {
        t("Force killed :\(port) (PID \(pid))", "已强杀 :\(port) (PID \(pid))")
    }
    var toastStillAlive: String { t("Process is still running", "进程仍未退出") }
    func toastSavedService(_ name: String) -> String { t("Saved \"\(name)\" to Saved tab", "已收藏「\(name)」到常用服务") }
    func toastAlreadySaved(_ name: String) -> String { t("\"\(name)\" is already saved", "「\(name)」已在常用服务中") }
    func toastStarted(_ name: String) -> String { t("Started \(name)", "已启动 \(name)") }
    func toastRestarted(_ name: String) -> String { t("Restarted \(name)", "已重启 \(name)") }
    func toastLaunchedNotListening(_ name: String, port: Int?) -> String {
        if let port {
            return t("\(name) launched, but nothing is listening on :\(port) yet",
                     "\(name) 已执行启动命令，但 :\(port) 尚未开始监听")
        }
        return t("\(name) launched, but no listening port detected yet",
                 "\(name) 已执行启动命令，但尚未检测到监听端口")
    }
    func toastStartFailed(_ name: String, detail: String) -> String {
        t("Failed to start \(name): \(detail)", "启动 \(name) 失败：\(detail)")
    }
    func toastRestartStopTimedOut(_ name: String) -> String {
        t("\(name) ignored SIGTERM — please Force Kill first", "\(name) 未响应 SIGTERM，请先强杀后再启动")
    }
    var toastInvalidForm: String { t("Name, working directory, and command are required", "请填写名称、工作目录和启动命令") }
    var toastInvalidPort: String { t("Expected port must be between 1 and 65535", "预期端口必须在 1–65535 之间") }
}
