# Change: 重构 CLI 为对称子命令结构（`builtin` / `nosleep`）并要求显式动作参数

## Why

初版 `screenctl` 的顶层命令存在结构不对称：`on` / `off` / `toggle`（及无参数调用）隐式作用于 MacBook 内置屏，而 `nosleep` 则使用二级子命令 `nosleep [on | off | toggle]`。用户在实际使用时容易将顶层 `on`/`off` 误解为全局总开关或 `nosleep` 的前置条件，且无参数直接触发切屏或省略子动作默认 `toggle` 容易引发误操作。

## What Changes

- **BREAKING** 移除顶层裸命令 `screenctl on`、`screenctl off`、`screenctl toggle`，统一迁移至 `screenctl builtin <on | off | toggle>`，使内置屏控制（`builtin`）与防休眠控制（`nosleep`）成为平级、对称的独立功能模块。
- **BREAKING** 修改无参数调用 `screenctl` 的默认行为：由隐式执行 `toggle` 改为默认输出帮助信息（等价于 `-h` / `--help`），退出码 `0`，零副作用。
- **BREAKING** 强制 `builtin` 与 `nosleep` 必须显式指定动作参数 `on | off | toggle`；省略动作（如直接执行 `screenctl builtin` 或 `screenctl nosleep`）时拒绝执行，向 `stderr` 输出错误与用法说明并以退出码 `2` 退出。
- 对移除的旧顶层命令 `screenctl on` / `off` / `toggle` 在报错时给出清晰的迁移提示（如提示改用 `screenctl builtin off`），仍返回退出码 `2`。
- 保持 `builtin` 与 `nosleep` 完全解耦（不把 `builtin on` 设为 `nosleep on` 的强制前置依赖）；仅在用户显式关闭自动恢复（`builtin off --no-auto-restore`）导致内置屏禁用且无监听守护时，于 `nosleep on` 输出中补充一行非阻塞安全提醒。
- 同步更新 `README.md` 与帮助文本中的全部命令示例，并重新编译验证 `./screenctl`。

## Capabilities

### Modified Capabilities
- `cli-interface-and-status`: 更新顶层子命令路由、无参数默认 `help`、显式子动作校验与帮助文档契约。
- `builtin-display-control`: 将内置屏控制命令入口从顶层 `off`/`on`/`toggle` 迁移至 `builtin <off | on | toggle>`，保持安全校验与默认开启的一次性拔线自动恢复机制不变。
- `nosleep-control`: 将 `nosleep` 的动作参数由可选（默认 `toggle`）改为必选（`on | off | toggle`），明确与 `builtin` 无强制依赖，并补充“内置屏禁用且无自动恢复监听”时的非阻塞提醒。

## Impact

- 源码变更集中在单文件 [screenctl.swift](source-file://dev-94535db42c9d/Users/kesongliu/workspace/tools/screenctl/screenctl.swift) 的 CLI 命令枚举、参数解析器、帮助文本与 `handleNoSleep` 提示逻辑。
- 不改动 CoreGraphics 私有 API 调用、拔线自动恢复监听架构（`--internal-watch-restore` / `--internal-restore-once`）、`pmset` 调用路径及 `sudoers` 规则。
- 同步更新 [README.md](source-file://dev-94535db42c9d/Users/kesongliu/workspace/tools/screenctl/README.md) 并重新构建 [screenctl](source-file://dev-94535db42c9d/Users/kesongliu/workspace/tools/screenctl/screenctl)。
