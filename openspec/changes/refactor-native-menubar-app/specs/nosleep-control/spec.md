## MODIFIED Requirements

### Requirement: 合盖防休眠状态读取
应用 MUST 在普通用户权限下读取系统全局 SleepDisabled 和供电来源，并准确区分已开启、已关闭与未知。

#### Scenario: 正常读取防休眠开启状态
- **WHEN** 系统返回 SleepDisabled 为 1
- **THEN** 面板显示开启和供电来源，无需授权

#### Scenario: 正常读取防休眠关闭状态
- **WHEN** 系统返回 SleepDisabled 为 0
- **THEN** 面板显示关闭以及当前供电来源，无需授权

#### Scenario: pmset 输出异常或执行失败
- **WHEN** 查询失败、字段缺失或数值无效
- **THEN** 显示未知状态与可重试的错误，不能误报已关闭

## REMOVED Requirements

### Requirement: nosleep 子命令控制（on / off / toggle）
**Reason**: GUI 没有交互式终端。
**Migration**: 通过菜单栏合盖防休眠开关和系统授权修改电源设置。

## ADDED Requirements

### Requirement: 图形授权与风险提示
应用 MUST 仅在用户要求修改时申请系统管理员授权，仅允许切换全局防休眠布尔值，不保存密码，操作后读回校验，与屏幕开关保持独立。

#### Scenario: 开启并切换至电池
- **WHEN** 用户开启防休眠或防休眠开启时拔掉电源
- **THEN** 提醒设置持续生效及合盖装包风险，电池供电时特别提示发热与耗电

#### Scenario: 用户取消或操作失败
- **WHEN** 用户取消授权、没有权限或写入未生效
- **THEN** 提示失败，显示实际或未知状态，不自动重试提权

#### Scenario: 恢复正常休眠
- **WHEN** 用户请求关闭防休眠且授权成功
- **THEN** 读回确认 SleepDisabled 为 0 后显示关闭
