# builtin-display-control Specification

## Purpose
管理 Apple Silicon MacBook 内置显示器的会话级断开、恢复与切换，提供关闭前外接屏存在性安全校验及默认开启的一次性拔线自动恢复监听机制，确保用户不会因误操作或拔掉外接显示器而陷入黑屏无画面状态。
## Requirements
### Requirement: 内置屏关闭前的活动外接显示器安全校验
系统在执行 `screenctl builtin off`（或由 `screenctl builtin toggle` 进入关闭分支）前 MUST 检查当前是否存在至少一块处于活动、未休眠、分辨率有效且非系统无头虚拟占位屏（`unkn`/`virt`）的非内置显示器。当不存在符合条件的活动外接显示器时，系统 MUST 拒绝关闭内置屏，向 `stderr` 输出明确错误说明，不修改任何显示配置，不派生监听进程，并以非 0 退出码退出。

#### Scenario: 无外接显示器时拒绝关闭内置屏
- **WHEN** 当前无任何活动外接显示器，用户执行 `screenctl builtin off`、`screenctl builtin off --auto-restore` 或 `screenctl builtin off --no-auto-restore`
- **THEN** 系统不更改内置屏状态，不启动恢复监听进程，向 `stderr` 输出缺少活动外接显示器的错误信息，并返回非 0 退出码

#### Scenario: 仅存在未激活、休眠或异常槽位外接显示器时拒绝关闭内置屏
- **WHEN** 系统检测到非内置显示器槽位但均未激活、处于休眠状态、为系统无头虚拟占位屏（`unkn`/`virt`）或无有效分辨率，用户执行 `screenctl builtin off`
- **THEN** 系统拒绝关闭内置屏，向 `stderr` 输出错误信息，并返回非 0 退出码

### Requirement: 内置屏会话级关闭、开启与切换
系统 MUST 通过 `screenctl builtin <off | on | toggle>` 子命令支持在会话级（注销或重启后系统可自动恢复）真正断开（disable）与恢复（enable）MacBook 内置屏，且动作参数 `off`、`on`、`toggle` MUST 显式指定。即使内置屏当前处于已关闭状态，系统仍 MUST 能够定位内置屏并执行恢复。

#### Scenario: 连接活动外接显示器时关闭内置屏
- **WHEN** 存在至少一块有效活动外接显示器且内置屏当前处于活动状态，用户执行 `screenctl builtin off`
- **THEN** 系统以会话级配置断开内置屏，向 `stdout` 输出内置屏已关闭的状态提示，并返回退出码 `0`

#### Scenario: 恢复已关闭的内置屏
- **WHEN** 内置屏当前处于已关闭状态，用户执行 `screenctl builtin on`
- **THEN** 系统定位已禁用的内置屏并以会话级配置重新启用，向 `stdout` 输出内置屏已开启的状态提示，并返回退出码 `0`

#### Scenario: 幂等执行 on 或 off
- **WHEN** 内置屏已处于目标状态（已开启时执行 `screenctl builtin on`，或已关闭且存在有效活动外接屏时执行 `screenctl builtin off`）
- **THEN** 系统保持状态一致，向 `stdout` 输出当前状态说明，并返回退出码 `0`

#### Scenario: 使用 toggle 切换内置屏状态
- **WHEN** 用户执行 `screenctl builtin toggle`
- **THEN** 若内置屏当前为活动状态则执行 `builtin off` 流程（受外接屏安全校验约束），若内置屏当前为未活动状态则执行 `builtin on` 流程

#### Scenario: 未检测到内置屏时返回错误
- **WHEN** 当前机器不存在内置显示器（如桌面 Mac）或无法定位内置屏，用户执行 `screenctl builtin off`、`screenctl builtin on` 或 `screenctl builtin toggle`
- **THEN** 系统向 `stderr` 输出未检测到内置显示器的错误信息，并返回非 0 退出码

### Requirement: 默认开启的一次性拔线自动恢复监听
当用户执行 `screenctl builtin off` 或由 `screenctl builtin toggle` 进入关闭内置屏分支且未传入 `--no-auto-restore` 时，系统 MUST 默认在后台派生一个轻量一次性监听进程，将其 PID 记录至 `/tmp/screenctl-restore.pid`（同时兼容显式传入 `--auto-restore`）。重复启动前 MUST 先清理旧监听进程；若监听进程派生失败，系统 MUST 立即回滚重新启用内置屏并返回非 0 退出码。当监听进程检测到在位真实外接显示器数量归零或内置屏已恢复为活动状态时，MUST 主动确保内置屏恢复为活动状态、清理其对应的 PID 文件并立即退出，绝不常驻。

#### Scenario: 默认关闭内置屏即启用一次性自动恢复监听
- **WHEN** 存在至少一块有效活动外接显示器，用户执行 `screenctl builtin off`、`screenctl builtin off --auto-restore` 或在内置屏活动时执行 `screenctl builtin toggle`
- **THEN** 系统先清理可能存在的旧监听进程，关闭内置屏，派生独立的一次性后台监听进程，将其 PID 写入 `/tmp/screenctl-restore.pid`，向 `stdout` 输出已关闭并启用自动恢复监听的提示，主命令立即返回退出码 `0`

#### Scenario: 显式传入 --no-auto-restore 时不启动监听进程
- **WHEN** 存在至少一块有效活动外接显示器，用户执行 `screenctl builtin off --no-auto-restore` 或在内置屏活动时执行 `screenctl builtin toggle --no-auto-restore`
- **THEN** 系统清理可能存在的旧监听进程并关闭内置屏，不派生任何后台监听进程，向 `stdout` 输出已关闭（未启用自动恢复监听）的提示，返回退出码 `0`

#### Scenario: 监听进程派生失败时自动回滚恢复内置屏
- **WHEN** 默认自动恢复开启模式下内置屏已关闭但派生监听子进程失败
- **THEN** 系统立即重新启用内置屏，向 `stderr` 输出派生监听失败及已回滚恢复的错误信息，并返回非 0 退出码

#### Scenario: 拔掉全部外接显示器时自动恢复并退出
- **WHEN** 一次性恢复监听进程运行期间，所有真实在位外接显示器断开导致在位外接屏数量归零（自动过滤系统无头虚拟占位屏）
- **THEN** 监听进程将内置屏重新启用并确认内置屏变为活动状态后，移除 `/tmp/screenctl-restore.pid`（仅当文件内容与自身 PID 一致时）并自行退出

#### Scenario: 内置屏已被外部或手动恢复时监听进程自动退出
- **WHEN** 一次性恢复监听进程运行期间检测到内置屏已变为活动状态
- **THEN** 监听进程清理自身对应的 `/tmp/screenctl-restore.pid` 并立即退出

#### Scenario: 执行 on 时自动清理旧监听进程
- **WHEN** `/tmp/screenctl-restore.pid` 记录了一个仍在运行的 `screenctl` 监听进程，用户执行 `screenctl builtin on`（或由 `screenctl builtin toggle` 触发开启）
- **THEN** 系统向该监听进程发送终止信号并清理 `/tmp/screenctl-restore.pid`，同时恢复内置屏开启

