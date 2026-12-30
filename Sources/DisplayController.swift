import CoreGraphics
import Darwin
import Foundation

private typealias ConfigureDisplay = @convention(c) (
    CGDisplayConfigRef?, CGDirectDisplayID, Bool
) -> CGError
private typealias GetSlots = @convention(c) (
    UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?
) -> CGError

enum DisplayController {
    // A handle to the system framework is held for the lifetime of the process.
    private static let framework = dlopen(
        "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY
    )

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
            ?? framework.flatMap { dlsym($0, name) }
    }

    private static let configure = symbol("CGSConfigureDisplayEnabled").map {
        unsafeBitCast($0, to: ConfigureDisplay.self)
    }
    private static let slots = symbol("CGSGetDisplayList").map {
        unsafeBitCast($0, to: GetSlots.self)
    }

    static var canConfigure: Bool { configure != nil }

    private static func displayIDs(_ query: GetSlots) throws -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard query(0, nil, &count) == .success else {
            throw ScreenError("无法读取显示器数量。")
        }
        if count == 0 { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        var actual: UInt32 = 0
        guard query(count, &ids, &actual) == .success, actual <= count else {
            throw ScreenError("显示器列表正在变化，请重试。")
        }
        return Array(ids.prefix(Int(actual)))
    }

    static func builtinID() -> CGDirectDisplayID? {
        // Disabled panels disappear from the public online list.
        if let slots, let id = try? displayIDs(slots).first(where: isBuiltin) { return id }
        return try? displayIDs(CGGetOnlineDisplayList).first(where: isBuiltin)
    }

    // CGDisplayIs* can return UInt32.max for a missing ID. Only 1 means true.
    private static func isBuiltin(_ id: CGDirectDisplayID) -> Bool {
        id != kCGNullDirectDisplay && CGDisplayIsBuiltin(id) == 1
    }

    static func isActive(_ id: CGDirectDisplayID) -> Bool {
        guard isBuiltin(id), CGDisplayIsActive(id) == 1 else { return false }
        return (try? displayIDs(CGGetActiveDisplayList).contains(id)) == true
    }

    static func snapshot(fallbackID: CGDirectDisplayID? = nil) throws -> ScreenSnapshot {
        let online = try displayIDs(CGGetOnlineDisplayList)
        let active = Set(try displayIDs(CGGetActiveDisplayList))
        let builtin = online.first(where: isBuiltin) ?? builtinID() ?? fallbackID
        let externals: [ExternalDisplay] = online.compactMap { id in
            guard id != kCGNullDirectDisplay, id != builtin, CGDisplayIsBuiltin(id) == 0,
                  CGDisplayIsOnline(id) == 1 else { return nil }
            return ExternalDisplay(
                id: id, width: CGDisplayPixelsWide(id), height: CGDisplayPixelsHigh(id),
                active: active.contains(id) && CGDisplayIsActive(id) == 1 && CGDisplayIsAsleep(id) == 0,
                asleep: CGDisplayIsAsleep(id) == 1,
                vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id)
            )
        }
        return ScreenSnapshot(
            builtinID: builtin,
            builtinActive: builtin.map { isBuiltin($0) && active.contains($0) && CGDisplayIsActive($0) == 1 } ?? false,
            externals: externals
        )
    }

    // A fresh snapshot here closes the gap between opening the popover and clicking.
    static func disableBuiltin() throws -> CGDirectDisplayID {
        guard let executable = Bundle.main.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw ScreenError("找不到恢复程序，已阻止关闭内置屏。")
        }
        let state = try snapshot()
        guard let id = state.builtinID, state.builtinActive else {
            throw ScreenError("没有处于活动状态的内置屏，请刷新。")
        }
        guard !state.activeExternals.isEmpty else {
            throw ScreenError("请先连接并唤醒外接显示器。")
        }
        try setEnabled(false, id: id)
        return id
    }

    static func enableBuiltin(_ id: CGDirectDisplayID) throws {
        if !isActive(id) { try setEnabled(true, id: id) }
    }

    private static func setEnabled(_ enabled: Bool, id: CGDirectDisplayID) throws {
        guard let configure else { throw ScreenError("当前系统缺少内置屏控制接口。") }
        var config: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&config)
        guard begin == .success, let config else {
            throw ScreenError("无法开始显示配置（\(begin.rawValue)）。")
        }
        let result = configure(config, id, enabled)
        guard result == .success else {
            CGCancelDisplayConfiguration(config)
            throw ScreenError("无法切换内置屏（\(result.rawValue)）。")
        }
        let complete = CGCompleteDisplayConfiguration(config, .forSession)
        guard complete == .success else {
            throw ScreenError("显示配置未能生效（\(complete.rawValue)）。")
        }
    }
}
