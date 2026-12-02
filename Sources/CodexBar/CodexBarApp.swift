import AppKit
import CodexBarCore
import OSLog
import ServiceManagement
import WidgetKit

@main
struct CodexBarMain {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = CodexBarAppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}

@MainActor
final class CodexBarAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let refreshInterval: TimeInterval = 5 * 60
    private static let hideMenuBarIconKey = "hideMenuBarIcon"
    private static let lastWidgetReloadAtKey = "lastWidgetReloadAt"
    private static let lastWidgetReloadBuildKey = "lastWidgetReloadBuild"
    private static let logger = Logger(subsystem: "com.steipete.codexbar", category: "refresh")

    private let refreshController: CodexRefreshController
    private var statusItem: NSStatusItem?
    private var refreshTimer: Timer?
    private var lastApplicationError: String?
    private var widgetReloadTask: Task<Void, Never>?
    private var pendingWidgetReloadForce = false

    override init() {
        self.refreshController = CodexRefreshController(snapshot: CodexSnapshotStore.load())
        super.init()
        self.refreshController.onChange = { [weak self] in
            self?.refreshStateDidChange()
        }
        self.refreshController.onSnapshotPublished = { [weak self] force in
            self?.scheduleWidgetReload(force: force)
        }
    }

    private var snapshot: CodexSnapshot? {
        self.refreshController.snapshot
    }

    private var lastError: String? {
        self.lastApplicationError ?? self.refreshController.lastCodexError
    }

    private var isRefreshing: Bool {
        self.refreshController.isRefreshing
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        if !UserDefaults.standard.bool(forKey: Self.hideMenuBarIconKey) {
            self.installStatusItem()
        }
        self.startRefreshTimer()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(self.workspaceDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil)
        self.refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        _ = notification
        self.refreshTimer?.invalidate()
        self.refreshController.cancel()
        self.widgetReloadTask?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        _ = sender
        _ = flag
        UserDefaults.standard.set(false, forKey: Self.hideMenuBarIconKey)
        self.installStatusItem()
        self.refresh(forceWidgetReload: true)
        return false
    }

    func menuWillOpen(_ menu: NSMenu) {
        self.populate(menu)
    }

    private func installStatusItem() {
        guard self.statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.statusItem = item
        self.updateStatusItemTitle()
        self.populate(menu)
    }

    private func removeStatusItem() {
        guard let statusItem else { return }
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
    }

    private func populate(_ menu: NSMenu) {
        self.updateStatusItemTitle()
        menu.removeAllItems()
        menu.addItem(self.disabledItem("Codex"))

        if let snapshot {
            let quota = snapshot.weekly ?? snapshot.session
            let quotaTitle = snapshot.weekly == nil ? "本次剩余" : "本周剩余"
            menu
                .addItem(self
                    .disabledItem("\(quotaTitle)：\(CodexDisplayFormat.precisePercent(quota?.remainingPercent))"))
            menu.addItem(self.disabledItem(CodexDisplayFormat.menuResetTime(quota?.resetsAt)))
            if snapshot.weekly != nil, let session = snapshot.session {
                menu.addItem(self.disabledItem("短周期剩余：\(CodexDisplayFormat.precisePercent(session.remainingPercent))"))
                menu.addItem(self.disabledItem(CodexDisplayFormat.menuResetTime(session.resetsAt)))
            }
            menu.addItem(self.disabledItem("可用重置：\(CodexDisplayFormat.resetCount(snapshot.availableResetCount))"))
            for (title, count) in [
                ("今日", snapshot.tokens.today),
                ("近7天", snapshot.tokens.last7Days),
                ("近30天", snapshot.tokens.last30Days),
                ("累计", snapshot.tokens.lifetime),
            ] {
                menu.addItem(self.disabledItem("\(title) Token：\(CodexDisplayFormat.exactTokenCount(count))"))
            }
            menu.addItem(self.disabledItem("Token 来源：\(snapshot.tokens.source.rawValue)"))
            menu.addItem(self.disabledItem(CodexDisplayFormat.sourceStatus(
                snapshot.codexState,
                fallbackDate: snapshot.updatedAt)))
            if let lastError {
                menu.addItem(self.disabledItem("上次刷新失败：\(lastError)"))
            }
        } else if let lastError {
            menu.addItem(self.disabledItem(lastError))
        } else {
            menu.addItem(self.disabledItem("等待首次刷新"))
        }

        self.addAntigravityUsage(self.snapshot?.antigravity, to: menu)
        menu.addItem(.separator())
        let refreshTitle = self.isRefreshing ? "正在刷新…" : "立即刷新"
        let refresh = NSMenuItem(title: refreshTitle, action: #selector(self.refreshFromMenu), keyEquivalent: "r")
        refresh.target = self
        refresh.isEnabled = !self.isRefreshing
        menu.addItem(refresh)

        let launchAtLogin = NSMenuItem(
            title: "登录时自动启动",
            action: #selector(self.toggleLaunchAtLogin),
            keyEquivalent: "")
        launchAtLogin.target = self
        launchAtLogin.state = Self.launchAtLoginEnabled ? .on : .off
        menu.addItem(launchAtLogin)

        let hide = NSMenuItem(
            title: "隐藏顶部图标（重新打开应用可恢复）",
            action: #selector(self.hideMenuBarIcon),
            keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 Codex 额度", action: #selector(self.quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func addAntigravityUsage(_ usage: CodexSnapshot.AntigravityUsage?, to menu: NSMenu) {
        guard let usage else { return }
        menu.addItem(.separator())
        let status = usage.issue ?? CodexDisplayFormat.sourceStatus(nil, fallbackDate: usage.updatedAt)
        menu.addItem(self.disabledItem("Antigravity · \(status)"))
        if usage.issue == nil, CodexDisplayFormat.isCurrent(nil, fallbackDate: usage.updatedAt) {
            for group in usage.groups {
                for (label, window) in [("5小时", group.session), ("每周", group.weekly)] {
                    guard let window else { continue }
                    let remaining = CodexDisplayFormat.precisePercent(window.remainingPercent)
                    let reset = CodexDisplayFormat.menuResetTime(window.resetsAt)
                    menu.addItem(self.disabledItem("\(group.name) · \(label)剩余 \(remaining) · \(reset)"))
                }
            }
        }
        if let tokens = usage.tokens, tokens.source != .unavailable {
            for (label, count) in [
                ("今日", tokens.today),
                ("近7天", tokens.last7Days),
                ("近30天", tokens.last30Days),
                ("本机累计", tokens.lifetime),
            ] {
                menu.addItem(self.disabledItem("\(label) Token：\(CodexDisplayFormat.exactTokenCount(count))"))
            }
            menu.addItem(self.disabledItem("Token 来源：\(tokens.source.rawValue)（仅本机）"))
        }
    }

    private func updateStatusItemTitle() {
        guard let statusItem = self.statusItem,
              let button = statusItem.button
        else {
            return
        }
        let codex = CodexDisplayFormat.menuBarQuota(self.snapshot)
        let gemini = CodexDisplayFormat.menuBarGeminiWindows(self.snapshot?.antigravity)
        let weekly = CodexDisplayFormat.percent(gemini.weekly?.remainingPercent)
        let session = CodexDisplayFormat.percent(gemini.session?.remainingPercent)
        button.title = "C \(codex) · G \(session)/\(weekly)"
        button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        statusItem.length = NSStatusItem.variableLength

        let codexLabel = if self.snapshot?.weekly != nil {
            "Codex 本周剩余：\(codex)"
        } else if self.snapshot?.session != nil {
            "Codex 单次剩余：\(codex)"
        } else {
            "Codex 剩余额度：等待刷新"
        }
        let geminiWeeklyLabel = "Gemini 本周剩余：\(gemini.weekly == nil ? "暂无数据" : weekly)"
        let geminiSessionLabel = "Gemini 5 小时剩余：\(gemini.session == nil ? "暂无数据" : session)"
        button.toolTip = [codexLabel, geminiSessionLabel, geminiWeeklyLabel].joined(separator: "\n")
        button.setAccessibilityLabel([codexLabel, geminiSessionLabel, geminiWeeklyLabel].joined(separator: "，"))
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func startRefreshTimer() {
        self.refreshTimer?.invalidate()
        self.refreshTimer = Timer.scheduledTimer(
            withTimeInterval: Self.refreshInterval,
            repeats: true)
        { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    private func refresh(forceWidgetReload: Bool = false) {
        self.refreshController.refresh(forceWidgetReload: forceWidgetReload)
    }

    private func restartRefreshAfterStateChange() {
        self.refreshController.restartAfterConfigurationChange()
    }

    @objc
    private func refreshFromMenu() {
        self.refresh(forceWidgetReload: true)
    }

    @objc
    private func toggleLaunchAtLogin() {
        do {
            if Self.launchAtLoginEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            self.lastApplicationError = nil
        } catch {
            self.lastApplicationError = "自动启动设置失败：\(error.localizedDescription)"
        }
        if let menu = self.statusItem?.menu {
            self.populate(menu)
        }
    }

    @objc
    private func hideMenuBarIcon() {
        UserDefaults.standard.set(true, forKey: Self.hideMenuBarIconKey)
        self.removeStatusItem()
    }

    @objc
    private func workspaceDidWake() {
        self.refresh(forceWidgetReload: true)
    }

    @objc
    private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private static var launchAtLoginEnabled: Bool {
        switch SMAppService.mainApp.status {
        case .enabled, .requiresApproval:
            true
        case .notRegistered, .notFound:
            false
        @unknown default:
            false
        }
    }

    private func refreshStateDidChange() {
        self.updateStatusItemTitle()
        if let menu = self.statusItem?.menu {
            self.populate(menu)
        }
    }

    private func scheduleWidgetReload(force: Bool) {
        self.pendingWidgetReloadForce = self.pendingWidgetReloadForce || force
        self.widgetReloadTask?.cancel()
        self.widgetReloadTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            let shouldForce = self.pendingWidgetReloadForce
            self.pendingWidgetReloadForce = false
            self.widgetReloadTask = nil
            self.reloadWidgetIfNeeded(force: shouldForce)
        }
    }

    private func reloadWidgetIfNeeded(force: Bool) {
        let defaults = UserDefaults.standard
        let now = Date()
        let currentBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        guard CodexWidgetConfiguration.shouldRequestHostReload(
            lastReloadAt: defaults.object(forKey: Self.lastWidgetReloadAtKey) as? Date,
            lastReloadBuild: defaults.string(forKey: Self.lastWidgetReloadBuildKey),
            currentBuild: currentBuild,
            now: now,
            force: force)
        else {
            Self.logger.info("跳过重复的 WidgetKit 重载请求")
            return
        }

        WidgetCenter.shared.reloadTimelines(ofKind: CodexWidgetConfiguration.kind)
        defaults.set(now, forKey: Self.lastWidgetReloadAtKey)
        defaults.set(currentBuild, forKey: Self.lastWidgetReloadBuildKey)
        Self.logger.info("已请求刷新 Codex 桌面组件")
    }
}
