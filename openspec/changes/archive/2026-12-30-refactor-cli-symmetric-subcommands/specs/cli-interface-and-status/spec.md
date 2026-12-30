## REMOVED Requirements

### Requirement: 命令行子命令与参数解析
**Reason**: 旧版顶层裸命令（`off`/`on`/`toggle` 及无参数默认 `toggle`）与二级子命令 `nosleep` 结构不对称，易引起“默认开关”与“`nosleep` 开关”混淆及无参数误切屏。
**Migration**: 改用平级对称子命令 `screenctl builtin <on | off | toggle>` 与 `screenctl nosleep <on | off | toggle>`；无参数 `screenctl` 改为默认输出帮助信息。

## ADDED Requirements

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
