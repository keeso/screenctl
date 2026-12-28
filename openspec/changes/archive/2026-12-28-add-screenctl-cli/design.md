## Context

本项目是在空仓库中从零实现一个面向 Apple Silicon MacBook（macOS 13+）的极简纯手动 CLI 工具 `screenctl`（motivation 见 [proposal.md](source-file://dev-94535db42c9d/Users/kesongliu/workspace/tools/screenctl/openspec/changes/add-screenctl-cli/proposal.md)）。

本机环境实测确认（macOS 27.0.1, arm64, Apple Swift 5.10）：
- `/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics` 导出私有符号 `CGSConfigureDisplayEnabled` 与 `CGSGetDisplayList`。
- `CGGetOnlineDisplayList` 仅返回在线显示器，而 `CGSGetDisplayList` 可枚举所有显示槽位（包含 `online=False, active=False` 的已禁用或离线槽位，例如 `1x1` 残影槽位）。
- `/usr/bin/pmset` 二进制反汇编与 `pmset -g cap` / `pmset -g custom` / `pmset -g` 实测表明：`disablesleep` 在 macOS 中通过 `IOPMSetSystemPowerSetting` 写入系统全局 `SystemPowerSettings.SleepDisabled`（不区分 `-c`/`-b`/`-a`），且 `pmset -g custom` 永不输出 `SleepDisabled`，仅 `pmset -g` / `pmset -g live` 在 `System-wide power settings:` 下输出该项。

## Goals / Non-Goals

**Goals:**
- 单文件 `screenctl.swift` 实现全部功能，`swiftc -O` 无警告、无错误编译，零第三方依赖。
- 内置屏关闭/恢复严格在 CoreGraphics 会话级事务（`.forSession`）内执行，失败自动取消事务（`CGCancelDisplayConfiguration`）。
- 关闭内置屏后仍可 100% 稳定找回其 Display ID，确保 `on` / `toggle` / `status` / 自动恢复监听均不会丢失内置屏句柄。
- 拔线自动恢复监听**默认开启**（支持 `--no-auto-restore` 显式关闭，兼容 `--auto-restore`），采用 fork-safe 进程模型、回调 + 2 秒低频定时器双保险、派生失败回滚及恢复重试机制，触发后立即清理并退出。
- `nosleep` 状态读取免 sudo 且解析真实有效的 `pmset -g` 输出，写操作保持终端交互并兼容精确 `sudoers` 免密规则。

**Non-Goals:**
- 不引入任何菜单栏 UI、Dock 图标、Xcode 工程、SwiftPM 包或第三方库。
- 不配置 LaunchAgent / LaunchDaemon 或任何开机自启、永久常驻守护进程。
- 不在自动化验证中实际关闭当前内置屏或修改系统 `pmset` 配置。

## Decisions

### 1. 显示器枚举与已禁用内置屏找回：`CGGetOnlineDisplayList` + `dlsym("CGSGetDisplayList")`
- **决策**：
  - 查询有效活动外接显示器：使用公共 API `CGGetOnlineDisplayList` 枚举在线显示器，并以 `CGDisplayIsBuiltin(id) == 0 && CGDisplayIsActive(id) != 0 && CGDisplayIsAsleep(id) == 0 && CGDisplayPixelsWide(id) > 1 && CGDisplayPixelsHigh(id) > 1` 且排除 macOS WindowServer 无头虚拟占位屏（`CGDisplayVendorNumber(id) == 0x756e6b6e` `'unkn'` 且 `CGDisplayModelNumber(id) == 0x76697274` `'virt'`）严格判定有效活动外接屏数量与 ID，避免休眠屏、`1x1` 残影槽位以及全屏断开后系统自动生成的 `1920x1080` 虚拟占位屏干扰判断。
  - 定位内置显示器与严格布尔判定：优先通过 `dlsym(RTLD_DEFAULT, "CGSGetDisplayList")` 枚举全部显示槽位并筛选 `CGDisplayIsBuiltin(id) == 1`（回退至 `CGGetOnlineDisplayList`）。由于 CoreGraphics 的 `CGDisplayIsActive` / `CGDisplayIsBuiltin` / `CGDisplayIsOnline` / `CGDisplayIsAsleep` 在目标 ID 不存在于当前显示表时（例如全屏断开进入无头虚拟占位屏模式时，`CGSGetDisplayList` 仅返回虚拟占位屏 ID）会返回 `0xFFFFFFFF`（`UInt32.max` 错误哨兵值）而非 `0`，所有真值判定必须严格使用 `== 1`（且活动状态与 `CGGetActiveDisplayList` 交叉验证），禁止使用 `!= 0`，避免将无效/缺席的内置屏误判为已激活。
  - 状态修改：通过 `dlsym(RTLD_DEFAULT, "CGSConfigureDisplayEnabled")` 加载私有函数，在 `CGBeginDisplayConfiguration` → `CGSConfigureDisplayEnabled(config, builtinID, enabled)` → `CGCompleteDisplayConfiguration(config, .forSession)` 事务中执行；任何步骤失败均调用 `CGCancelDisplayConfiguration(config)`。
- **原因**：Apple Silicon macOS 13+ 上，内置屏被 `CGSConfigureDisplayEnabled(..., false)` 断开后会从 `CGGetOnlineDisplayList` 消失；同时当唯一外接屏在内置屏关闭状态下被拔出时，WindowServer 会立刻生成一个 `vendor='unkn'` / `model='virt'` 的活动 `1920x1080` 虚拟占位屏，若不过滤会误判为仍有外接屏在线。`CGSGetDisplayList` 直接查询 WindowServer 无状态且可靠，过滤 `unkn`/`virt` 占位屏可确保拔线事件被准确识别。
- **备选方案**：
  - 方案 B：关闭前将内置屏 ID 缓存到 `/tmp/screenctl-builtin.id`。缺点是存在临时文件状态失步或被外部工具关闭后无缓存的问题；`CGSGetDisplayList` 直接查询 WindowServer 无状态且更可靠。

### 2. 默认开启的一次性拔线恢复监听架构：自派生子进程 + `NSApplication.shared(.prohibited)` + 独立子进程恢复兜底
- **决策**：
  - **默认开启**：`off` 与 `toggle`（关闭分支）默认启用一次性拔线自动恢复监听；仅当用户显式传入 `--no-auto-restore` 时跳过监听启动（同时兼容显式传入 `--auto-restore`，两者互斥）。
  - 采用 `Foundation.Process`（底层 `posix_spawn`）以隐藏内部参数（`--internal-watch-restore <displayID>`）重新执行当前 `screenctl` 可执行文件本身（通过 `_NSGetExecutablePath` / `Bundle.main.executablePath` 解析真实路径），重定向 stdin/stdout/stderr 至 `/dev/null`，子进程调用 `setsid()`（忽略 `SIGHUP`）脱离终端会话。
  - 父进程在派生前先清理 `/tmp/screenctl-restore.pid` 中的旧监听进程；清理前使用 `proc_pidpath` 校验目标 PID 对应进程路径确属 `screenctl`，避免 PID 复用误杀无关进程。父进程同步将新子进程 PID 写入 `/tmp/screenctl-restore.pid` 后退出。
  - **派生失败自动回滚**：若关闭内置屏后派生监听子进程失败，父进程立即重新启用内置屏并返回错误，避免出现无监听兜底的黑屏状态。
  - 监听子进程初始化与运行模型：
    1. 安装 `SIGTERM` / `SIGINT` 信号处理，收到终止信号时通过 `app.stop(nil)` + 投递 `.applicationDefined` `NSEvent` 退出主事件循环，并在 `defer` 中按 PID 匹配删除 `/tmp/screenctl-restore.pid`。
    2. 开启诊断日志 `/tmp/screenctl-restore.log`（使用 `O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW` 与 `0o600` 权限打开，避免符号链接风险；待机期间 2 秒定时器仅在显示状态变化时落盘，避免日志膨胀）。
    3. 调用 `ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], ...)` 豁免 App Nap 定时器节流，同时允许系统正常空闲休眠（退出时 `endActivity`）。
    4. 初始化 `NSApplication.shared` + `setActivationPolicy(.prohibited)` 并调用 `app.run()`（而非仅 `CFRunLoopRun()`），确保正常响应 WindowServer ping、投递屏幕变更通知及刷新 SkyLight 显示器状态表。
    5. 组合多路非阻塞触发源：`CGDisplayRegisterReconfigurationCallback`（忽略 `.beginConfigurationFlag`）、`NSApplication.didChangeScreenParametersNotification`、`NSWorkspace.didWakeNotification` / `screensDidWakeNotification`，以及 `RunLoop.main`（`.common`）上的 2 秒低频 `Timer`。
    6. 启动后通过 `DispatchQueue.main.async` 立刻执行一次初始状态复核（消除父进程关屏到子进程监听就绪之间的 TOCTOU 窗口）。
    7. **非阻塞恢复状态机 + 独立短命子进程恢复 + 确认激活后退出**：
       - **区分显示器休眠与真实拔线**：监听进程判定外接屏是否仍在位时，统计处于在线且非无头虚拟占位屏、分辨率有效且处于 `active` 或 `asleep` 的真实外接屏（`presentExternalDisplays()`）。因此系统锁屏/空闲息屏（外接屏仍在位仅进入 Display Sleep）时保持待机，不误触发亮屏；而关屏前的安全校验（`off`）与 `status` 仍严格统计清醒活动的外接屏（`activeExternalDisplays()`）。
       - **全程非阻塞委托独立短命子进程恢复**：检测到在位真实外接屏数量归零时，不在 `NSApplication` 主线程同步调用 `CGCompleteDisplayConfiguration`（避免阻塞主 RunLoop 对 WindowServer ping 与 `SIGTERM` 的响应，或在显示休眠/重配置期触发 10 秒同步卡死），而是由后台队列统一派生独立短命子进程 `<self> --internal-restore-once <displayID>`（不初始化 `NSApplication.shared`，建立全新 SkyLight 连接，12 秒超时保护，不操作 PID 文件，且在监听收到 `SIGTERM`/`SIGINT` 时可立即协同终止无孤儿进程）。
       - **确认激活后退出与智能重试**：只有确认内置屏实际恢复为 `active`（短命子进程返回 `RESTORED_ACTIVE`/`ALREADY_ACTIVE` 并经 250ms 复核，或进程内观测 `CGDisplayIsActive != 0`）后才停止事件循环、清理 PID 文件并退出；若仍未激活则绝不提前退出：对瞬时快速失败安排最多 5 次 350ms 非阻塞快速重试，对显示休眠期 `CGError(1014)` / 超时等长等待失败交由 2 秒定时器及唤醒通知持续重试，直至恢复或有真实外接屏重新接入。
- **原因**：实测定位到旧版监听进程在拔线及息屏场景下存在四个关键隐患：① 未过滤 WindowServer 无头 `unkn`/`virt` `1920x1080` 虚拟占位屏导致误判外接屏仍在线；② 初始化 `NSApplication.shared` 后仅调用 `CFRunLoopRun()` 未调用 `app.run()`，导致 WindowServer ping 超时与 SkyLight 显示器缓存未刷新；③ 在 `NSApplication` 主线程同步调用 `CGCompleteDisplayConfiguration`（尤其在息屏/重配置期间会阻塞 10 秒并返回 `CGError(1014)`），以及在确认恢复成功前即设置完成标志并 `usleep` 阻塞后静默退出；④ 未区分外接屏进入 Display Sleep（`online=1, asleep=1`）与物理拔线（`online=0`）。采用 `app.run()` + App Nap 豁免 + 在位外接屏判定（含休眠态）+ 全程非阻塞 `--internal-restore-once` 独立子进程恢复 + 确认激活后退出的架构，可彻底消除上述问题且仍保持一次性轻量进程、绝不常驻。
- **备选方案**：
  - 方案 B：仅在显式传入 `--auto-restore` 时启用 → 用户遗忘参数时拔线极易黑屏（已根据确认改回默认开启）。
  - 方案 C：裸 `fork()` 后直接注册回调 → macOS 上不安全且易崩溃。

### 3. `nosleep` 防休眠实现：诚实反映 macOS 全局 `SleepDisabled` 与 `pmset -g` 解析
- **决策（当前提案默认基线）**：
  - 状态读取：执行 `/usr/bin/pmset -g`（无需 `sudo`），解析 `System-wide power settings:` 区块下的 `SleepDisabled`（`0` / `1`）；同时读取 `/usr/bin/pmset -g ps`（首行 `AC Power` / `Battery Power`）用于展示当前供电来源与电池状态警示。
  - 状态修改：通过 `Process` 直接继承当前终端的 `stdin`/`stdout`/`stderr` 调用 `/usr/bin/sudo /usr/bin/pmset -a disablesleep 1`（或 `0`），既支持终端交互输入密码，又完全兼容 `sudoers` 精确免密规则。
  - 安全警示：`nosleep on` 成功后输出醒目提示，明确告知 `SleepDisabled` 为系统全局开关、拔电不会自动恢复休眠；若当前处于 Battery Power 则额外警示。
- **原因**：本机实测 `/usr/bin/pmset` 二进制证明：
  1. `pmset -c disablesleep 1` 内部无视 `-c`，同样调用 `IOPMSetSystemPowerSetting("SleepDisabled", true)` 修改全局开关（拔掉电源合盖仍不会休眠）。
  2. `pmset -g custom` 只打印 `IOPMCopyPMPreferences`（按电源分项配置），永远不包含 `SleepDisabled`。
  3. macOS 上 `caffeinate -s` 等电源断言无法阻止无外接显示器时的合盖强制休眠，唯有 `SleepDisabled = 1` 可行。
- **备选方案（见下方 Open Questions 待用户确认）**：
  - 备选方案 B（一次性拔电自动关闭 `--auto-off`）：镜像拔线恢复监听，允许 `nosleep on --auto-off` 在后台派生一次性 IOKit 电源监听进程（`IOPSNotificationCreateRunLoopSource` + `/tmp/screenctl-nosleep.pid`），一旦检测到拔掉电源（切为 Battery Power）即调用 `sudo -n /usr/bin/pmset -a disablesleep 0` 恢复休眠并立即退出。此方案可真正达成“插电合盖防休眠、拔电自动恢复休眠”，但前提是用户配置了 `sudoers` 免密放行 `pmset -a disablesleep 0`。
  - 备选方案 C（保留 `-c` 参数字面量）：写命令仍执行 `sudo /usr/bin/pmset -c disablesleep 1|0`（兼容已有习惯/sudoers），但状态读取改用 `pmset -g` 并在提示与 README 中明确说明其实际为系统全局生效。

### 4. CLI 结构与 I/O 规范
- **决策**：单文件 `screenctl.swift` 按模块分区组织（CLI 解析、Display 控制器、Watcher 生命周期、Power/pmset 控制器、Status 渲染与主入口），退出码约定：`0` 成功，`1` 运行时/安全拦截错误，`2` 命令行参数用法错误。
- **原因**：满足零依赖单文件约束，同时保持代码清晰易维护，方便 `swiftc -O` 无警告编译。

## Risks / Trade-offs

- **[CoreGraphics 私有 API 变更风险]** `CGSConfigureDisplayEnabled` / `CGSGetDisplayList` 属于未公开私有符号，未来 macOS 更新可能重命名或移除 → 运行期通过 `dlsym` 动态查找并在符号缺失时返回清晰错误，绝不崩溃；始终使用 `.forSession` 确保异常情况下重启/注销即可恢复。
- **[虚拟显示器 / 外接屏切换输入源盲区]** BetterDisplay/Sidecar/远程桌面虚拟屏在 CoreGraphics 中同样表现为活动非内置屏，外接屏切输入源时 EDID 可能保持在线 → 通过过滤休眠屏与 `1x1` 槽位、默认开启拔线监听、并在 README 记录应急恢复手段（插回外接屏、SSH `screenctl on`、强制重启依赖 `.forSession` 恢复）缓解。
- **[`SleepDisabled = 1` 忘记关闭导致装包过热风险]** macOS `disablesleep` 为系统全局生效且跨重启持久 → 在 `nosleep on`、`status` 与 `README.md` 中突出提示风险；若用户选择确认备选方案 B，则可通过一次性拔电监听自动归零。
- **[PID 文件残留或 PID 复用]** 异常断电或被外部杀死可能导致 `/tmp/screenctl-restore.pid` 残留 → 清理前用 `proc_pidpath` 校验进程路径确为 `screenctl`，且监听进程退出时仅删除内容匹配自身 PID 的文件。
- **[无外接屏拔线瞬间与监听启动存在极短竞态]** → 监听进程注册回调后立即复查一次当前外接屏数量，叠加 2 秒低频定时器兜底，且恢复调用失败时自动短间隔重试。

## Decisions Confirmed

- **`nosleep` 策略**：已确认采用 **方案 A**（使用 `sudo /usr/bin/pmset -a disablesleep 1|0` 配合 `pmset -g` 状态解析，纯手动零后台进程，开启时明确提示全局生效及电池/装包防过热警示）。
- **拔线自动恢复**：已确认采用 **默认开启**（`off`/`toggle` 关屏默认启动一次性恢复监听，支持 `--no-auto-restore` 显式关闭并兼容 `--auto-restore`）。
- **已禁用内置屏枚举**：已确认保留 `CGGetOnlineDisplayList` 判定活动外接屏，并动态加载 `CGSGetDisplayList` 找回已禁用的内置屏 ID。
