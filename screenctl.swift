import AppKit
import CoreGraphics
import Darwin
import Foundation
import MachO

// MARK: - Constants & Exit Codes

private enum ExitCode {
    static let success: Int32 = 0
    static let runtimeError: Int32 = 1
    static let usageError: Int32 = 2
}

private enum Paths {
    static let restorePidFile = "/tmp/screenctl-restore.pid"
    static let restoreLogFile = "/tmp/screenctl-restore.log"
    static let sudoBinary = "/usr/bin/sudo"
    static let pmsetBinary = "/usr/bin/pmset"
    static let coreGraphicsFramework = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
}

private let internalWatchArg = "--internal-watch-restore"
private let internalRestoreOnceArg = "--internal-restore-once"

// MARK: - POSIX Output Helpers

private func writeStdout(_ message: String) {
    var line = message
    if !line.hasSuffix("\n") {
        line.append("\n")
    }
    fputs(line, stdout)
    fflush(stdout)
}

private func writeStderr(_ message: String) {
    var line = message
    if !line.hasSuffix("\n") {
        line.append("\n")
    }
    fputs(line, stderr)
    fflush(stderr)
}

// MARK: - Error Types

private enum ScreenctlError: Error {
    case usage(String)
    case runtime(String)

    var exitCode: Int32 {
        switch self {
        case .usage:
            return ExitCode.usageError
        case .runtime:
            return ExitCode.runtimeError
        }
    }

    var message: String {
        switch self {
        case .usage(let msg), .runtime(let msg):
            return msg
        }
    }
}

// MARK: - CLI Command Model & Parser

private enum BuiltinAction {
    case off(autoRestore: Bool)
    case on
    case toggle(autoRestore: Bool)
}

private enum NoSleepAction {
    case on
    case off
    case toggle
}

private enum Command {
    case builtin(BuiltinAction)
    case nosleep(NoSleepAction)
    case status
    case help
    case internalWatchRestore(CGDirectDisplayID)
    case internalRestoreOnce(CGDirectDisplayID)
}

private let usageText = """
Usage:
  screenctl <command> [action] [options]

Commands:
  (no arguments)                          Show this help message
  builtin <on | off | toggle> [options]   Control MacBook built-in display
                                          - off    : Disable built-in display (requires active external display;
                                                     auto-restore on external disconnect is ON by default)
                                          - on     : Enable built-in display and clean up any restore watcher
                                          - toggle : Toggle built-in display between on and off
  nosleep <on | off | toggle>             Control macOS SleepDisabled via `sudo pmset -a disablesleep`
                                          (system-wide across AC & Battery; independent of `builtin`)
  status                                  Show built-in display, active external displays, and SleepDisabled status
  -h, --help                              Show this help message

Options for `builtin off` / `builtin toggle`:
  --auto-restore                          Explicitly enable one-shot disconnect auto-restore (default)
  --no-auto-restore                       Disable one-shot disconnect auto-restore
"""

private func parseAutoRestoreFlag(_ args: ArraySlice<String>, commandName: String) throws -> Bool {
    var enableExplicit = false
    var disableExplicit = false

    for arg in args {
        switch arg {
        case "--auto-restore":
            enableExplicit = true
        case "--no-auto-restore":
            disableExplicit = true
        default:
            throw ScreenctlError.usage(
                "Error: unknown option '\(arg)' for '\(commandName)'.\n\n\(usageText)"
            )
        }
    }

    if enableExplicit && disableExplicit {
        throw ScreenctlError.usage(
            "Error: '--auto-restore' and '--no-auto-restore' cannot be used together.\n\n\(usageText)"
        )
    }

    return !disableExplicit
}

private func parseArguments(_ rawArgs: [String]) throws -> Command {
    let args = Array(rawArgs.dropFirst())
    guard let first = args.first else {
        return .help
    }

    let rest = args.dropFirst()

    switch first {
    case "-h", "--help":
        guard rest.isEmpty else {
            throw ScreenctlError.usage(
                "Error: unexpected arguments after '\(first)'.\n\n\(usageText)"
            )
        }
        return .help

    case "builtin":
        guard let action = rest.first else {
            throw ScreenctlError.usage(
                "Error: missing action for 'builtin' (expected: on, off, or toggle).\n\n\(usageText)"
            )
        }
        let actionRest = rest.dropFirst()
        switch action {
        case "off":
            let autoRestore = try parseAutoRestoreFlag(actionRest, commandName: "builtin off")
            return .builtin(.off(autoRestore: autoRestore))
        case "on":
            guard actionRest.isEmpty else {
                throw ScreenctlError.usage(
                    "Error: unexpected option '\(actionRest.first!)' for 'builtin on'.\n\n\(usageText)"
                )
            }
            return .builtin(.on)
        case "toggle":
            let autoRestore = try parseAutoRestoreFlag(actionRest, commandName: "builtin toggle")
            return .builtin(.toggle(autoRestore: autoRestore))
        default:
            throw ScreenctlError.usage(
                "Error: invalid builtin action '\(action)' (expected: on, off, or toggle).\n\n\(usageText)"
            )
        }

    case "status":
        guard rest.isEmpty else {
            throw ScreenctlError.usage(
                "Error: unexpected argument '\(rest.first!)' for 'status'.\n\n\(usageText)"
            )
        }
        return .status

    case "nosleep":
        guard let sub = rest.first else {
            throw ScreenctlError.usage(
                "Error: missing action for 'nosleep' (expected: on, off, or toggle).\n\n\(usageText)"
            )
        }
        guard rest.count == 1 else {
            throw ScreenctlError.usage(
                "Error: too many arguments for 'nosleep'.\n\n\(usageText)"
            )
        }
        switch sub {
        case "on":
            return .nosleep(.on)
        case "off":
            return .nosleep(.off)
        case "toggle":
            return .nosleep(.toggle)
        default:
            throw ScreenctlError.usage(
                "Error: invalid nosleep action '\(sub)' (expected: on, off, or toggle).\n\n\(usageText)"
            )
        }

    case "on", "off", "toggle":
        throw ScreenctlError.usage(
            "Error: unknown command '\(first)'. Use 'screenctl builtin \(first)' instead.\n\n\(usageText)"
        )

    case internalWatchArg:
        guard rest.count == 1, let idStr = rest.first, let displayID = UInt32(idStr) else {
            throw ScreenctlError.usage("Error: invalid internal watch arguments.")
        }
        return .internalWatchRestore(displayID)

    case internalRestoreOnceArg:
        guard rest.count == 1, let idStr = rest.first, let displayID = UInt32(idStr) else {
            throw ScreenctlError.usage("Error: invalid internal restore arguments.")
        }
        return .internalRestoreOnce(displayID)

    default:
        throw ScreenctlError.usage(
            "Error: unknown command '\(first)'.\n\n\(usageText)"
        )
    }
}

// MARK: - CoreGraphics Private API Bridge & Display Management

private typealias CGSConfigureDisplayEnabledFn = @convention(c) (
    CGDisplayConfigRef?, CGDirectDisplayID, Bool
) -> CGError

private typealias CGSGetDisplayListFn = @convention(c) (
    UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?
) -> CGError

private struct BuiltinDisplayInfo {
    let id: CGDirectDisplayID
    let isActive: Bool
}

private struct ExternalDisplayInfo {
    let id: CGDirectDisplayID
    let width: Int
    let height: Int
}

private enum DisplayController {
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let cgHandle: UnsafeMutableRawPointer? = dlopen(
        Paths.coreGraphicsFramework,
        RTLD_LAZY | RTLD_NOLOAD
    ) ?? dlopen(Paths.coreGraphicsFramework, RTLD_LAZY)

    private static func resolveSymbol(_ name: String) -> UnsafeMutableRawPointer? {
        if let sym = dlsym(rtldDefault, name) {
            return sym
        }
        if let handle = cgHandle, let sym = dlsym(handle, name) {
            return sym
        }
        return nil
    }

    private static func loadConfigureDisplayEnabled() throws -> CGSConfigureDisplayEnabledFn {
        guard let sym = resolveSymbol("CGSConfigureDisplayEnabled") else {
            throw ScreenctlError.runtime(
                "Error: failed to load private CoreGraphics symbol 'CGSConfigureDisplayEnabled'."
            )
        }
        return unsafeBitCast(sym, to: CGSConfigureDisplayEnabledFn.self)
    }

    private static func loadGetDisplayList() -> CGSGetDisplayListFn? {
        guard let sym = resolveSymbol("CGSGetDisplayList") else {
            return nil
        }
        return unsafeBitCast(sym, to: CGSGetDisplayListFn.self)
    }

    static func onlineDisplayIDs() throws -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        let countErr = CGGetOnlineDisplayList(0, nil, &count)
        guard countErr == .success else {
            throw ScreenctlError.runtime(
                "Error: CGGetOnlineDisplayList failed with CGError(\(countErr.rawValue))."
            )
        }
        guard count > 0 else {
            return []
        }

        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        var actualCount: UInt32 = 0
        let listErr = CGGetOnlineDisplayList(count, &ids, &actualCount)
        guard listErr == .success else {
            throw ScreenctlError.runtime(
                "Error: CGGetOnlineDisplayList failed with CGError(\(listErr.rawValue))."
            )
        }
        return Array(ids.prefix(Int(actualCount)))
    }

    static func activeDisplayIDs() throws -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        let countErr = CGGetActiveDisplayList(0, nil, &count)
        guard countErr == .success else {
            throw ScreenctlError.runtime(
                "Error: CGGetActiveDisplayList failed with CGError(\(countErr.rawValue))."
            )
        }
        guard count > 0 else {
            return []
        }

        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        var actualCount: UInt32 = 0
        let listErr = CGGetActiveDisplayList(count, &ids, &actualCount)
        guard listErr == .success else {
            throw ScreenctlError.runtime(
                "Error: CGGetActiveDisplayList failed with CGError(\(listErr.rawValue))."
            )
        }
        return Array(ids.prefix(Int(actualCount)))
    }

    // CoreGraphics CGDisplayIs* APIs return 0xFFFFFFFF (UInt32.max) as an error sentinel
    // when a display ID is absent from the current display table (e.g. during headless
    // virtual fallback mode). Always compare strictly against == 1 instead of != 0.
    static func isBuiltin(_ id: CGDirectDisplayID) -> Bool {
        id != kCGNullDirectDisplay && CGDisplayIsBuiltin(id) == 1
    }

    static func isOnline(_ id: CGDirectDisplayID) -> Bool {
        id != kCGNullDirectDisplay && CGDisplayIsOnline(id) == 1
    }

    static func isAsleep(_ id: CGDirectDisplayID) -> Bool {
        id != kCGNullDirectDisplay && CGDisplayIsAsleep(id) == 1
    }

    static func isActive(_ id: CGDirectDisplayID) -> Bool {
        guard id != kCGNullDirectDisplay, CGDisplayIsActive(id) == 1 else {
            return false
        }
        if let activeIDs = try? activeDisplayIDs() {
            return activeIDs.contains(id)
        }
        return true
    }

    private static func formatCGFlag(_ value: boolean_t) -> String {
        switch value {
        case 0:
            return "0"
        case 1:
            return "1"
        default:
            return "?(0x\(String(value, radix: 16)))"
        }
    }

    private static func allDisplayIDs() throws -> [CGDirectDisplayID] {
        if let getDisplayList = loadGetDisplayList() {
            var count: UInt32 = 0
            if getDisplayList(0, nil, &count) == .success, count > 0 {
                var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
                var actualCount: UInt32 = 0
                if getDisplayList(count, &ids, &actualCount) == .success {
                    return Array(ids.prefix(Int(actualCount)))
                }
            }
        }
        return try onlineDisplayIDs()
    }

    static func findBuiltinDisplay() throws -> BuiltinDisplayInfo? {
        let allIDs = try allDisplayIDs()
        if let id = allIDs.first(where: { isBuiltin($0) }) {
            return BuiltinDisplayInfo(id: id, isActive: isActive(id))
        }
        let onlineIDs = try onlineDisplayIDs()
        if let id = onlineIDs.first(where: { isBuiltin($0) }) {
            return BuiltinDisplayInfo(id: id, isActive: isActive(id))
        }
        return nil
    }

    // macOS WindowServer creates a headless virtual fallback display ('unkn'/'virt', typically 1920x1080)
    // when all real displays disconnect while the built-in display is disabled.
    private static let headlessVirtualVendorID: UInt32 = 0x756e6b6e // 'unkn'
    private static let headlessVirtualModelID: UInt32 = 0x76697274  // 'virt'

    static func isHeadlessVirtualDisplay(_ id: CGDirectDisplayID) -> Bool {
        CGDisplayVendorNumber(id) == headlessVirtualVendorID
            && CGDisplayModelNumber(id) == headlessVirtualModelID
    }

    static func activeExternalDisplays() throws -> [ExternalDisplayInfo] {
        let onlineIDs = try onlineDisplayIDs()
        return onlineIDs.compactMap { id in
            guard id != kCGNullDirectDisplay else { return nil }
            guard CGDisplayIsBuiltin(id) == 0 else { return nil }
            guard isActive(id) else { return nil }
            guard CGDisplayIsAsleep(id) == 0 else { return nil }
            guard !isHeadlessVirtualDisplay(id) else { return nil }
            let width = CGDisplayPixelsWide(id)
            let height = CGDisplayPixelsHigh(id)
            guard width > 1 && height > 1 else { return nil }
            return ExternalDisplayInfo(id: id, width: width, height: height)
        }
    }

    // External displays physically online and either active or merely in display sleep.
    // Used by the auto-restore watcher so idle display sleep / lock screen does not trigger
    // a false unplug restore while a real external monitor is still connected.
    static func presentExternalDisplays() throws -> [(info: ExternalDisplayInfo, isAsleep: Bool)] {
        let onlineIDs = try onlineDisplayIDs()
        return onlineIDs.compactMap { id in
            guard id != kCGNullDirectDisplay else { return nil }
            guard CGDisplayIsBuiltin(id) == 0 else { return nil }
            guard !isHeadlessVirtualDisplay(id) else { return nil }
            let active = isActive(id)
            let asleep = isAsleep(id)
            guard active || asleep else { return nil }
            let width = CGDisplayPixelsWide(id)
            let height = CGDisplayPixelsHigh(id)
            guard width > 1 && height > 1 else { return nil }
            return (ExternalDisplayInfo(id: id, width: width, height: height), asleep)
        }
    }

    static func describeDisplays() -> String {
        let ids: [CGDirectDisplayID]
        if let all = try? allDisplayIDs(), !all.isEmpty {
            ids = all
        } else if let online = try? onlineDisplayIDs(), !online.isEmpty {
            ids = online
        } else {
            return "none"
        }

        return ids.map { id in
            let builtin = formatCGFlag(CGDisplayIsBuiltin(id))
            let online = formatCGFlag(CGDisplayIsOnline(id))
            let active = formatCGFlag(CGDisplayIsActive(id))
            let asleep = formatCGFlag(CGDisplayIsAsleep(id))
            let width = CGDisplayPixelsWide(id)
            let height = CGDisplayPixelsHigh(id)
            let vendor = CGDisplayVendorNumber(id)
            let model = CGDisplayModelNumber(id)
            let virtualTag = isHeadlessVirtualDisplay(id) ? ",virtualPlaceholder=1" : ""
            return "id=\(id)(b=\(builtin),on=\(online),act=\(active),slp=\(asleep),\(width)x\(height),v=0x\(String(vendor, radix: 16)),m=0x\(String(model, radix: 16))\(virtualTag))"
        }.joined(separator: "; ")
    }

    static func setDisplayEnabled(_ displayID: CGDirectDisplayID, enabled: Bool) throws {
        let configureDisplayEnabled = try loadConfigureDisplayEnabled()

        var config: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&config)
        guard beginErr == .success, let validConfig = config else {
            throw ScreenctlError.runtime(
                "Error: CGBeginDisplayConfiguration failed with CGError(\(beginErr.rawValue))."
            )
        }

        let configureErr = configureDisplayEnabled(validConfig, displayID, enabled)
        guard configureErr == .success else {
            CGCancelDisplayConfiguration(validConfig)
            throw ScreenctlError.runtime(
                "Error: CGSConfigureDisplayEnabled(\(displayID), \(enabled)) failed with CGError(\(configureErr.rawValue))."
            )
        }

        let completeErr = CGCompleteDisplayConfiguration(validConfig, .forSession)
        guard completeErr == .success else {
            throw ScreenctlError.runtime(
                "Error: CGCompleteDisplayConfiguration(.forSession) failed with CGError(\(completeErr.rawValue))."
            )
        }
    }
}

// MARK: - One-Shot Auto-Restore Watcher Management

private enum WatcherManager {
    static func currentExecutablePath() -> String {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        if size > 0 {
            var buffer = [CChar](repeating: 0, count: Int(size))
            if _NSGetExecutablePath(&buffer, &size) == 0 {
                let rawPath = String(cString: buffer)
                return URL(fileURLWithPath: rawPath).standardizedFileURL.resolvingSymlinksInPath().path
            }
        }
        if let path = Bundle.main.executablePath {
            return URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        }
        return CommandLine.arguments[0]
    }

    private static func processPath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else {
            return nil
        }
        return String(cString: buffer)
    }

    private static func isAlive(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    static func isScreenctlWatcherProcess(_ pid: pid_t) -> Bool {
        guard pid > 0, pid != getpid(), isAlive(pid) else {
            return false
        }
        guard let procPath = processPath(for: pid) else {
            return false
        }
        let resolvedProcPath = URL(fileURLWithPath: procPath).standardizedFileURL.resolvingSymlinksInPath().path
        let currentPath = currentExecutablePath()
        if resolvedProcPath == currentPath {
            return true
        }
        return URL(fileURLWithPath: resolvedProcPath).lastPathComponent == "screenctl"
    }

    static func readPidFile() -> pid_t? {
        guard let content = try? String(contentsOfFile: Paths.restorePidFile, encoding: .utf8) else {
            return nil
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int32(trimmed), value > 0 else {
            return nil
        }
        return pid_t(value)
    }

    static func activeWatcherPID() -> pid_t? {
        guard let pid = readPidFile(), isScreenctlWatcherProcess(pid) else {
            return nil
        }
        return pid
    }

    static func removePidFile(ifMatching expectedPID: pid_t? = nil) {
        if let expected = expectedPID {
            guard readPidFile() == expected else {
                return
            }
        }
        _ = unlink(Paths.restorePidFile)
    }

    @discardableResult
    static func cleanupExistingWatcher() -> pid_t? {
        guard let pid = readPidFile() else {
            return nil
        }

        var stoppedPID: pid_t?
        if isScreenctlWatcherProcess(pid) {
            _ = kill(pid, SIGTERM)
            var exited = false
            for _ in 0..<20 {
                usleep(25_000)
                if !isAlive(pid) {
                    exited = true
                    break
                }
            }
            if !exited {
                _ = kill(pid, SIGKILL)
            }
            stoppedPID = pid
        }

        removePidFile(ifMatching: pid)
        return stoppedPID
    }

    static func spawnWatcher(builtinDisplayID: CGDirectDisplayID) throws -> pid_t {
        _ = cleanupExistingWatcher()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: currentExecutablePath())
        process.arguments = [internalWatchArg, String(builtinDisplayID)]

        guard let devNullIn = FileHandle(forReadingAtPath: "/dev/null"),
              let devNullOut = FileHandle(forWritingAtPath: "/dev/null"),
              let devNullErr = FileHandle(forWritingAtPath: "/dev/null")
        else {
            throw ScreenctlError.runtime("Error: failed to open /dev/null for watcher process.")
        }

        process.standardInput = devNullIn
        process.standardOutput = devNullOut
        process.standardError = devNullErr

        do {
            try process.run()
        } catch {
            throw ScreenctlError.runtime(
                "Error: failed to spawn auto-restore watcher process: \(error.localizedDescription)"
            )
        }

        let childPID = process.processIdentifier
        do {
            try "\(childPID)\n".write(
                to: URL(fileURLWithPath: Paths.restorePidFile),
                atomically: true,
                encoding: .utf8
            )
        } catch {
            _ = kill(childPID, SIGTERM)
            throw ScreenctlError.runtime(
                "Error: failed to write watcher PID file '\(Paths.restorePidFile)': \(error.localizedDescription)"
            )
        }

        if !isAlive(childPID) {
            removePidFile(ifMatching: childPID)
        }

        return childPID
    }
}

private final class WatcherLogger {
    private let lock = NSLock()
    private var fd: Int32
    private let pid = getpid()

    init(path: String) {
        self.fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
    }

    deinit {
        close()
    }

    func log(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        guard fd >= 0 else { return }

        var tv = timeval()
        gettimeofday(&tv, nil)
        var sec = tv.tv_sec
        var tmVal = tm()
        localtime_r(&sec, &tmVal)
        let ms = Int(tv.tv_usec / 1000)

        let timestamp = String(
            format: "%04d-%02d-%02d %02d:%02d:%02d.%03d",
            Int(tmVal.tm_year) + 1900,
            Int(tmVal.tm_mon) + 1,
            Int(tmVal.tm_mday),
            Int(tmVal.tm_hour),
            Int(tmVal.tm_min),
            Int(tmVal.tm_sec),
            ms
        )

        let line = "[\(timestamp)] [pid=\(pid)] \(message)\n"
        let bytes = Array(line.utf8)
        bytes.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var written = 0
            while written < rawBuffer.count {
                let result = Darwin.write(self.fd, base.advanced(by: written), rawBuffer.count - written)
                if result > 0 {
                    written += result
                } else if result == -1 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard fd >= 0 else { return }
        _ = Darwin.close(fd)
        fd = -1
    }
}

private func stopApplicationRunLoop() {
    let app = NSApplication.shared
    app.stop(nil)
    if let event = NSEvent.otherEvent(
        with: .applicationDefined,
        location: .zero,
        modifierFlags: [],
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        subtype: 0,
        data1: 0,
        data2: 0
    ) {
        app.postEvent(event, atStart: true)
    }
}

private func handleInternalRestoreOnce(builtinDisplayID: CGDirectDisplayID) -> Int32 {
    let targetID: CGDirectDisplayID
    if let detected = try? DisplayController.findBuiltinDisplay() {
        targetID = detected.id
    } else {
        targetID = builtinDisplayID
    }

    if DisplayController.isActive(targetID) {
        writeStdout("ALREADY_ACTIVE id=\(targetID)")
        return ExitCode.success
    }

    do {
        try DisplayController.setDisplayEnabled(targetID, enabled: true)
    } catch let error as ScreenctlError {
        writeStderr(error.message)
        return ExitCode.runtimeError
    } catch {
        writeStderr("Error: \(error.localizedDescription)")
        return ExitCode.runtimeError
    }

    if DisplayController.isActive(targetID) {
        writeStdout("RESTORED_ACTIVE id=\(targetID)")
        return ExitCode.success
    }

    for _ in 0..<4 {
        usleep(150_000)
        if DisplayController.isActive(targetID) {
            writeStdout("RESTORED_ACTIVE id=\(targetID)")
            return ExitCode.success
        }
    }

    let rawActive = CGDisplayIsActive(targetID)
    writeStderr(
        "ENABLED_BUT_INACTIVE id=\(targetID) cgActive=0x\(String(rawActive, radix: 16)) displays=[\(DisplayController.describeDisplays())]"
    )
    return ExitCode.runtimeError
}

private struct SubprocessRestoreResult {
    let exitCode: Int32
    let timedOut: Bool
    let cancelled: Bool
    let durationSeconds: Double
    let launchError: String?
    let stdout: String
    let stderr: String
}

private final class SubprocessTracker {
    private let lock = NSLock()
    private var cancelled = false
    private var currentProcess: Process?

    func registerAndRun(_ process: Process) throws -> Bool {
        lock.lock()
        if cancelled {
            lock.unlock()
            return false
        }
        currentProcess = process
        lock.unlock()

        do {
            try process.run()
        } catch {
            clear(process)
            throw error
        }

        lock.lock()
        let wasCancelled = cancelled
        lock.unlock()

        if wasCancelled {
            terminateProcess(process)
            clear(process)
            return false
        }
        return true
    }

    func clear(_ process: Process) {
        lock.lock()
        if currentProcess === process {
            currentProcess = nil
        }
        lock.unlock()
    }

    func cancelAll() {
        lock.lock()
        cancelled = true
        let proc = currentProcess
        lock.unlock()

        if let proc = proc {
            terminateProcess(proc)
        }
    }

    private func terminateProcess(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        if pid > 0 {
            usleep(50_000)
            if process.isRunning {
                _ = kill(pid, SIGKILL)
            }
        }
    }
}

private func runRestoreSubprocess(
    targetID: CGDirectDisplayID,
    timeoutSeconds: Int,
    tracker: SubprocessTracker
) -> SubprocessRestoreResult {
    let startTime = CFAbsoluteTimeGetCurrent()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: WatcherManager.currentExecutablePath())
    process.arguments = [internalRestoreOnceArg, String(targetID)]

    let devNullIn = FileHandle(forReadingAtPath: "/dev/null")
    if let devNullIn = devNullIn {
        process.standardInput = devNullIn
    }

    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    let dataLock = NSLock()
    var stdoutData = Data()
    var stderrData = Data()

    stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
        let chunk = handle.availableData
        guard !chunk.isEmpty else { return }
        dataLock.lock()
        stdoutData.append(chunk)
        dataLock.unlock()
    }

    stderrPipe.fileHandleForReading.readabilityHandler = { handle in
        let chunk = handle.availableData
        guard !chunk.isEmpty else { return }
        dataLock.lock()
        stderrData.append(chunk)
        dataLock.unlock()
    }

    let done = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in
        done.signal()
    }

    defer {
        tracker.clear(process)
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()
        try? devNullIn?.close()
    }

    do {
        let started = try tracker.registerAndRun(process)
        if !started {
            return SubprocessRestoreResult(
                exitCode: ExitCode.runtimeError,
                timedOut: false,
                cancelled: true,
                durationSeconds: CFAbsoluteTimeGetCurrent() - startTime,
                launchError: nil,
                stdout: "",
                stderr: ""
            )
        }
    } catch {
        return SubprocessRestoreResult(
            exitCode: ExitCode.runtimeError,
            timedOut: false,
            cancelled: false,
            durationSeconds: CFAbsoluteTimeGetCurrent() - startTime,
            launchError: error.localizedDescription,
            stdout: "",
            stderr: ""
        )
    }

    var timedOut = false
    if done.wait(timeout: .now() + .seconds(timeoutSeconds)) == .timedOut {
        timedOut = true
        process.terminate()
        if done.wait(timeout: .now() + .milliseconds(300)) == .timedOut, process.isRunning {
            _ = kill(process.processIdentifier, SIGKILL)
            _ = done.wait(timeout: .now() + .milliseconds(200))
        }
    }

    stdoutPipe.fileHandleForReading.readabilityHandler = nil
    stderrPipe.fileHandleForReading.readabilityHandler = nil

    if !timedOut {
        let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        dataLock.lock()
        stdoutData.append(remainingOut)
        stderrData.append(remainingErr)
        dataLock.unlock()
    }

    dataLock.lock()
    let outText = String(data: stdoutData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let errText = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    dataLock.unlock()

    let exitCode = timedOut ? ExitCode.runtimeError : process.terminationStatus
    return SubprocessRestoreResult(
        exitCode: exitCode,
        timedOut: timedOut,
        cancelled: false,
        durationSeconds: CFAbsoluteTimeGetCurrent() - startTime,
        launchError: nil,
        stdout: outText,
        stderr: errText
    )
}

private final class RestoreWatcherState {
    private let builtinDisplayID: CGDirectDisplayID
    private let logger: WatcherLogger
    private let subprocessTracker = SubprocessTracker()
    private let maxFastRetries = 5
    private var stopped = false
    private var attemptInFlight = false
    private var attemptNumber = 0
    private var fastRetryCount = 0
    private var lastStandbySummary: String?

    init(builtinDisplayID: CGDirectDisplayID, logger: WatcherLogger) {
        self.builtinDisplayID = builtinDisplayID
        self.logger = logger
    }

    func requestStop(reason: String) {
        guard !stopped else { return }
        stopped = true
        logger.log("stopping watcher (reason=\(reason))")
        subprocessTracker.cancelAll()
        stopApplicationRunLoop()
    }

    private func formatPresentExternals(_ externals: [(info: ExternalDisplayInfo, isAsleep: Bool)]) -> String {
        let detail = externals.map { item in
            let suffix = item.isAsleep ? ", asleep" : ""
            return "\(item.info.id) [\(item.info.width)x\(item.info.height)\(suffix)]"
        }.joined(separator: ", ")
        return "\(externals.count) present (IDs: \(detail))"
    }

    func evaluate(trigger: String) {
        guard !stopped else { return }

        if attemptInFlight {
            if trigger != "timer" {
                logger.log("trigger=\(trigger) skipped (restore attempt in flight)")
            }
            return
        }

        let currentBuiltin = try? DisplayController.findBuiltinDisplay()
        let targetID = currentBuiltin?.id ?? builtinDisplayID
        let builtinActive = currentBuiltin?.isActive ?? DisplayController.isActive(targetID)

        if builtinActive {
            logger.log("trigger=\(trigger) builtin ID \(targetID) is already active; displays=[\(DisplayController.describeDisplays())]")
            requestStop(reason: "builtin-already-active")
            return
        }

        let presentExternals: [(info: ExternalDisplayInfo, isAsleep: Bool)]
        do {
            presentExternals = try DisplayController.presentExternalDisplays()
        } catch let error as ScreenctlError {
            logger.log("trigger=\(trigger) presentExternalDisplays failed (\(error.message)); treating as 0 externals for safety")
            presentExternals = []
        } catch {
            logger.log("trigger=\(trigger) presentExternalDisplays failed (\(error.localizedDescription)); treating as 0 externals for safety")
            presentExternals = []
        }

        if !presentExternals.isEmpty {
            fastRetryCount = 0
            let summary = formatPresentExternals(presentExternals)
            if trigger != "timer" || summary != lastStandbySummary {
                lastStandbySummary = summary
                logger.log("trigger=\(trigger) standby: builtin ID \(targetID) inactive, externals=\(summary), displays=[\(DisplayController.describeDisplays())]")
            }
            return
        }

        lastStandbySummary = nil
        attemptInFlight = true
        attemptNumber += 1
        let currentAttempt = attemptNumber

        logger.log(
            "trigger=\(trigger) attempt #\(currentAttempt): 0 present real externals; displays=[\(DisplayController.describeDisplays())]; dispatching fresh restore subprocess (--internal-restore-once \(targetID))"
        )

        let tracker = subprocessTracker
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = runRestoreSubprocess(targetID: targetID, timeoutSeconds: 12, tracker: tracker)
            DispatchQueue.main.async {
                guard let self = self, !self.stopped else { return }
                self.handleSubprocessResult(result, targetID: targetID, attempt: currentAttempt)
            }
        }
    }

    private func handleSubprocessResult(
        _ result: SubprocessRestoreResult,
        targetID: CGDirectDisplayID,
        attempt: Int
    ) {
        let launchNote = result.launchError.map { " launchError=\($0)" } ?? ""
        let durationMs = Int(result.durationSeconds * 1000.0)
        logger.log(
            "attempt #\(attempt) subprocess finished (\(durationMs)ms): exit=\(result.exitCode) timedOut=\(result.timedOut) cancelled=\(result.cancelled)\(launchNote) stdout='\(result.stdout)' stderr='\(result.stderr)'"
        )

        let subprocessVerifiedActive = result.launchError == nil
            && !result.timedOut
            && !result.cancelled
            && result.exitCode == ExitCode.success
            && (result.stdout.contains("RESTORED_ACTIVE") || result.stdout.contains("ALREADY_ACTIVE"))

        if subprocessVerifiedActive {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
                guard let self = self, !self.stopped else { return }
                self.attemptInFlight = false
                let inProcessActive = DisplayController.isActive(targetID)
                self.logger.log(
                    "attempt #\(attempt) post-subprocess verification (250ms): inProcessActive=\(inProcessActive), displays=[\(DisplayController.describeDisplays())]"
                )
                self.requestStop(
                    reason: inProcessActive ? "restored-subprocess-verified" : "restored-subprocess-confirmed"
                )
            }
            return
        }

        attemptInFlight = false

        if DisplayController.isActive(targetID) {
            logger.log("attempt #\(attempt) builtin ID \(targetID) became active in-process")
            requestStop(reason: "restored-detected-in-process")
            return
        }

        let isLongWaitError = result.timedOut
            || result.durationSeconds >= 2.0
            || result.stderr.contains("CGError(1014)")

        if isLongWaitError {
            logger.log("attempt #\(attempt) encountered slow/reconfig-busy failure; deferring next retry to 2s timer or wake/reconfig event")
            return
        }

        if fastRetryCount < maxFastRetries {
            fastRetryCount += 1
            let retryIndex = fastRetryCount
            logger.log("attempt #\(attempt) builtin ID \(targetID) still inactive; scheduling fast retry \(retryIndex)/\(maxFastRetries) in 350ms")
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) { [weak self] in
                self?.evaluate(trigger: "fast-retry-\(retryIndex)")
            }
        } else {
            logger.log("attempt #\(attempt) fast retries exhausted (\(maxFastRetries)/\(maxFastRetries)); keeping watcher alive for 2s timer retries")
        }
    }
}

private func displayReconfigurationCallback(
    _ display: CGDirectDisplayID,
    _ flags: CGDisplayChangeSummaryFlags,
    _ userInfo: UnsafeMutableRawPointer?
) {
    guard !flags.contains(.beginConfigurationFlag), let userInfo = userInfo else {
        return
    }
    let state = Unmanaged<RestoreWatcherState>.fromOpaque(userInfo).takeUnretainedValue()
    let rawFlags = flags.rawValue
    DispatchQueue.main.async {
        state.evaluate(trigger: "cg-reconfig(display=\(display),flags=0x\(String(rawFlags, radix: 16)))")
    }
}

private func runAutoRestoreWatcher(builtinDisplayID: CGDirectDisplayID) -> Int32 {
    _ = setsid()
    signal(SIGHUP, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    signal(SIGINT, SIG_IGN)

    let logger = WatcherLogger(path: Paths.restoreLogFile)
    logger.log("watcher starting (target builtinDisplayID=\(builtinDisplayID), displays=[\(DisplayController.describeDisplays())])")

    let activityToken = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiatedAllowingIdleSystemSleep],
        reason: "Monitor external display disconnect for one-shot built-in display restore"
    )

    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    _ = CGMainDisplayID()

    let state = RestoreWatcherState(builtinDisplayID: builtinDisplayID, logger: logger)
    let statePtr = Unmanaged.passUnretained(state).toOpaque()

    let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    termSource.setEventHandler {
        state.requestStop(reason: "signal:SIGTERM")
    }
    termSource.resume()

    let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    intSource.setEventHandler {
        state.requestStop(reason: "signal:SIGINT")
    }
    intSource.resume()

    let regErr = CGDisplayRegisterReconfigurationCallback(displayReconfigurationCallback, statePtr)
    if regErr != .success {
        logger.log("warning: CGDisplayRegisterReconfigurationCallback returned CGError(\(regErr.rawValue))")
    }

    let screenParamsObserver = NotificationCenter.default.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification,
        object: nil,
        queue: .main
    ) { _ in
        state.evaluate(trigger: "screen-params")
    }

    let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didWakeNotification,
        object: nil,
        queue: .main
    ) { _ in
        state.evaluate(trigger: "system-wake")
    }

    let screensWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.screensDidWakeNotification,
        object: nil,
        queue: .main
    ) { _ in
        state.evaluate(trigger: "screens-wake")
    }

    let backupTimer = Timer(timeInterval: 2.0, repeats: true) { _ in
        state.evaluate(trigger: "timer")
    }
    backupTimer.tolerance = 0.2
    RunLoop.main.add(backupTimer, forMode: .common)

    defer {
        backupTimer.invalidate()
        NotificationCenter.default.removeObserver(screenParamsObserver)
        NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        NSWorkspace.shared.notificationCenter.removeObserver(screensWakeObserver)
        if regErr == .success {
            CGDisplayRemoveReconfigurationCallback(displayReconfigurationCallback, statePtr)
        }
        termSource.cancel()
        intSource.cancel()
        ProcessInfo.processInfo.endActivity(activityToken)
        WatcherManager.removePidFile(ifMatching: getpid())
        logger.log("watcher exited cleanly")
        logger.close()
    }

    DispatchQueue.main.async {
        state.evaluate(trigger: "startup")
    }

    app.run()
    return ExitCode.success
}

// MARK: - Power & pmset Control

private enum PowerSource: String {
    case ac = "AC Power"
    case battery = "Battery Power"
    case unknown = "Unknown"
}

private enum PowerController {
    private static func runCaptured(executable: String, arguments: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let lock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            lock.lock()
            stdoutData.append(chunk)
            lock.unlock()
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            lock.lock()
            stderrData.append(chunk)
            lock.unlock()
        }

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw ScreenctlError.runtime(
                "Error: failed to execute '\(executable)': \(error.localizedDescription)"
            )
        }

        process.waitUntilExit()
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil

        let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        lock.lock()
        stdoutData.append(remainingOut)
        stderrData.append(remainingErr)
        lock.unlock()

        let outText = String(data: stdoutData, encoding: .utf8) ?? ""
        let errText = String(data: stderrData, encoding: .utf8) ?? ""
        return (process.terminationStatus, outText, errText)
    }

    static func parseSleepDisabled(from output: String) -> Bool? {
        var inSystemWideSection = false
        var fallbackValue: Bool?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let isIndented = line.first == " " || line.first == "\t"
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if !isIndented && trimmed.hasSuffix(":") {
                inSystemWideSection = (trimmed == "System-wide power settings:")
                continue
            }

            let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if tokens.count >= 2 && tokens[0] == "SleepDisabled" {
                let parsed: Bool?
                switch tokens[1] {
                case "1":
                    parsed = true
                case "0":
                    parsed = false
                default:
                    parsed = nil
                }
                if let value = parsed {
                    if inSystemWideSection {
                        return value
                    }
                    fallbackValue = value
                }
            }
        }

        return fallbackValue
    }

    static func readSleepDisabled() throws -> Bool {
        let result = try runCaptured(executable: Paths.pmsetBinary, arguments: ["-g"])
        guard result.status == 0 else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ScreenctlError.runtime(
                "Error: '\(Paths.pmsetBinary) -g' exited with code \(result.status)\(detail.isEmpty ? "" : ": \(detail)")."
            )
        }
        guard let value = parseSleepDisabled(from: result.stdout) else {
            throw ScreenctlError.runtime(
                "Error: unable to parse 'SleepDisabled' from '\(Paths.pmsetBinary) -g' output."
            )
        }
        return value
    }

    static func readPowerSource() -> PowerSource {
        guard let result = try? runCaptured(executable: Paths.pmsetBinary, arguments: ["-g", "ps"]),
              result.status == 0
        else {
            return .unknown
        }
        if result.stdout.contains("'AC Power'") {
            return .ac
        }
        if result.stdout.contains("'Battery Power'") {
            return .battery
        }
        return .unknown
    }

    static func setSleepDisabled(_ enabled: Bool) throws {
        let valueArg = enabled ? "1" : "0"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Paths.sudoBinary)
        process.arguments = [Paths.pmsetBinary, "-a", "disablesleep", valueArg]
        process.standardInput = FileHandle.standardInput
        process.standardOutput = FileHandle.standardOutput
        process.standardError = FileHandle.standardError

        do {
            try process.run()
        } catch {
            throw ScreenctlError.runtime(
                "Error: failed to invoke '\(Paths.sudoBinary)': \(error.localizedDescription)"
            )
        }

        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ScreenctlError.runtime(
                "Error: 'sudo \(Paths.pmsetBinary) -a disablesleep \(valueArg)' failed with exit code \(process.terminationStatus)."
            )
        }
    }
}

// MARK: - Command Handlers

private func formatExternalDisplays(_ externals: [ExternalDisplayInfo]) -> String {
    if externals.isEmpty {
        return "0 active"
    }
    let detail = externals.map { "\($0.id) [\($0.width)x\($0.height)]" }.joined(separator: ", ")
    return "\(externals.count) active (IDs: \(detail))"
}

private func handleOff(autoRestore: Bool) throws {
    guard let builtin = try DisplayController.findBuiltinDisplay() else {
        throw ScreenctlError.runtime("Error: no built-in display detected on this Mac.")
    }

    let externals = try DisplayController.activeExternalDisplays()
    guard !externals.isEmpty else {
        throw ScreenctlError.runtime(
            "Error: refused to disable built-in display (ID \(builtin.id)) because no active external display is connected."
        )
    }

    let wasActive = builtin.isActive
    if wasActive {
        try DisplayController.setDisplayEnabled(builtin.id, enabled: false)
    }

    if autoRestore {
        do {
            let watcherPID = try WatcherManager.spawnWatcher(builtinDisplayID: builtin.id)
            let prefix = wasActive
                ? "Built-in display (ID \(builtin.id)) disabled."
                : "Built-in display (ID \(builtin.id)) is already disabled."
            writeStdout("\(prefix) External: \(formatExternalDisplays(externals)). Auto-restore watcher active (PID \(watcherPID)).")
        } catch {
            if wasActive {
                _ = try? DisplayController.setDisplayEnabled(builtin.id, enabled: true)
                let detail = (error as? ScreenctlError)?.message ?? error.localizedDescription
                throw ScreenctlError.runtime(
                    "\(detail)\nRolled back: built-in display (ID \(builtin.id)) has been re-enabled for safety."
                )
            }
            throw error
        }
    } else {
        _ = WatcherManager.cleanupExistingWatcher()
        let prefix = wasActive
            ? "Built-in display (ID \(builtin.id)) disabled."
            : "Built-in display (ID \(builtin.id)) is already disabled."
        writeStdout("\(prefix) External: \(formatExternalDisplays(externals)). Auto-restore disabled (--no-auto-restore).")
    }
}

private func handleOn() throws {
    let stoppedPID = WatcherManager.cleanupExistingWatcher()

    guard let builtin = try DisplayController.findBuiltinDisplay() else {
        throw ScreenctlError.runtime("Error: no built-in display detected on this Mac.")
    }

    let watcherNote = stoppedPID.map { " Stopped auto-restore watcher (PID \($0))." } ?? ""
    if builtin.isActive {
        writeStdout("Built-in display (ID \(builtin.id)) is already active.\(watcherNote)")
        return
    }

    try DisplayController.setDisplayEnabled(builtin.id, enabled: true)
    writeStdout("Built-in display (ID \(builtin.id)) enabled.\(watcherNote)")
}

private func handleToggle(autoRestore: Bool) throws {
    guard let builtin = try DisplayController.findBuiltinDisplay() else {
        throw ScreenctlError.runtime("Error: no built-in display detected on this Mac.")
    }

    if builtin.isActive {
        try handleOff(autoRestore: autoRestore)
    } else {
        try handleOn()
    }
}

private func handleNoSleep(_ action: NoSleepAction) throws {
    let targetEnabled: Bool
    switch action {
    case .on:
        targetEnabled = true
    case .off:
        targetEnabled = false
    case .toggle:
        let current = try PowerController.readSleepDisabled()
        targetEnabled = !current
    }

    try PowerController.setSleepDisabled(targetEnabled)

    if targetEnabled {
        let powerSource = PowerController.readPowerSource()
        writeStdout("NoSleep enabled (SleepDisabled = 1, Power: \(powerSource.rawValue)).")
        writeStdout("Notice: macOS SleepDisabled is system-wide (applies to both AC and Battery). Run 'screenctl nosleep off' before unplugging or placing your MacBook in a bag to prevent overheating.")
        if powerSource == .battery {
            writeStdout("WARNING: Currently running on Battery Power! Closing the lid will keep the Mac awake, drain the battery, and generate heat.")
        }
        if let builtin = try? DisplayController.findBuiltinDisplay(),
           !builtin.isActive,
           WatcherManager.activeWatcherPID() == nil
        {
            writeStdout("WARNING: Built-in display (ID \(builtin.id)) is currently disabled without auto-restore. Run 'screenctl builtin on' before unplugging your external display to avoid a black screen.")
        }
    } else {
        writeStdout("NoSleep disabled; normal sleep behavior restored (SleepDisabled = 0).")
    }
}

private func handleStatus() throws {
    let builtin = try DisplayController.findBuiltinDisplay()
    let externals = try DisplayController.activeExternalDisplays()
    let sleepDisabled = try PowerController.readSleepDisabled()
    let powerSource = PowerController.readPowerSource()
    let watcherPID = WatcherManager.activeWatcherPID()

    if let builtin = builtin {
        let stateLabel = builtin.isActive ? "active" : "inactive"
        writeStdout("Built-in Display : ID \(builtin.id) (\(stateLabel))")
    } else {
        writeStdout("Built-in Display : none detected")
    }

    writeStdout("External Displays: \(formatExternalDisplays(externals))")

    if let pid = watcherPID {
        writeStdout("Auto-Restore     : active (PID \(pid))")
    } else {
        writeStdout("Auto-Restore     : inactive")
    }

    let noSleepState = sleepDisabled ? "on" : "off"
    let sleepVal = sleepDisabled ? 1 : 0
    let globalWarn = sleepDisabled ? " [WARNING: system-wide]" : ""
    writeStdout("NoSleep          : \(noSleepState) (SleepDisabled=\(sleepVal), Power: \(powerSource.rawValue))\(globalWarn)")
}

// MARK: - Entry Point

private func main() -> Int32 {
    do {
        let command = try parseArguments(CommandLine.arguments)
        switch command {
        case .help:
            writeStdout(usageText)
            return ExitCode.success
        case .builtin(let action):
            switch action {
            case .off(let autoRestore):
                try handleOff(autoRestore: autoRestore)
            case .on:
                try handleOn()
            case .toggle(let autoRestore):
                try handleToggle(autoRestore: autoRestore)
            }
            return ExitCode.success
        case .nosleep(let action):
            try handleNoSleep(action)
            return ExitCode.success
        case .status:
            try handleStatus()
            return ExitCode.success
        case .internalWatchRestore(let displayID):
            return runAutoRestoreWatcher(builtinDisplayID: displayID)
        case .internalRestoreOnce(let displayID):
            return handleInternalRestoreOnce(builtinDisplayID: displayID)
        }
    } catch let error as ScreenctlError {
        writeStderr(error.message)
        return error.exitCode
    } catch {
        writeStderr("Error: \(error.localizedDescription)")
        return ExitCode.runtimeError
    }
}

exit(main())
