## Context

已完成并归档的 `add-screenctl-cli` 建立了单文件 Swift CLI 工具 `screenctl`（内置屏控制、一次性拔线自动恢复、合盖防休眠与统一状态查询）。本变更在保持所有底层显示控制、拔线恢复监听及 `pmset` 机制完全不变的前提下，重构面向用户的命令行接口，使其更对称、直观、零隐式误操作。

## Goals / Non-Goals

**Goals:**
- `builtin` 与 `nosleep` 成为完全平级、对称的一级功能模块，均强制要求显式子动作 `on | off | toggle`。
- 无参数执行 `screenctl` 始终只输出帮助文本（退出码 `0`），绝不触发任何状态修改。
- 彻底移除旧顶层裸命令 `on` / `off` / `toggle`，并在用户误输旧命令时给出明确的迁移提示与用法说明（退出码 `2`）。
- 保持 `builtin` 与 `nosleep` 相互独立，不增加强制联动；仅在“内置屏已关闭且未启用自动恢复监听”的高风险状态下执行 `nosleep on` 时输出非阻塞警告。

**Non-Goals:**
- 不改变 CoreGraphics 私有 API 封装、无头虚拟占位屏过滤、`NSApplication.run()` 监听架构或 `--internal-restore-once` 恢复子进程协议。
- 不改变 `/usr/bin/sudo /usr/bin/pmset -a disablesleep 1|0` 命令及 `sudoers` 免密配置规则。
- 不拆分多二进制文件，保持单文件 `screenctl.swift` 与单一 `screenctl` 可执行产物。

## Decisions

### 1. 对称两级子命令路由与强制显式动作
- **决策**：
  - CLI 顶层仅接受：`builtin <on | off | toggle> [options]`、`nosleep <on | off | toggle>`、`status`、`-h` / `--help`，以及隐藏内部参数 `--internal-watch-restore <displayID>` / `--internal-restore-once <displayID>`。
  - 无参数运行 `screenctl` 直接返回 `.help`（写 `stdout`，退出码 `0`）。
  - `builtin` 与 `nosleep` 后缺少动作参数时均抛出 `ScreenctlError.usage(...)`（写 `stderr`，退出码 `2`）。
  - `builtin off` / `builtin toggle` 接收 `[--auto-restore | --no-auto-restore]`（互斥，默认开启自动恢复）；`builtin on` 不接受额外选项。
  - 当用户传入已移除的旧顶层命令 `on`、`off` 或 `toggle` 时，返回 `ScreenctlError.usage("Error: unknown command '\(first)'. Use 'screenctl builtin \(first)' instead.\n\n\(usageText)")`（退出码 `2`），帮助已习惯旧命令的用户即时纠正。
- **原因**：消除顶层隐式对象名与二级子命令之间的认知割裂，彻底避免无参数或省略子动作导致的意外关屏/切休眠。

### 2. `builtin` 与 `nosleep` 保持解耦 + 边缘组合软提醒
- **决策**：不将 `builtin on` 设为 `nosleep on` 的强制前置条件。当 `nosleep on`（或 `nosleep toggle` 切至开启）成功执行后，只读检查当前内置屏状态与监听进程：若内置屏当前为 `inactive` 且 `WatcherManager.activeWatcherPID() == nil`（即用户显式使用了 `builtin off --no-auto-restore`），额外输出一行非阻塞 `WARNING` 提示用户拔掉外接屏前需手动 `screenctl builtin on`。
- **原因**：外接屏连接时 `builtin off` + `nosleep on` 是合法且常用的组合；默认自动恢复已覆盖常规拔线场景，因此强耦合会破坏正常使用，而针对 `--no-auto-restore` 的软提醒可兼顾灵活性与安全性。

## Risks / Trade-offs

- **[破坏性 CLI 变更]** 已有的脚本或肌肉记忆中的 `screenctl off` / `screenctl on` / `screenctl`（无参数切换）将不再执行原动作 → 通过旧命令专属迁移提示（`Use 'screenctl builtin <cmd>' instead.`）与更新后的 `README.md` / `--help` 平滑过渡。
- **[命令输入略变长]** 相比旧版 `screenctl off`，`screenctl builtin off` 多了一个词 → 换来完全无歧义的对称命令模型和零误触默认行为，符合用户明确选择的方案 A。
