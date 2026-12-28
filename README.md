# screenctl

面向 Apple Silicon MacBook（macOS 13+）的极简、零依赖、纯手动命令行工具，用于：

1. 在连接外接显示器且保持开盖时，通过会话级配置真正断开或恢复 MacBook 内置屏（而非仅调暗背光）。
2. 提供独立的合盖防休眠开关（`nosleep`）与统一的屏幕/电源状态查看（`status`）。

无菜单栏 UI、无 LaunchAgent、无常驻守护进程、无第三方依赖、无 Xcode 工程。

## 构建与安装

依赖系统自带 Xcode Command Line Tools（`swiftc`）：

```bash
# 编译生成 ./screenctl
make build

# 安装到 /usr/local/bin/screenctl（若目录需要管理员权限请使用 sudo make install）
make install

# 卸载 /usr/local/bin/screenctl
make uninstall
```

## 常用命令

`builtin`（内置屏控制）与 `nosleep`（防休眠控制）为两个平级独立的功能模块，动作参数 `on | off | toggle` 均须显式指定；无参数运行 `screenctl` 默认显示帮助信息。

```bash
# 查看帮助（无参数默认等价于 --help）
screenctl
screenctl --help

# 关闭内置屏（需存在至少一块有效活动外接显示器；默认开启一次性拔线自动恢复监听）
screenctl builtin off

# 关闭内置屏且不启动拔线自动恢复监听
screenctl builtin off --no-auto-restore

# 开启内置屏（自动清理之前的一次性监听进程）
screenctl builtin on

# 切换内置屏状态
screenctl builtin toggle

# 开启 / 关闭 / 切换合盖防休眠（调用 sudo pmset -a disablesleep 1|0；与 builtin 独立）
screenctl nosleep on
screenctl nosleep off
screenctl nosleep toggle

# 查看内置屏状态、活动外接显示器、拔线恢复监听及 SleepDisabled 状态（无需 sudo）
screenctl status
```

## `sudoers` 精确免密配置（可选）

`screenctl nosleep` 会调用 `/usr/bin/sudo` 执行 `/usr/bin/pmset -a disablesleep 1` 或 `0`，默认支持终端交互输入密码（或 Touch ID）。

如希望免密执行，建议使用 `visudo` 创建独立规则文件，**仅放行这两条精确命令**（请将 `<your_username>` 替换为你的 macOS 用户名，如 `whoami` 的输出）：

```bash
sudo visudo -f /etc/sudoers.d/screenctl
```

填入以下内容并保存：

```sudoers
<your_username> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

保存后可用 `sudo -l` 确认仅放行了上述两条精确命令。

## 安全机制与应急恢复

- **关屏前安全校验**：执行 `screenctl builtin off`（或由 `builtin toggle` 进入关屏分支）前会检查是否存在至少一块处于活动状态、未休眠、分辨率有效且非 macOS 无头虚拟占位屏（`unkn`/`virt`）的真实外接显示器；若不存在则直接拒绝并返回非 0 退出码。
- **默认开启一次性拔线自动恢复**：`screenctl builtin off`（及 `builtin toggle` 关闭分支）默认在后台派生一次性轻量监听进程（PID 记录于 `/tmp/screenctl-restore.pid`，诊断日志记录于 `/tmp/screenctl-restore.log`），通过无界面的 `NSApplication` 事件循环（带 App Nap 豁免，不影响正常空闲休眠）监听屏幕重配置、显示参数变更、休眠唤醒及 2 秒低频兜底检查，自动过滤 macOS 在外接屏全断开时生成的无头虚拟占位屏（`unkn`/`virt`），并区分外接屏空闲息屏（仍在线、保持待机）与真实拔线。一旦在位真实外接屏数量归零，非阻塞派生独立短命子进程（`--internal-restore-once`）通过全新 SkyLight 连接恢复内置屏，直到确认内置屏真正变为活动状态后才清理 PID 文件并立即退出，绝不常驻。执行 `screenctl builtin on` 时也会自动清理旧监听进程。
- **会话级配置（`.forSession`）**：所有屏幕状态变更仅对当前会话生效，不会写入永久显示配置。
- **应急恢复方式**（若因使用 `--no-auto-restore`、虚拟显示器或外接屏切换输入源导致无画面）：
  1. 重新插回任意外接显示器，在终端执行 `screenctl builtin on`；
  2. 若已开启远程登录，可通过 SSH 执行 `screenctl builtin on`；
  3. 长按电源键强制重启，因使用 `.forSession`，重启后内置屏会自动恢复。

## 私有 API 与合盖散热风险说明

- **CoreGraphics 私有 API 风险**：本工具通过 `dlsym` 动态加载 `CGSConfigureDisplayEnabled` 与 `CGSGetDisplayList`。它们属于 macOS 未公开符号，未来 macOS 大版本更新可能变更或移除；符号缺失时 `screenctl` 会明确报错退出而不会崩溃。
- **合盖防休眠与过热风险（重要）**：macOS 的 `pmset disablesleep`（`SleepDisabled`）为**系统全局开关**（同时作用于 AC Power 与 Battery Power），且跨重启持久，**拔掉电源后不会自动恢复休眠**。在 `nosleep on` 状态下合盖装入背包将导致 MacBook 持续运行、耗尽电量并严重过热；拔电或装包前请务必执行 `screenctl nosleep off` 并通过 `screenctl status` 确认 `SleepDisabled=0`。
