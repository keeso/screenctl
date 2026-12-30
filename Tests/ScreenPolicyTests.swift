import Foundation

// Linked only with ScreenPolicy.swift. No display APIs, subprocesses or system writes.
@main
enum ScreenPolicyTests {
    static func main() {
        let connected = display()
        let sleeping = display(active: false, asleep: true)
        let inactive = display(active: false)
        let placeholder = display(vendor: 0x756e6b6e, model: 0x76697274)
        let invalid = [inactive, placeholder, display(id: 0), display(width: 1), display(height: 0)]

        precondition(connected.isPresent && connected.canReplaceBuiltin)
        precondition(!sleeping.canReplaceBuiltin && sleeping.isPresent)
        precondition(!display(asleep: true).canReplaceBuiltin)
        for screen in invalid {
            precondition(!screen.isPresent && !screen.canReplaceBuiltin)
        }

        var state = ScreenSnapshot(builtinID: 1, externals: [sleeping] + invalid)
        precondition(state.activeExternals.isEmpty)
        precondition(state.protectionAction(autoRestore: true) == .wait)
        state.externals = [sleeping, connected]
        precondition(state.activeExternals.map(\.id) == [connected.id])
        precondition(state.protectionAction(autoRestore: true) == .wait)
        state.externals = [placeholder]
        precondition(state.protectionAction(autoRestore: true) == .restore)
        state.externals = []
        precondition(state.protectionAction(autoRestore: true) == .restore)
        precondition(state.protectionAction(autoRestore: false) == .wait)
        state.builtinActive = true
        precondition(state.protectionAction(autoRestore: true) == .finish)
        precondition(state.protectionAction(autoRestore: false) == .finish)

        let heading = "System-wide power settings:\n"
        precondition(SleepSetting.parse(heading + " SleepDisabled\t0\n") == false)
        precondition(SleepSetting.parse(heading + " SleepDisabled   1\n") == true)
        precondition(SleepSetting.parse("SleepDisabled 0\n" + heading + " SleepDisabled 1") == true)
        precondition(SleepSetting.parse(" SleepDisabled\t1") == true)
        for text in ["", " sleep 10", "SleepDisabled", "SleepDisabled yes", "SleepDisabled 12"] {
            precondition(SleepSetting.parse(text) == nil)
        }
        print("ScreenPolicyTests passed")
    }

    private static func display(
        id: UInt32 = 2, width: Int = 2560, height: Int = 1440, active: Bool = true,
        asleep: Bool = false, vendor: UInt32 = 10, model: UInt32 = 42
    ) -> ExternalDisplay {
        ExternalDisplay(id: id, width: width, height: height, active: active, asleep: asleep,
                        vendor: vendor, model: model)
    }
}
