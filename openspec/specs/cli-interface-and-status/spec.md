# cli-interface-and-status Specification

## Purpose
定义 `screenctl` 的命令行入口契约、参数解析、统一状态汇总输出、帮助信息、POSIX 流与退出码规范，以及单文件构建、安装与文档交付要求。
## Requirements
### Requirement: 统一状态查询（status）
`screenctl status` MUST 在单次无特权执行中同时向 `stdout` 输出以下信息并返回退出码 `0`：
1. 内置屏状态（Display ID、是否活动；若当前机器无内置屏或无法检测则明确标示）
2. 活动外接显示器数量及全部活动外接显示器 ID 列表
3. 当前防休眠状态（`SleepDisabled` 值及对应开关状态，并附带当前供电来源）
4. 若存在有效运行中的 `--auto-restore` 监听进程，一并展示其监听状态与 PID（可选附加行，不影响核心三项展示）

#### Scenario: 连接外接显示器时查询状态
- **WHEN** 存在活动外接显示器且内置屏处于活动或关闭状态，用户执行 `screenctl status`
- **THEN** 系统在无需 `sudo` 权限的情况下，向 `stdout` 结构化输出内置屏 Display ID 与活动状态、活动外接屏数量与 ID 列表、以及当前 `SleepDisabled` 防休眠状态，返回退出码 `0`

#### Scenario: 未连接外接显示器时查询状态
- **WHEN** 当前无外接显示器连接，用户执行 `screenctl status`
- **THEN** 系统向 `stdout` 输出内置屏状态、活动外接显示器数量为 `0` 及当前 `SleepDisabled` 状态，返回退出码 `0`

### Requirement: POSIX 标准流与退出码规范
`screenctl` MUST 将所有正常结果、状态与帮助信息输出至 `stdout`，将所有参数错误、安全拦截提示与运行时错误输出至 `stderr`；成功执行返回退出码 `0`，失败或被安全拦截返回非 0 退出码。

#### Scenario: 正常命令与错误命令流分离
- **WHEN** 用户重定向 `stdout` 与 `stderr` 分别执行 `screenctl --help`、`screenctl status` 与非法参数命令
- **THEN** 正常命令仅写 `stdout` 且退出码为 `0`，错误命令仅写错误信息至 `stderr` 且退出码非 `0`

### Requirement: 单文件构建、安装与使用文档交付
项目 MUST 提供零第三方依赖的单文件源码 `screenctl.swift`、包含 `build`、`install`、`uninstall` 三个目标的 `Makefile`，以及简明清晰的 `README.md`。`make build` MUST 使用系统 `swiftc -O` 无警告、无错误编译出 `screenctl` 可执行文件；`make install` MUST 将可执行文件安装至 `/usr/local/bin/screenctl`；`make uninstall` MUST 移除已安装的 `/usr/local/bin/screenctl`。

#### Scenario: 无警告编译通过
- **WHEN** 在项目根目录执行 `make build`
- **THEN** 使用 `swiftc -O` 成功生成 `./screenctl` 可执行文件，编译器无任何警告与错误输出

#### Scenario: README 涵盖安装、用法、sudoers 与风险说明
- **WHEN** 用户查阅项目根目录 `README.md`
- **THEN** 文档完整包含构建与安装命令、常用子命令示例、仅放行 `pmset` 特定开关命令的精确 `sudoers` 免密配置示例，以及 CoreGraphics 私有 API 与合盖散热风险说明

### Requirement: 对称功能子命令与显式动作参数解析
`screenctl` MUST 采用平级对称的功能子命令结构，支持 `builtin <on | off | toggle> [options]`、`nosleep <on | off | toggle>`、`status` 与 `-h`/`--help`；无参数调用 `screenctl` MUST 默认输出帮助信息并返回退出码 `0`。`builtin` 与 `nosleep` 均 MUST 显式传入动作参数 `on`、`off` 或 `toggle`，省略动作参数、传入已移除的旧顶层命令（`on`、`off`、`toggle`）、未知子命令、不支持的选项或多余参数时，系统 MUST 拒绝执行，向 `stderr` 输出清晰的错误与用法提示，并返回非 0 退出码（`2`）。

#### Scenario: 无参数执行默认输出帮助信息
- **WHEN** 用户不带任何参数运行 `screenctl`
- **THEN** 系统不修改任何屏幕或电源状态，向 `stdout` 输出完整命令行帮助信息（等价于 `screenctl --help`），并返回退出码 `0`

#### Scenario: 查看命令行帮助
- **WHEN** 用户执行 `screenctl -h` 或 `screenctl --help`
- **THEN** 系统向 `stdout` 输出覆盖所有子命令与选项（`builtin <on | off | toggle>`、`--no-auto-restore`、`--auto-restore`、`nosleep <on | off | toggle>`、`status`、`-h`/`--help`）的简洁用法说明，并返回退出码 `0`

#### Scenario: 省略 builtin 或 nosleep 的动作参数被拒绝
- **WHEN** 用户执行 `screenctl builtin`、`screenctl builtin --no-auto-restore` 或 `screenctl nosleep`
- **THEN** 系统不执行任何状态变更，向 `stderr` 输出缺少必选动作参数（`on`、`off` 或 `toggle`）的明确错误与用法提示，并返回退出码 `2`

#### Scenario: 传入旧顶层裸命令、非法子命令、互斥选项或无效选项
- **WHEN** 用户传入已移除的旧顶层命令（如 `screenctl off`、`screenctl on`、`screenctl toggle`）、未知子命令（如 `screenctl foo`）、互斥选项（如 `screenctl builtin off --auto-restore --no-auto-restore`）、不支持的选项（如 `screenctl builtin on --no-auto-restore`）或无效动作参数（如 `screenctl builtin invalid`、`screenctl nosleep invalid`）
- **THEN** 系统不执行任何状态变更，向 `stderr` 输出明确错误与用法提示（对旧顶层命令额外提示改用 `screenctl builtin <action>`），并返回退出码 `2`

