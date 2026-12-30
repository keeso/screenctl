import ServiceManagement
import SwiftUI

@MainActor
struct ControlPanel: View {
    static let width: CGFloat = 350

    @ObservedObject var app: AppDelegate
    @ObservedObject var display: DisplayModel
    @ObservedObject var power: PowerModel
    @State private var confirmUnprotected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            section {
                control("laptopcomputer", "内置屏", display.hint, color: .blue) {
                    BuiltinDisplaySwitch(isOn: display.screen.builtinActive, busy: display.busy) { enabled in
                        Task { await display.toggle(enabled) }
                    }
                    .fixedSize()
                    .disabled(!display.canToggle)
                }
                Divider()
                control("cable.connector", "拔线自动恢复", protectionHint, color: .teal) {
                    Toggle("拔线自动恢复", isOn: Binding(
                        get: { display.autoRestore },
                        set: { enabled in
                            if enabled { display.setProtection(true) }
                            else { confirmUnprotected = true }
                        }
                    ))
                    .disabled(display.busy || display.managedID != nil || !display.screen.builtinActive)
                }
                Divider()
                externalDisplays
            }
            if let message = display.error { warning(message) }

            section {
                control("cup.and.saucer.fill", "合盖防休眠", sleepHint, color: .orange) {
                    if power.changing {
                        ProgressView().controlSize(.small)
                    } else if let disabled = power.disabled {
                        Toggle("合盖防休眠", isOn: Binding(
                            get: { disabled },
                            set: { value in Task { await power.setDisabled(value) } }
                        ))
                    } else {
                        Button("刷新") { app.refresh(clearFeedback: true) }.controlSize(.small)
                    }
                }
                if power.disabled == true {
                    Divider()
                    warning(power.source == .battery
                        ? "正在使用电池，合盖后会持续耗电、发热。装包前请关闭防休眠。"
                        : "拔电和退出后仍会保持唤醒，合盖装包前请关闭防休眠。")
                }
                if let message = power.error { warning(message) }
            }

            login
            Divider()
            HStack {
                Button { app.refresh(clearFeedback: true) } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                Spacer()
                Button("退出 ScreenCtl") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
                Text("⌘Q").font(.caption).foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(16)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { app.resizePanel(to: geometry.size) }
                    .onChange(of: geometry.size) { app.resizePanel(to: $0) }
            }
        }
        .disabled(app.quitting)
        .alert("本次关闭拔线保护？", isPresented: $confirmUnprotected) {
            Button("取消", role: .cancel) {}
            Button("本次关闭", role: .destructive) { display.setProtection(false) }
        } message: {
            Text("拔掉最后一台外接屏可能导致黑屏。请先手动开启内置屏，恢复后将重新启用保护。")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "display.2")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 8))
            Text("ScreenCtl").font(.system(size: 17, weight: .semibold))
            Spacer()
            Label(power.source.rawValue, systemImage: power.source == .battery ? "battery.75" : "bolt.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.vertical, 5)
                .padding(.horizontal, 8)
                .background(.quaternary, in: Capsule())
        }
    }

    private var externalDisplays: some View {
        let active = display.screen.activeExternals
        return VStack(alignment: .leading, spacing: 6) {
            if active.isEmpty {
                Label(display.readingFailed ? "外接屏状态未知" : "暂无活动外接屏", systemImage: "display")
            }
            ForEach(active) { screen in
                HStack(spacing: 10) {
                    Image(systemName: "display").frame(width: 22)
                    Text(active.count == 1 ? "外接显示器" : "外接屏 · \(screen.id)")
                    Spacer()
                    Text(verbatim: "\(screen.width) × \(screen.height)").monospacedDigit()
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var protectionHint: String {
        if !display.autoRestore { return "本次已关闭，拔线可能黑屏" }
        if display.managedID != nil { return "拔掉最后一台外接屏时恢复" }
        return "关闭内置屏后生效"
    }

    private var sleepHint: String {
        if power.changing { return "正在请求授权并验证设置…" }
        guard let disabled = power.disabled else { return "状态未知" }
        return disabled ? "已开启 · 全局生效" : "已关闭 · 正常休眠"
    }

    private var login: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { app.loginStatus == .enabled || app.loginStatus == .requiresApproval },
                set: app.setLogin
            )) {
                Label("登录时启动", systemImage: "person.crop.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if app.loginStatus == .requiresApproval {
                Button("待批准 · 打开系统设置中的登录项") {
                    SMAppService.openSystemSettingsLoginItems()
                }
                .buttonStyle(.link)
            }
            if let message = app.loginError { warning(message) }
        }
        .padding(.horizontal, 4)
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6),
                        in: RoundedRectangle(cornerRadius: 12))
    }

    private func control<Accessory: View>(
        _ icon: String, _ title: String, _ hint: String, color: Color,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(color).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            accessory().labelsHidden()
        }
    }

    private func warning(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
    }
}
