# nosleep-control Specification

## Purpose
提供独立于屏幕控制的合盖防休眠开关与状态查询能力，封装 macOS `pmset` 权限调用与准确的状态解析，并在开启时给出清晰的全局防休眠及合盖过热风险提示。
## Requirements
### Requirement: 合盖防休眠状态读取
系统 MUST 能够在无需 `sudo` 权限的前提下，通过查询系统电源配置获取当前 `SleepDisabled` 状态，并结合当前供电来源（AC Power / Battery Power）向用户准确呈现防休眠状态。

#### Scenario: 正常读取防休眠关闭状态
- **WHEN** 系统电源设置中 `SleepDisabled` 为 `0`
- **THEN** 状态查询解析结果为防休眠关闭（`off` / `SleepDisabled = 0`），不触发 `sudo` 提权

#### Scenario: 正常读取防休眠开启状态
- **WHEN** 系统电源设置中 `SleepDisabled` 为 `1`
- **THEN** 状态查询解析结果为防休眠开启（`on` / `SleepDisabled = 1`），不触发 `sudo` 提权

#### Scenario: pmset 输出异常或执行失败
- **WHEN** 读取电源状态的子进程返回非 0 退出码或输出中无法解析 `SleepDisabled` 字段
- **THEN** 系统向 `stderr` 输出明确的解析失败错误信息，并返回非 0 退出码

### Requirement: nosleep 子命令控制（on / off / toggle）
系统 MUST 支持 `screenctl nosleep [on | off | toggle]` 子命令（省略子参数时默认执行 `toggle`），通过调用系统提权工具执行 `pmset` 修改 `disablesleep` 状态，保持终端交互能力以允许输入 `sudo` 密码，同时兼容预先配置的 `sudoers` 免密规则。

#### Scenario: 开启合盖防休眠
- **WHEN** 用户执行 `screenctl nosleep on`
- **THEN** 系统调用 `/usr/bin/sudo` 执行 `/usr/bin/pmset -a disablesleep 1`，成功后向 `stdout` 输出已开启防休眠的状态提示及“macOS `SleepDisabled` 为系统全局开关，装包/拔电前请务必执行 `screenctl nosleep off` 以防过热”的安全警示，并返回退出码 `0`

#### Scenario: 关闭合盖防休眠
- **WHEN** 用户执行 `screenctl nosleep off`
- **THEN** 系统调用 `/usr/bin/sudo` 执行 `/usr/bin/pmset -a disablesleep 0`，成功后向 `stdout` 输出已恢复正常休眠的提示，并返回退出码 `0`

#### Scenario: 切换合盖防休眠状态
- **WHEN** 用户执行 `screenctl nosleep` 或 `screenctl nosleep toggle`
- **THEN** 系统先无特权读取当前 `SleepDisabled` 状态，若当前为 `0` 则执行 `on` 流程，若当前为 `1` 则执行 `off` 流程

#### Scenario: 电池供电下开启防休眠给出额外警示
- **WHEN** 当前供电来源为电池供电（Battery Power），用户执行 `screenctl nosleep on`（或由 `toggle` 切换为开启）
- **THEN** 系统在成功提示外额外醒目警示当前处于电池供电状态，合盖将持续耗电与发热

#### Scenario: sudo 认证失败或 pmset 执行失败
- **WHEN** 用户取消 `sudo` 认证、权限不足或 `pmset` 返回非 0 退出码
- **THEN** 系统向 `stderr` 输出执行失败信息，并以非 0 退出码退出

