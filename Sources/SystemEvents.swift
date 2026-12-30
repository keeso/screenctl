import AppKit
import IOKit.ps

private let configurationChanged = Notification.Name("ScreenCtl.configurationChanged")
private let sourceChanged = Notification.Name("ScreenCtl.sourceChanged")

private func reconfigured(
    _ display: CGDirectDisplayID, _ flags: CGDisplayChangeSummaryFlags,
    _ context: UnsafeMutableRawPointer?
) {
    guard !flags.contains(.beginConfigurationFlag) else { return }
    DispatchQueue.main.async {
        NotificationCenter.default.post(name: configurationChanged, object: nil)
    }
}

@MainActor
final class SystemEvents: NSObject {
    private var powerSource: CFRunLoopSource?
    private var registered = false
    private let onDisplay: () -> Void
    private let onPower: () -> Void
    private let onWake: () -> Void

    init(display: @escaping () -> Void, power: @escaping () -> Void, wake: @escaping () -> Void) {
        onDisplay = display
        onPower = power
        onWake = wake
        super.init()
        registered = CGDisplayRegisterReconfigurationCallback(reconfigured, nil) == .success
        let center = NotificationCenter.default
        for name in [configurationChanged, NSApplication.didChangeScreenParametersNotification] {
            center.addObserver(self, selector: #selector(displayChanged(_:)), name: name, object: nil)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(self, selector: #selector(woke(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(powerChanged(_:)), name: sourceChanged, object: nil)
        powerSource = IOPSCreateLimitedPowerNotification({ _ in
            NotificationCenter.default.post(name: sourceChanged, object: nil)
        }, nil)?.takeRetainedValue()
        if let powerSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes)
        }
    }

    @objc private func displayChanged(_ note: Notification) { onDisplay() }
    @objc private func powerChanged(_ note: Notification) { onPower() }
    @objc private func woke(_ note: Notification) { onWake() }

    func stop() {
        if registered { CGDisplayRemoveReconfigurationCallback(reconfigured, nil) }
        if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
