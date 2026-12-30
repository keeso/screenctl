import AppKit

// Dispatch local control actions only. No window, global input or display APIs.
@main
enum BuiltinDisplaySwitchTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let control = BuiltinDisplaySwitch.Control(frame: .zero)
        var requests: [Bool] = []

        func update(isOn: Bool, enabled: Bool = true, busy: Bool = false) {
            control.sync(isOn: isOn, enabled: enabled, busy: busy) { requests.append($0) }
        }

        update(isOn: true)
        precondition(control.acceptsFirstMouse(for: nil))
        precondition(requests.isEmpty && control.state == .on)
        control.state = .off
        precondition(control.sendAction(control.action, to: control.target))
        precondition(requests == [false])

        // An old snapshot arriving during the request must not move the switch back.
        update(isOn: true, busy: true)
        precondition(!control.acceptsFirstMouse(for: nil) && control.state == .off)
        _ = control.sendAction(control.action, to: control.target)
        update(isOn: false)
        precondition(requests == [false])

        precondition(control.acceptsFirstMouse(for: nil))
        control.state = .on
        precondition(control.sendAction(control.action, to: control.target))
        precondition(requests == [false, true])

        update(isOn: true, enabled: false)
        precondition(!control.acceptsFirstMouse(for: nil))
        _ = control.sendAction(control.action, to: control.target)
        update(isOn: false)
        precondition(control.state == .off && requests == [false, true])
        print("BuiltinDisplaySwitchTests passed")
    }
}
