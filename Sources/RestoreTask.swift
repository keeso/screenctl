import Darwin
import Foundation

/// Use a fresh WindowServer connection during reconfiguration. Never start a
/// second status item or an independent watcher, and never accept a disable request.
enum RestoreTask {
    private static let targetKey = "SCREENCTL_RESTORE_ID"

    static func runIfRequested() {
        guard let raw = ProcessInfo.processInfo.environment[targetKey] else { return }
        guard let fallback = UInt32(raw), fallback > 0 else { exit(EXIT_FAILURE) }
        let id = DisplayController.builtinID() ?? fallback
        do {
            try DisplayController.enableBuiltin(id)
            for _ in 0..<6 {
                if DisplayController.isActive(id) { exit(EXIT_SUCCESS) }
                usleep(150_000)
            }
        } catch {
            NSLog("ScreenCtl: %@", error.localizedDescription)
        }
        exit(EXIT_FAILURE)
    }

    /// Called off the main thread. The caller serializes automatic and manual requests.
    static func restore(_ id: UInt32) throws {
        guard let url = Bundle.main.executableURL else {
            throw ScreenError("找不到恢复程序，请重新连接外接屏。")
        }
        let child = Process()
        child.executableURL = url
        var environment = ProcessInfo.processInfo.environment
        environment[targetKey] = String(id)
        child.environment = environment
        child.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in finished.signal() }
        try child.run()
        if finished.wait(timeout: .now() + 12) == .timedOut {
            if child.isRunning { child.terminate() }
            if finished.wait(timeout: .now() + 0.3) == .timedOut, child.isRunning {
                kill(child.processIdentifier, SIGKILL)
                child.waitUntilExit()
            }
            throw ScreenError("恢复超时，请检查屏幕连接。")
        }
        guard child.terminationReason == .exit, child.terminationStatus == EXIT_SUCCESS else {
            throw ScreenError("尚未确认内置屏恢复，请重试或重新连接外接屏。")
        }
    }
}
