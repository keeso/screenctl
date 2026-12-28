## 1. 核心数据结构与 CLI 参数解析

- [x] 1.1 创建 `screenctl.swift` 基础框架，定义子命令枚举（`off`、`on`、`toggle`、`nosleep`、`status`、`help` 及隐藏内部监听模式）、POSIX 标准输出/错误输出辅助函数与统一退出码约定
- [x] 1.2 实现命令行参数解析逻辑：无参数默认 `toggle`、`off`/`toggle` 默认开启自动恢复监听并支持 `--no-auto-restore` / `--auto-restore`（两者互斥）、`nosleep` 支持 `[on | off | toggle]`（默认 `toggle`）、`-h`/`--help` 帮助文本及非法参数错误拦截

## 2. 内置屏控制与安全校验

- [x] 2.1 实现 CoreGraphics 动态符号加载封装（`dlsym(RTLD_DEFAULT, ...)` 加载 `CGSConfigureDisplayEnabled` 与 `CGSGetDisplayList`）及符号缺失错误处理
- [x] 2.2 实现显示器状态查询：使用 `CGGetOnlineDisplayList` 统计有效活动外接屏（`CGDisplayIsBuiltin == 0 && CGDisplayIsActive != 0 && CGDisplayIsAsleep == 0` 且宽高 `> 1`），结合 `CGSGetDisplayList` 定位内置屏（含已禁用状态）及其活动状态
- [x] 2.3 实现内置屏事务控制（`CGBeginDisplayConfiguration` → `CGSConfigureDisplayEnabled` → `CGCompleteDisplayConfiguration(..., .forSession)`，异常时 `CGCancelDisplayConfiguration`）
- [x] 2.4 实现 `off`（含无有效活动外接屏安全拦截、幂等处理、默认启动监听与派生失败自动回滚）、`on`（含旧监听进程清理与幂等处理）及 `toggle` 控制流

## 3. 默认开启的一次性拔线自动恢复监听

- [x] 3.1 实现 `/tmp/screenctl-restore.pid` 管理与安全清理逻辑（通过 `proc_pidpath` 校验目标进程确为 `screenctl` 后发送 `SIGTERM`，且删除 PID 文件前核对 PID 匹配）
- [x] 3.2 实现父进程派生脱离终端的后台监听子进程逻辑（通过 `Process` 自执行隐藏监听参数，重定向 stdio 至 `/dev/null`，先清理旧进程并写入新 PID；派生失败时立即回滚启用内置屏）
- [x] 3.3 实现一次性监听子进程主循环：`setsid()`、`SIGTERM`/`SIGINT` 信号处理、`NSApplication.shared`（`.prohibited`）初始化、`CGDisplayRegisterReconfigurationCallback`（过滤 `.beginConfigurationFlag`）+ 2 秒低频 `CFRunLoopTimer` 兜底、启动后即刻状态复核，以及检测到活动外接屏归零或内置屏恢复时带重试自动恢复、清理 PID 文件并立即退出

## 4. 防休眠控制与状态查询（nosleep & status）

- [x] 4.1 实现无特权电源状态查询：调用 `/usr/bin/pmset -g` 解析 `System-wide power settings:` 下的 `SleepDisabled` 值，并读取当前供电来源（`AC Power` / `Battery Power`）
- [x] 4.2 实现 `nosleep [on | off | toggle]`：继承终端 I/O 调用 `/usr/bin/sudo /usr/bin/pmset -a disablesleep 1|0`（按用户最终确认方案调整参数或可选 `--auto-off`），输出状态提示及全局防休眠/电池供电防过热警示
- [x] 4.3 实现 `status` 子命令：汇总输出内置屏状态（Display ID 与是否活动）、活动外接屏数量与 ID 列表、当前 `SleepDisabled` 防休眠状态与供电来源，以及活动中的拔线恢复监听状态

## 5. 构建脚本与文档交付

- [x] 5.1 创建 `Makefile`，实现 `build`（`swiftc -O screenctl.swift -o screenctl`）、`install`（安装至 `/usr/local/bin/screenctl`）与 `uninstall` 三个 target
- [x] 5.2 创建 `README.md`，记录构建安装方式、常用子命令示例（含默认拔线恢复与 `--no-auto-restore`）、精确 `sudoers` 免密配置示例，以及 CoreGraphics 私有 API、应急恢复与合盖散热风险说明

## 6. 编译与安全验收测试

- [x] 6.1 执行 `make build` 验证零警告、零错误编译通过
- [x] 6.2 在不实际关闭内置屏、不修改系统 `pmset` 配置的前提下，验证 `./screenctl --help`、`./screenctl -h`、`./screenctl status` 及非法参数的 `stdout`/`stderr` 与退出码表现
- [x] 6.3 确认无外接显示器场景下的 `off` 安全拦截逻辑（若当前接有外接屏，通过代码核查或受控只读检查确认拦截分支正确，绝不在未获确认时关闭当前内置屏或改动 `pmset`）
