## Why

在 Apple Silicon MacBook（macOS 13+）上使用外接显示器且保持开盖时，系统没有提供官方的命令行方式来真正断开/恢复内置屏（调暗背光仍会保留逻辑桌面并占用渲染资源）；同时在需要拔掉外接显示器、合盖保持后台运行的场景下，缺少一个纯手动、轻量、零常驻守护进程的 CLI 工具来统一查看屏幕与防休眠状态并安全切换。

## What Changes

- 新增单文件 Swift 命令行工具源码 `screenctl.swift`，零第三方依赖，通过系统 `swiftc -O` 编译为独立可执行文件 `screenctl`。
- 新增内置屏控制能力：支持 `off`（含安全前置校验，且**默认开启**一次性拔线自动恢复监听，可通过 `--no-auto-restore` 显式关闭，兼容 `--auto-restore`）、`on`（含自动清理旧监听进程）及 `toggle`（默认子命令，支持透传 `--no-auto-restore` / `--auto-restore`）。
- 新增合盖防休眠开关能力：支持 `nosleep [on | off | toggle]` 与状态读取，封装 `sudo pmset` 交互/免密调用与明确防过热风险提示。
  - **本机实测关键发现（需确认）**：在当前 MacBook（macOS 27.0.1 / Apple Silicon）上核查 `/usr/bin/pmset` 二进制与 `pmset -g cap` / `pmset -g custom` / `pmset -g` 证实，`disablesleep` 在 macOS 中并非分电源配置项，而是通过 `IOPMSetSystemPowerSetting` 写入系统全局 `SystemPowerSettings.SleepDisabled`（传入 `-c` 同样修改全局状态，拔掉电源后不会自动恢复休眠）；且 `pmset -g custom` 不输出 `SleepDisabled`，仅 `pmset -g` 在 `System-wide power settings:` 下输出该字段。本提案默认采用诚实的系统全局 `pmset -a disablesleep` + `pmset -g` 解析方案，并在 `design.md` 中列出可选的一次性拔电监听 `--auto-off`（以真正实现拔电自动恢复休眠）及保留 `-c` 兼容方案供确认。
  - **本机实测补充发现（内置屏枚举）**：内置屏通过 `CGSConfigureDisplayEnabled` 关闭后会从 `CGGetOnlineDisplayList` 消失；本机验证 `CoreGraphics.framework` 存在 `CGSGetDisplayList` 符号可枚举包含已禁用内置屏在内的所有显示槽位，确保关闭后 `on` / `toggle` / `status` 与 `--auto-restore` 均能可靠找回并恢复内置屏。
- 新增统一状态查询与帮助输出：`status` 汇总内置屏状态、活动外接显示器数量与 ID、当前防休眠（`SleepDisabled`）及当前供电来源状态；`-h` / `--help` 输出简洁用法说明。
- 新增 `Makefile`（提供 `build`、`install` 至 `/usr/local/bin/screenctl`、`uninstall`）与 `README.md`（安装、用法、`sudoers` 精确免密配置示例、私有 API 与合盖散热风险说明）。

## Capabilities

### New Capabilities

- `builtin-display-control`: MacBook 内置屏的真正关闭、恢复与切换，关闭前外接屏安全校验，以及 `--auto-restore` 一次性拔线自动恢复监听进程生命周期管理。
- `nosleep-control`: 基于 `pmset` 的合盖防休眠开关（`on` / `off` / `toggle`）、状态读取、`sudo` / `sudoers` 免密兼容及供电与合盖过热风险提示。
- `cli-interface-and-status`: `screenctl` 命令行子命令分发、参数校验、统一 `status` 展示、帮助文档、POSIX I/O 与退出码规范，以及单文件构建安装交付物。

### Modified Capabilities

<!-- 无现有能力变更 -->

## Impact

- 新增项目根目录文件：`screenctl.swift`、`Makefile`、`README.md`（以及编译产物 `screenctl`，安装目标 `/usr/local/bin/screenctl`）。
- 依赖系统自带框架与工具：macOS `CoreGraphics`（含动态加载的私有符号 `CGSConfigureDisplayEnabled` 与 `CGSGetDisplayList`）、`AppKit`（仅监听子进程用于 `NSApplication.shared` `.prohibited` 初始化 WindowServer 回调通道）、`/usr/bin/sudo`、`/usr/bin/pmset`、`swiftc`。零第三方依赖、无 Xcode 工程、无 LaunchAgent。
- 运行期临时文件：仅在启用 `--auto-restore` 时使用 `/tmp/screenctl-restore.pid`，并在恢复完成或执行 `on` 时清理。
- 风险与兼容性：依赖 CoreGraphics 私有 API，未来 macOS 大版本更新可能变更符号；`SleepDisabled = 1` 为系统全局状态，装包前未关闭存在电池耗尽与过热风险，须通过文档、CLI 输出警示及待确认策略控制。
