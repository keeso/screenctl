import AppKit
import Combine
import ServiceManagement
import SwiftUI

@main
enum ScreenCtl {
    @MainActor static func main() {
        RestoreTask.runIfRequested()
        let app = NSApplication.shared
        if let identifier = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: {
               $0.processIdentifier != getpid() && $0.isFinishedLaunching && !$0.isTerminated
           }) { return }

        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    let display = DisplayModel()
    let power = PowerModel()
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published private(set) var loginError: String?
    @Published private(set) var quitting = false

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var observations = Set<AnyCancellable>()
    private var events: SystemEvents?

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        let controller = NSHostingController(rootView: ControlPanel(app: self, display: display, power: power))
        // The popover has one sizing path. Avoid synchronous layout feedback
        // from hosting constraints while an inactive panel receives its first click.
        controller.sizingOptions = []
        popover.contentViewController = controller
        popover.contentSize = controller.sizeThatFits(in: NSSize(
            width: ControlPanel.width, height: .greatestFiniteMagnitude
        ))
        popover.behavior = .transient

        power.$disabled.combineLatest(power.$source, display.$managedID)
            .sink { [weak self] disabled, source, target in
                self?.updateIcon(disabled: disabled, source: source, monitoring: target != nil)
            }
            .store(in: &observations)
        events = SystemEvents(
            display: { [weak self] in self?.display.refresh() },
            power: { [weak self] in self?.refreshPower() },
            wake: { [weak self] in self?.refresh() }
        )
        refresh()
    }

    private func updateIcon(disabled: Bool?, source: PowerSource, monitoring: Bool) {
        let symbol: String
        let title: String
        if disabled == true {
            symbol = "cup.and.saucer.fill"
            title = "合盖防休眠已开启 · " + source.rawValue
        } else if disabled == nil {
            symbol = "questionmark.circle"
            title = "防休眠状态未知"
        } else {
            symbol = monitoring ? "display" : "laptopcomputer"
            title = monitoring ? "内置屏已关闭" : "正常休眠"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        image?.isTemplate = true
        item.button?.image = image
        item.button?.contentTintColor = disabled == true && source == .battery ? .systemOrange : nil
        item.button?.toolTip = "ScreenCtl · " + title
    }

    func refresh(clearFeedback: Bool = false) {
        guard !quitting else { return }
        if clearFeedback {
            power.clearFeedback()
            loginError = nil
        }
        display.refresh()
        loginStatus = SMAppService.mainApp.status
        refreshPower()
    }

    private func refreshPower() {
        power.refreshSource()
        Task {
            guard !quitting, !power.changing else { return }
            await power.refresh()
        }
    }

    func resizePanel(to size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let measured = NSSize(width: ceil(size.width), height: ceil(size.height))
        DispatchQueue.main.async { [weak self] in
            guard let self, self.popover.contentSize != measured else { return }
            self.popover.contentSize = measured
        }
    }

    private func activateApp() {
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func togglePanel() {
        guard let button = item.button, !quitting else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            refresh()
            activateApp()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func setLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginError = "登录项更新失败。请确认已安装到应用程序目录。\n" + error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
        if loginStatus == .requiresApproval { loginError = nil }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitting { return .terminateLater }
        if power.changing || display.busy {
            alert("请稍后退出", "正在切换显示或电源状态，请等待操作完成。").runModal()
            return .terminateCancel
        }
        quitting = true
        popover.performClose(nil)
        Task {
            let allowed = await confirmQuit()
            if !allowed { quitting = false }
            sender.reply(toApplicationShouldTerminate: allowed)
        }
        return .terminateLater
    }

    private func confirmQuit() async -> Bool {
        let disabled = await power.refresh()
        var resetPower = false
        if disabled != false {
            let prompt = alert(
                disabled == true ? "合盖防休眠仍然开启" : "无法确认合盖防休眠状态",
                "退出后系统设置仍会保留。合盖装包前请确认已恢复正常休眠，以免过热。"
            )
            prompt.addButton(withTitle: "恢复休眠并退出")
            prompt.addButton(withTitle: "取消")
            prompt.addButton(withTitle: "保留设置并退出")
            let choice = prompt.runModal()
            guard choice == .alertFirstButtonReturn || choice == .alertThirdButtonReturn else {
                return false
            }
            resetPower = choice == .alertFirstButtonReturn
        }

        if display.managedID != nil {
            guard await display.restore() else {
                alert("已取消退出", display.error ?? "内置屏正在恢复，请稍后重试。").runModal()
                return false
            }
        }
        if resetPower {
            guard await power.setDisabled(false) else {
                alert("已取消退出", power.error ?? "请确认系统防休眠状态。").runModal()
                return false
            }
        }
        return true
    }

    private func alert(_ title: String, _ detail: String) -> NSAlert {
        activateApp()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        return alert
    }

    func applicationWillTerminate(_ notification: Notification) {
        events?.stop()
        NSStatusBar.system.removeStatusItem(item)
    }
}
