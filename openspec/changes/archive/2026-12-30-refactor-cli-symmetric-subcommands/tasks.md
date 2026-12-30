## 1. CLI 命令模型与参数解析重构

- [x] 1.1 更新 `screenctl.swift` 中的 `Command` / 动作枚举与 `usageText`：采用 `builtin <on | off | toggle> [options]`、`nosleep <on | off | toggle>`、`status`、`-h`/`--help`，并将无参数 `screenctl` 改为默认 `.help`
- [x] 1.2 重构 `parseArguments`：强制 `builtin` 与 `nosleep` 必须显式指定 `on | off | toggle`；移除顶层裸命令 `on` / `off` / `toggle` 并在误输入时返回带迁移提示（`screenctl builtin <cmd>`）的用法错误（退出码 `2`）；保持 `builtin off` / `builtin toggle` 对 `--auto-restore` / `--no-auto-restore` 的互斥校验及 `builtin on` 拒绝多余参数

## 2. 防休眠软提醒与主入口适配

- [x] 2.1 在 `handleNoSleep` 中保持 `nosleep` 与 `builtin` 解耦（不强制依赖 `builtin on`），并在 `nosleep on` 成功后检查若内置屏为 `inactive` 且无活跃自动恢复监听进程，额外向 `stdout` 输出非阻塞提醒
- [x] 2.2 更新 `main()` 命令分发与所有命令提示文案中的旧命令引用

## 3. 文档同步、编译与安全验收

- [x] 3.1 更新 `README.md` 中的全部命令示例与应急恢复说明为新版对称子命令（`screenctl builtin <on | off | toggle>`、`screenctl nosleep <on | off | toggle>`、无参数展示帮助）
- [x] 3.2 执行 `swiftc -O -warnings-as-errors -typecheck screenctl.swift` 与 `make build` 验证零警告编译，运行 `openspec validate refactor-cli-symmetric-subcommands --strict` 校验规范
- [x] 3.3 执行非破坏性 CLI 验收（不切换内置屏、不修改系统 `pmset`）：验证无参数 `screenctl` 与 `-h`/`--help` 输出至 `stdout`（退出码 `0`）、`./screenctl status`（退出码 `0`），以及省略动作（`./screenctl builtin`、`./screenctl nosleep`）、旧顶层命令（`./screenctl off`、`./screenctl on`、`./screenctl toggle`）和非法选项均输出至 `stderr` 并返回退出码 `2`
