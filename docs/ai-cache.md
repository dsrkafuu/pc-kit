# AI 应用缓存清理

[工具索引](../README.md) · [Windows 命令](../windows/README.md) · [macOS 命令](../macos/README.md)

两个平台使用相同的五个应用名，默认全部选中。需要缩小范围时，在 Windows 使用 `-App ChatGPT,OpenCode`，在 macOS 使用 `--app ChatGPT,OpenCode`。名称不区分大小写。旧的 `VSCodeCopilot` 和 `copilot` 都会选中整个 VS Code 组，包括编辑器缓存。Antigravity 也可写作 `agy`。

## 清理范围

| 应用名 | 默认候选项 | 保留项 |
| --- | --- | --- |
| `ChatGPT` | 桌面端的浏览器和 GPU 缓存、崩溃诊断。macOS 还检查 `com.openai.chat` 的 `fsCachedData` 和日志 | 登录、Local Storage、IndexedDB、应用配置 |
| `Codex` | 桌面端和 CLI 的缓存、模型列表、日志、文档缓存、review 临时对象、过期状态临时文件 | 会话、归档、工作树、记忆、附件、插件、运行时、SQLite 和凭据 |
| `VSCode` | 稳定版和 Insiders 的浏览器缓存、CachedData、CachedExtensionVSIXs，Copilot 嵌入缓存、调试和 Agent Host 日志，以及 CLI 的日志和指定缓存 | 设置、已安装扩展、历史记录、工作区、聊天、Agent 数据和备份 |
| `Antigravity` | Antigravity 和 Antigravity IDE 的浏览器缓存、日志、崩溃报告，`.gemini/antigravity/cache/marketplaces` 和 CLI 的更新日志缓存 | brain、conversations、媒体、插件数据、终端和二进制文件 |
| `OpenCode` | `ai.opencode.desktop` 中的浏览器缓存和崩溃诊断、模型目录和指定日志 | `opencode.db`、auth.json、配置、会话、快照、依赖和 CLI |

浏览器缓存按名称选择，例如 Cache、Code Cache、GPUCache 和着色器缓存。不会清空整个应用目录。平台实现不同，实际候选项以预览为准。

## 使用顺序

1. 用 `-WhatIf` 或 `--dry-run` 检查候选路径和空间估算。应用运行时也可以预览。
2. 退出选中的应用和 CLI。工具不会强制结束进程。移除预览参数并保留原来的应用选择，确认后再清理。
3. 必要时检查日志。Windows 写入 `windows/maintenance-logs/`，macOS 写入 `~/Library/Logs/ai-app-cache-cleanup/`。预览不会写日志。

`-Yes` 或 `--yes` 跳过脚本的交互确认，仍会检查运行进程。若部分文件被占用，待应用退出后重新预览即可。

## 特殊路径

- Codex 遵循 `CODEX_HOME`、`CODEX_SQLITE_HOME` 和配置中的 `sqlite_home`。自定义 SQLite 目录及与它重叠的候选项受保护。Windows 还会检查超过 7 天的沙箱诊断日志。
- `-IncludePluginCaches` / `--include-plugin-caches` 仅增加 Codex 远程插件安装暂存。运行时安装暂存选项为 `-IncludeRuntimeCaches` / `--include-runtime-caches`。两项均要求整棵暂存目录至少 7 天未修改。
- Copilot 遵循 `COPILOT_HOME` 和 `COPILOT_CACHE_HOME`。仅清理日志目录中的指定文件、扩展诊断日志，以及缓存根下的 marketplaces 和 mcp-tools。
- OpenCode 使用 `XDG_CACHE_HOME` 和 `XDG_DATA_HOME`，默认分别为 `~/.cache` 和 `~/.local/share`。只匹配 `opencode/models.json`、[模型列表刷新产生的数字后缀临时文件](https://github.com/anomalyco/opencode/issues/52273)和 [opencode/log](https://opencode.ai/docs/troubleshooting/) 下的 `.log` 文件及数字轮转日志。不会清空整个 `~/.cache/opencode`。
