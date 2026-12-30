import Combine
import Foundation
import IOKit.ps

enum PowerSource: String {
    case ac = "电源适配器"
    case battery = "电池供电"
    case ups = "不间断电源"
    case unknown = "供电未知"

    static var current: PowerSource {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let value = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return .unknown }
        switch value as String {
        case kIOPMACPowerKey: return .ac
        case kIOPMBatteryPowerKey: return .battery
        case kIOPMUPSPowerKey: return .ups
        default: return .unknown
        }
    }
}

enum PowerController {
    static func read() throws -> Bool {
        let output = try run("/usr/bin/pmset", ["-g"])
        guard let setting = SleepSetting.parse(output) else {
            throw ScreenError("无法确认系统防休眠状态，请刷新。")
        }
        return setting
    }

    static func setDisabled(_ disabled: Bool) throws {
        // Only these two literal commands can be authorized. No credentials enter the app.
        let command = disabled ? "/usr/bin/pmset -a disablesleep 1" : "/usr/bin/pmset -a disablesleep 0"
        let script = """
        try
            do shell script "\(command)" with administrator privileges
        on error number -128
            return "cancelled"
        end try
        """
        if try run("/usr/bin/osascript", ["-e", script]) == "cancelled" {
            throw ScreenError("已取消授权。")
        }
    }

    private static func run(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ScreenError(path == "/usr/bin/pmset"
                ? "无法读取系统电源设置，请刷新。"
                : "管理员授权或电源设置修改失败，请重试。")
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class PowerModel: ObservableObject {
    @Published private(set) var source = PowerSource.current
    @Published private(set) var disabled: Bool?
    @Published private(set) var changing = false
    @Published private var readError: String?
    @Published private var actionError: String?
    var error: String? { actionError ?? readError }

    func clearFeedback() { actionError = nil }

    private var readVersion = 0

    func refreshSource() {
        source = .current
    }

    @discardableResult
    func refresh() async -> Bool? {
        refreshSource()
        readVersion += 1
        let version = readVersion
        let result = await Task.detached { Result { try PowerController.read() } }.value
        guard version == readVersion else { return disabled }
        switch result {
        case .success(let value):
            disabled = value
            readError = nil
        case .failure(let failure):
            disabled = nil
            readError = failure.localizedDescription
        }
        return disabled
    }

    @discardableResult
    func setDisabled(_ value: Bool) async -> Bool {
        guard !changing else { return false }
        changing = true
        defer { changing = false }
        actionError = nil
        let result = await Task.detached { Result { try PowerController.setDisabled(value) } }.value
        let actual = await refresh()
        if case .failure(let failure) = result {
            actionError = failure.localizedDescription
            return false
        }
        guard actual == value else {
            actionError = "无法确认防休眠设置已生效，请刷新后重试。"
            return false
        }
        return true
    }
}
