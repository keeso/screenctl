## REMOVED Requirements

### Requirement: 统一状态查询（status）
**Reason**: 用户在图形界面查看实时系统状态。
**Migration**: 打开菜单栏面板查看显示器、拔线恢复及电源状态。

### Requirement: POSIX 标准流与退出码规范
**Reason**: 无公开命令行入口。
**Migration**: 从面板查看错误和操作反馈。

### Requirement: 单文件构建、安装与使用文档交付
**Reason**: 交付物变更为本地签名的 macOS 应用。
**Migration**: 使用应用构建及安装目标，原命令行程序不自动删除。

### Requirement: 对称功能子命令与显式动作参数解析
**Reason**: 统一改用原生菜单栏控件。
**Migration**: 用户在面板切换开关，依赖命令行的脚本需继续使用历史版本。
