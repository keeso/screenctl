## Why

日常切换 MacBook 内置屏和合盖防休眠需要打开终端，用户也很难及时发现拔电后仍在防休眠。将控制和状态放进一个原生菜单栏应用，让这些操作和风险提示随时可见。

## What Changes

- **BREAKING** 移除公开 CLI、参数解析、终端输出契约和命令行安装目标。发布物改为一个 ScreenCtl.app，保留 Git 中的历史版本。
- 直接调用 Swift 显示控制模块，保留会话级开关、外接屏校验和拔线恢复。主进程负责监听，必要时仅用同一可执行文件启动一次短命恢复任务。
- 通过系统管理员授权修改合盖防休眠，持续显示电池与发热风险。加入可选登录启动和退出安全检查。
- 使用系统框架、本地签名与 Makefile，面向 Apple Silicon、macOS 13 及以上系统。

## Capabilities

### New Capabilities

- `menubar-app` 提供原生状态面板、事件刷新、登录启动、退出保护和单应用交付。

### Modified Capabilities

- `cli-interface-and-status` 移除终端入口、输出、构建及安装约定。
- `builtin-display-control` 改为应用内触发与监听，保留关屏保护与拔线恢复语义。
- `nosleep-control` 在应用中显示真实电源状态，改用图形化授权和风险提醒。

## Impact

替换单文件 CLI 源码、Makefile 和使用文档，无第三方库，无网络监听或常驻特权服务。已安装的旧命令、免密规则和系统电源设置不会随迁移被自动改写。依赖私有显示符号的系统兼容性风险仍存在。
