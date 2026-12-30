import Foundation

struct ScreenError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct ExternalDisplay: Identifiable {
    let id: UInt32
    let width: Int
    let height: Int
    let active: Bool
    let asleep: Bool
    let vendor: UInt32
    let model: UInt32

    // WindowServer may provide a synthetic 'unkn' / 'virt' display after unplug.
    var isPresent: Bool {
        id != 0 && width > 1 && height > 1 && (active || asleep)
            && !(vendor == 0x756e6b6e && model == 0x76697274)
    }

    var canReplaceBuiltin: Bool { isPresent && active && !asleep }
}

struct ScreenSnapshot {
    var builtinID: UInt32?
    var builtinActive = false
    var externals: [ExternalDisplay] = []

    var activeExternals: [ExternalDisplay] {
        externals.filter(\.canReplaceBuiltin)
    }

    enum ProtectionAction { case finish, wait, restore }

    func protectionAction(autoRestore: Bool) -> ProtectionAction {
        if builtinActive { return .finish }
        if !autoRestore || externals.contains(where: \.isPresent) { return .wait }
        return .restore
    }
}

enum SleepSetting {
    // Prefer the system-wide section. Older versions can omit the section heading.
    static func parse(_ output: String) -> Bool? {
        var systemWide = false
        var fallback: Bool?
        for line in output.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasSuffix(":") && line.first?.isWhitespace == false {
                systemWide = text == "System-wide power settings:"
                continue
            }
            let fields = text.split(whereSeparator: \.isWhitespace)
            guard fields.first == "SleepDisabled", fields.count >= 2 else { continue }
            let value: Bool?
            switch fields[1] {
            case "0": value = false
            case "1": value = true
            default: value = nil
            }
            if systemWide { return value }
            fallback = value
        }
        return fallback
    }
}
