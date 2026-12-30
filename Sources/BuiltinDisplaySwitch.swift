import AppKit
import SwiftUI

/// Let AppKit track the entire click, including one that activates the popover.
@MainActor
struct BuiltinDisplaySwitch: NSViewRepresentable {
    let isOn: Bool
    let busy: Bool
    let onChange: (Bool) -> Void

    final class Control: NSSwitch {
        private var onChange: ((Bool) -> Void)?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { isEnabled }

        func sync(isOn: Bool, enabled: Bool, busy: Bool, onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            target = self
            action = #selector(switched(_:))
            isEnabled = enabled && !busy
            // Keep the user's selection while waiting for WindowServer to confirm it.
            let confirmed: NSControl.StateValue = isOn ? .on : .off
            if !busy && state != confirmed { state = confirmed }
        }

        @objc private func switched(_ sender: NSSwitch) {
            guard sender.isEnabled else { return }
            onChange?(sender.state == .on)
        }
    }

    func makeNSView(context: Context) -> Control {
        let control = Control(frame: .zero)
        control.controlSize = .small
        control.setAccessibilityLabel("内置屏")
        return control
    }

    func updateNSView(_ control: Control, context: Context) {
        control.sync(isOn: isOn, enabled: context.environment.isEnabled, busy: busy, onChange: onChange)
    }
}
