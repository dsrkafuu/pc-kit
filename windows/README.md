# Windows 工具

[返回工具索引](../README.md) · [KOOK Quiet 安装、设置与恢复](kook-quiet/README.md)

## PowerShell 脚本

| 工具 | 用途 | 执行前检查 |
| --- | --- | --- |
| [AI 应用缓存清理](cleanup-ai-app-cache.ps1) | 清理 Codex、官方 DSH、VS Code Copilot 的缓存和日志 | 先用 `-WhatIf` 预览，清理前退出所选应用 |
| [注册表清理](context-menu-encoding-fix.ps1) | 删除 HKLM 中与 HKCU 重名的顶层空类项 | 先用 `-WhatIf` 逐项核对，实际删除需要管理员权限 |
| [虚拟化安全检查](check-windows-virtualization-security.ps1) | 查看 Hyper-V、VBS 和相关安全能力 | 只读，管理员权限可获取更完整的结果 |
| [SDR 白值检查](check-sdr-white-level.ps1) | 读取活动显示器的 SDR 白值和参考亮度 | 只读，普通用户即可运行 |

## 通用约定

- 示例使用 PowerShell 7。使用 Windows PowerShell 5.1 时，将 `pwsh` 换成 `powershell.exe`。
- 从本目录运行示例命令，或把脚本路径替换为绝对路径。
- 修改型脚本优先使用 `-WhatIf`。
- `-Yes` 只跳过脚本自己的文字确认，仍保留 PowerShell 的 `-Confirm` 机制。
- 不要在脚本运行期间手动替换、挂载或重定向候选目录。
- 维护日志写入 `windows/maintenance-logs`，该目录已被 Git 忽略。
- 实际清理按文件容错：单个文件被占用或拒绝访问时会记录并继续处理其他候选项，末尾以 `Completed with warnings` 汇总；待占用自然释放后可再次运行重试，无需为清理停止常驻服务。
- AI 清理脚本在 MSIX 应用容器内会从用户注册的 `Local AppData` 位置解析真实缓存目录，修正沙箱重定向导致的漏扫。容器内进程列表不完整，因此只允许 `-WhatIf`；实际清理须在普通 PowerShell 窗口中运行。

## 清理 AI 应用缓存

[cleanup-ai-app-cache.ps1](cleanup-ai-app-cache.ps1)

脚本只支持 `Codex`、`DSH`、`VSCodeCopilot`，默认检查三者。`DSH` 指 DeepSeek 官方桌面版，不再适配第三方 DSH Desktop，旧参数 `DSHDesktop` 会报错。使用 `-App` 可以选择任意组合：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\cleanup-ai-app-cache.ps1 -App DSH -WhatIf
pwsh -NoProfile -ExecutionPolicy Bypass -File .\cleanup-ai-app-cache.ps1 -App Codex,DSH,VSCodeCopilot -WhatIf
```

### Codex

默认模式只包含已确认可重新生成、且不依赖保留用户状态的数据：

- `%USERPROFILE%\.codex\cache` 和模型目录缓存；
- `%USERPROFILE%\.codex\log`（如果启用了默认 CLI 日志目录）；
- Codex Desktop App Container 的浏览器 HTTP、代码、GPU、着色器、组件包、崩溃及诊断缓存；
- 同时检查所有 `OpenAI.Codex_*` 应用容器和普通安装版 `%APPDATA%\Codex\web\Codex`，不再只选一个目录，也不要求 `Default` 已存在；浏览器根目录和各分区均按缓存名称白名单扫描；
- 浏览器 `Default`、顶层 `codex-browser-app` 以及 `Default\Partitions\codex-*`（包括 MCP 分区）下按名称列出的缓存，保留分区本身及站点数据；
- Codex App Container 中的 C/C++ IntelliSense `ipch` 缓存；
- 所有上述 App Container 中的 App 日志，以及 `%LOCALAPPDATA%\Codex\Logs`；
- `%TEMP%` 和用户 `%LOCALAPPDATA%\Temp` 下的 OpenAI Docs 缓存和 Codex review 临时对象；
- 超过 7 天的 `.sandbox\sandbox.*.log`、`sandbox-*.log` 和 global-state 临时文件。

脚本明确排除：

- `sessions`、`archived_sessions` 和任务历史；
- `logs_2.sqlite`、`state_5.sqlite`、`thread_history_1.sqlite` 等状态数据库；
- `auth.json`、`config.toml` 和浏览器登录/站点存储；
- 整个 `.sandbox-bin`（包括旧版 command runner）、`plugins\.plugin-appserver`、`plugins\cache` 等已安装插件及运行时；
- `%USERPROFILE%\.cache\codex-runtimes\codex-primary-runtime` 当前运行时；
- `.sandbox` 中未达到 7 天的诊断日志、sandbox 状态标记和 ACL 状态；
- 项目目录、工作树和附件。

新版的 `.codex\sqlite`、`memories_extensions`、`pets`、`dictation-history` 和 `.sandbox-secrets`，以及浏览器的 `artifact-sessions`、`executor-plugins`、`storage-cache`、`windows-msix-updater` 均作为保护区。`OpenAI.CodexPrimaryRuntime.*` MSIX 框架包、`codex-primary-runtime.previous-*`、容器中的 `primary-download` 和 `codex-windows-runtime-framework-*` 不纳入清理。

`-IncludePluginCaches` 为兼容现有调用保留，但已收窄为 `%USERPROFILE%\.codex\plugins\.remote-plugin-install-staging` 中整个目录树均超过 7 天未修改的子目录。`plugins\cache` 存放实际加载的已安装插件，`.tmp` 混有 marketplace 数据和维护锁，两者始终保留。

浏览器可能自动重启插件目录中的 `extension-host.exe`，Windows 也可能让 `codex-windows-sandbox-service.exe` 常驻。这两类进程不阻止缓存清理，不需要强制结束或禁用服务。脚本保留它们的安装目录、全部 `.sandbox-bin` 二进制和沙箱状态；过期诊断日志若被占用则按文件跳过。其他插件/app-server 进程仍会阻止清理；任何从可选运行时安装暂存目录执行的进程也仍会阻止清理。

Codex 运行时安装暂存默认不删除。只有显式传入 `-IncludeRuntimeCaches` 时，才会包含 `%USERPROFILE%\.cache\codex-runtimes\codex-runtime-install-*` 中整个目录树均超过 7 天未修改的暂存目录；删除前会重新检查时间，`codex-primary-runtime` 当前运行时始终保留。

### DSH（DeepSeek 官方桌面版）

清理 `%APPDATA%\@deepseek-ai\dsh-desktop` 下的 Electron `Cache`、`Code Cache`、`GPUCache`、`DawnGraphiteCache`、`DawnWebGPUCache`、`GrShaderCache`、`ShaderCache`、`GPUPersistentCache`、`logs` 和 `Crashpad`；另检查 `%LOCALAPPDATA%\@deepseek-aidsh-desktop-updater\installer-logs` 中的 `extract-failure-*.log`、`directory-failure-*.log`，只删除匹配的诊断文件。这些报告位置以 [DSH 官方打包文档](https://github.com/deepseek-ai/deepseek-harness/blob/master/apps/desktop/packaging/README.md) 为依据。

`desktop\settings.json`、浏览器站点存储、窗口状态、安装目录以及 `%LOCALAPPDATA%\@deepseek-aidsh-desktop-updater` 中的安装包、blockmap 和待安装更新均保留。`DSH_HOME`（默认 `%USERPROFILE%\.dsh`）整体作为保护区，包括 profiles、sessions、storages 和凭据；即使它位于候选缓存目录内，也会拒绝清理重叠的目标。

### VS Code Copilot（含 `.copilot`）

默认清理以下已知位置，不依赖 Copilot 是否以独立扩展安装：

- `%USERPROFILE%\.copilot\logs\*.log` 和 `logs\extensions`，保留日志锁文件；`COPILOT_HOME` 设置后改用该位置；
- `%APPDATA%\Code\User\globalStorage\github.copilot-chat` 下的 `commandEmbeddings-*.json`、`settingEmbeddings-*.json` 和 `debug-logs`；同时检查 `User\profiles\*\globalStorage\github.copilot-chat`；
- `%APPDATA%\Code\logs\*\window*\exthost\GitHub.copilot-chat` 和 `GitHub.copilot` 诊断日志。
- `%APPDATA%\Code\logs\*` 下的 `agenthost.log` 和 `agentHostTelemetry.log`。新版核心 Agent Host 的日志与扩展日志分开存放，其中可能也包含其他 agent 的诊断信息。

`.copilot` 中的 `session-state`、`command-history-state`、`worktrees`、`session-store.db*`、`ide` 锁和状态、配置、凭据、插件、自定义指令及 skills 全部保留。Copilot 的图片附件、`copilotCli`、会话数据库、VS Code 的 `agent-host`（含插件和 endpoint 状态）、workspaceStorage、chatSessions、chatEditingSessions、state.vscdb、History 和 Backups 也不清理。

此配置针对当前 Windows VS Code 稳定版的默认用户数据目录。不会清理 VS Code 通用的 Cache、CachedData、CachedExtensionVSIXs，也不会扫描远程主机或整个 `.copilot`。由于 `.copilot` 日志可由独立 CLI 和 Insiders 共用，发现这些 Copilot/Code 进程时也会阻止实际清理。

### 使用方式

预演全部支持的应用：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\cleanup-ai-app-cache.ps1 -WhatIf
```

只预演官方 DSH：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\cleanup-ai-app-cache.ps1 -App DSH -WhatIf
```

只预演 Copilot（包括 `.copilot` 日志）：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\cleanup-ai-app-cache.ps1 -App VSCodeCopilot -WhatIf
```

包含 Codex 旧插件安装暂存的预演：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\cleanup-ai-app-cache.ps1 -IncludePluginCaches -WhatIf
```

预演 Codex 运行时安装暂存：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\cleanup-ai-app-cache.ps1 -App Codex -IncludeRuntimeCaches -WhatIf
```

交互式清理：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\cleanup-ai-app-cache.ps1
```

跳过脚本确认：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\cleanup-ai-app-cache.ps1 -Yes
```

Codex 配置会遵循 `CODEX_HOME`，未设置时使用 `%USERPROFILE%\.codex`。脚本保护 `CODEX_SQLITE_HOME`，也保守读取 `config.toml` 和 `*.config.toml` 中的所有 `sqlite_home` 声明（包括未激活的 profile）。支持单行 literal/basic 字符串及 `~/` 前缀；不支持的写法或相对路径会阻止清理。SQLite 保护区及其祖先候选目录都不会删除。脚本同时优先只读发现 `%LOCALAPPDATA%\Packages\OpenAI.Codex_*` 包族目录，并以 `OpenAI.Codex_2p2nqsd0c76g0` 作为兼容回退。`CODEX_HOME`、`CODEX_SQLITE_HOME`、`DSH_HOME`、`COPILOT_HOME` 必须是完整绝对路径，且不能指向磁盘根目录。

所有候选目标都会经过允许根目录、保护区及路径祖先检查，脚本不会删除应用主目录或临时目录本身。遇到 junction、symlink 或状态数据库时，会跳过整个候选目标并警告；枚举不会跟随重解析点。无法完整读取的目录也会跳过，避免把不完整扫描当成可安全清理。删除前再次验证边界，单个文件被占用时继续处理其他文件。

所选应用仍运行时允许预览，但脚本会阻止实际删除。Codex 需要退出桌面主程序、CLI、app-server 和运行时目录下的其他运行组件，允许上述浏览器 extension host 和沙箱服务常驻；DSH 需要退出 `DeepSeek Harness`、`dsh` 和安装目录下的相关进程；Copilot 需要退出 VS Code、Copilot CLI 及相关后台进程。脚本不会结束进程、停止服务或修改服务启动方式。

Codex 的用户配置位置和可用配置项以 [OpenAI Configuration Reference](https://learn.chatgpt.com/docs/config-file/config-reference) 为准。Desktop 缓存布局属于实现细节，每次大版本更新后都应重新运行 `-WhatIf` 检查。

## 清理重复的空注册表类项

[context-menu-encoding-fix.ps1](context-menu-encoding-fix.ps1)

文件名是历史遗留名称。脚本不会修改字符编码；它实际执行的是注册表清理：

1. 比较 `HKCU:\Software\Classes` 和 `HKLM:\SOFTWARE\Classes` 的顶层键名；
2. 只选择在两边重名、且 HKLM 项没有子项和数值的键；
3. 删除前再次检查目标仍为空；
4. 默认把两个 Classes 根导出为带时间戳的桌面 `.reg` 备份；
5. 对每个候选项调用 PowerShell `ShouldProcess`。

只读预演：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\context-menu-encoding-fix.ps1 -WhatIf
```

管理员 PowerShell 中执行：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\context-menu-encoding-fix.ps1
```

已有等价备份时才考虑跳过备份：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\context-menu-encoding-fix.ps1 -SkipBackup
```

这是高风险维护脚本。候选项为空不等于一定无用，实际删除前仍应逐项检查。脚本不再强制暂停或要求重启电脑；只有资源管理器行为仍未刷新时，才需要重启 Explorer。

## 检查 Hyper-V / VBS 安全状态

[check-windows-virtualization-security.ps1](check-windows-virtualization-security.ps1)

这是纯只读脚本，检查：

- Microsoft Hypervisor 是否实际运行；
- VBS 和 Windows Hello VBS / KeyGuard；
- Credential Guard、Memory Integrity / HVCI；
- LSA Protection 和内核硬件堆栈保护；
- `LsaIso`、`SecureSystem` 等隔离进程；
- BCD 中的 `hypervisorlaunchtype`、`vsmlaunchtype`；
- Hyper-V、Virtual Machine Platform、WSL、Sandbox、Application Guard、Containers 等可选组件。

运行：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\check-windows-virtualization-security.ps1
```

输出状态：

- `ON`：检测到对应能力已配置或正在运行；
- `OFF`：数据源明确表示未开启；
- `INFO`：描述性状态，不能简单归类为开或关；
- `UNKNOWN`：权限不足、数据源不可用或命令结果无法可靠解析。

管理员 PowerShell 可以读取更完整的 BCD 和 Windows Optional Features 状态。脚本末尾的 `PASS` 只表示本次检查未发现 Hypervisor、VBS、`SecureSystem` 或 `LsaIso` 正在运行，不是完整安全审计。
如果关键数据源不可用且又没有直接发现运行证据，脚本会输出 `INCOMPLETE`，不会把 UNKNOWN 误报为已开启。

任务管理器显示“虚拟化：已启用”只表示 BIOS/UEFI 中的 CPU 虚拟化能力可用，不等于 Hyper-V 或 VBS 正在运行。CBS、`TiWorker` 和 `TrustedInstaller` 属于 Windows 组件维护，也不是 VBS 运行证据。

## 检查 SDR 白值

[check-sdr-white-level.ps1](check-sdr-white-level.ps1)

脚本通过 `QueryDisplayConfig` 获取活动显示路径，并逐条展示所有活动显示器。Windows 成功返回 SDR 白值时会计算参考亮度；查询失败时仍显示显示器名称和错误码。它不会更改 HDR 开关、亮度、ICC 配置或显示拓扑。

运行：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\check-sdr-white-level.ps1
```

Windows 返回的原始值是以 1000 缩放的 80 nits 倍数：

```text
nits = SDRWhiteLevel / 1000 × 80
```

这一换算来自 [Microsoft DISPLAYCONFIG_SDR_WHITE_LEVEL 文档](https://learn.microsoft.com/windows/win32/api/wingdi/ns-wingdi-displayconfig_sdr_white_level)。脚本显示的 Windows 设置滑块位置只是经验估值；Windows API 没有承诺该滑块换算关系。203 nits 也只是常用参考目标，不代表系统自动推荐值。

## 维护检查清单

脚本或 Windows/AI 应用大版本更新后：

1. 确认每个脚本帮助块后的 `#requires` 指令没有被格式化成普通注释；
2. 对两个修改型脚本执行 `-WhatIf`；
3. 对四个脚本执行 PowerShell Parser 语法检查；
4. 实际运行两个只读检查脚本；
5. 检查 README 的参数、默认行为和风险描述是否与代码一致；
6. 运行 `git diff --check`，确认没有行尾空白和冲突标记。
