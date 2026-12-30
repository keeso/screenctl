import AppKit
import Combine

@MainActor
final class DisplayModel: NSObject, ObservableObject {
    @Published private(set) var screen = ScreenSnapshot()
    @Published private(set) var managedID: CGDirectDisplayID?
    @Published private(set) var autoRestore = true
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var readingFailed = false

    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var retryCount = 0
    private var retryAfter = Date.distantPast
    private var retry: Task<Void, Never>?

    var canToggle: Bool {
        guard !busy, DisplayController.canConfigure else { return false }
        if managedID != nil { return true }
        return !readingFailed && screen.builtinID != nil &&
            (!screen.builtinActive || !screen.activeExternals.isEmpty)
    }

    var hint: String {
        if !DisplayController.canConfigure { return "此系统缺少内置屏控制接口" }
        if busy { return managedID == nil && screen.builtinActive ? "正在关闭…" : "正在恢复…" }
        if managedID != nil { return autoRestore ? "正在监测外接屏" : "拔线前请手动恢复" }
        if readingFailed { return "状态未知" }
        if screen.builtinID == nil { return "未检测到内置屏" }
        if !screen.builtinActive { return "已关闭" }
        return screen.activeExternals.isEmpty ? "关屏前需连接并唤醒外接屏" : "已开启"
    }

    func setProtection(_ enabled: Bool) {
        guard managedID == nil, !busy else { return }
        autoRestore = enabled
    }

    func refresh() {
        guard !busy else { return }
        do {
            let snapshot = try DisplayController.snapshot(fallbackID: managedID)
            if readingFailed { error = nil }
            readingFailed = false
            screen = snapshot
        } catch {
            readingFailed = true
            self.error = error.localizedDescription
            // With an outstanding disable request, prefer a usable screen to a black one.
            screen = ScreenSnapshot(builtinID: managedID)
        }
        guard let id = managedID else { return }
        switch screen.protectionAction(autoRestore: autoRestore) {
        case .finish:
            endProtection()
        case .wait:
            resetRetry()
        case .restore:
            guard Date() >= retryAfter else { return }
            Task { [weak self] in
                guard let self, self.managedID == id, !self.busy,
                      self.screen.protectionAction(autoRestore: self.autoRestore) == .restore,
                      Date() >= self.retryAfter else { return }
                await self.restore(automatic: true)
            }
        }
    }

    func toggle(_ enabled: Bool) async {
        guard canToggle else { return }
        if enabled {
            guard !screen.builtinActive else { return }
            await restore()
            return
        }
        guard screen.builtinActive, managedID == nil else { return }
        busy = true
        error = nil
        do {
            let id = try await Task.detached { try DisplayController.disableBuiltin() }.value
            beginProtection(id)
            // Allow WindowServer to publish the new configuration before observing it.
            try? await Task.sleep(nanoseconds: 250_000_000)
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
        let submitted = managedID != nil
        refresh()
        if submitted && screen.builtinActive {
            error = "内置屏仍在使用，请检查外接屏连接。"
        }
    }

    @discardableResult
    func restore(automatic: Bool = false) async -> Bool {
        guard !busy, let id = managedID ?? screen.builtinID else { return false }
        busy = true
        error = nil
        let started = Date()
        let result = await Task.detached { Result { try RestoreTask.restore(id) } }.value
        try? await Task.sleep(nanoseconds: 250_000_000)
        busy = false
        if case .failure(let failure) = result, !DisplayController.isActive(id) {
            error = failure.localizedDescription
            if managedID != nil && autoRestore {
                scheduleRetry(quick: automatic && Date().timeIntervalSince(started) < 2)
            }
            refresh()
            return managedID == nil && screen.builtinActive
        }
        // The short-lived process has its own display connection and verified activation.
        endProtection()
        refresh()
        return true
    }

    private func beginProtection(_ id: CGDirectDisplayID) {
        managedID = id
        if autoRestore {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Restore the built-in screen after disconnecting the last display"
            )
        }
        let timer = Timer(timeInterval: 2, target: self, selector: #selector(tick(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func tick(_ timer: Timer) { refresh() }

    private func endProtection() {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        managedID = nil
        autoRestore = true
        error = nil
        resetRetry()
    }

    private func scheduleRetry(quick: Bool) {
        retry?.cancel()
        let delay = quick && retryCount < 5 ? 0.35 : 2.0
        retryCount += 1
        retryAfter = Date().addingTimeInterval(delay)
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if !Task.isCancelled { self?.refresh() }
        }
    }

    private func resetRetry() {
        retry?.cancel()
        retry = nil
        retryCount = 0
        retryAfter = .distantPast
    }
}
