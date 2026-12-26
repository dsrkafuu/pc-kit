# Windows 工具

[返回工具索引](../README.md) · [KOOK Quiet 安装、设置与恢复](kook-quiet/README.md)

## 游戏工具

[GEM Kit](gem-kit/README.md) 管理《突击小队 2》的 AS64 单人成就副本和《地狱之门》的高分屏界面。单机启动自动应用补丁，联机启动先还原再通过 Steam 启动。

## PowerShell 脚本

| 工具 | 用途 | 执行前检查 |
| --- | --- | --- |
| [AI 应用缓存清理](cleanup-ai-app-cache.ps1) | 清理四组 AI 应用的缓存和日志 | 先用 `-WhatIf` 预览，清理前退出所选应用 |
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

## 清理 AI 应用缓存

[跨平台清理范围和保留项](../docs/ai-cache.md) · [PowerShell 源码](cleanup-ai-app-cache.ps1)

从 `windows/` 目录运行。省略 `-App` 会选中全部四组。以下命令分别预览全部、单独预览 ChatGPT、预览 VS Code 和 OpenCode，最后一条需要交互确认。

```powershell
pwsh -NoProfile -File .\cleanup-ai-app-cache.ps1 -WhatIf
pwsh -NoProfile -File .\cleanup-ai-app-cache.ps1 -App ChatGPT -WhatIf
pwsh -NoProfile -File .\cleanup-ai-app-cache.ps1 -App VSCode,OpenCode -WhatIf
pwsh -NoProfile -File .\cleanup-ai-app-cache.ps1 -App VSCode,OpenCode
```

ChatGPT 组同时检查当前 `OpenAI.Codex_*` 和旧版 `OpenAI.ChatGPT-Desktop_*` 的桌面缓存，也支持普通安装的 `%APPDATA%\Codex\web\Codex` 和 `%APPDATA%\ChatGPT`。旧命令 `-App Codex` 等同于 `-App ChatGPT`。

清理前请退出 ChatGPT 桌面端。浏览器扩展宿主和沙箱服务可以常驻。MSIX 容器内仅支持 `-WhatIf`，实际清理请从桌面 PowerShell 运行。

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
