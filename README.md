# pc-kit

A personal collection of scripts and utilities for everyday tasks on Windows and macOS, including cache cleanup, system diagnostics, and app customization.

按平台收纳独立工具。直接按需运行，无需在仓库根目录安装依赖。

## 工具索引

| 用途 | [Windows](windows/README.md) | [macOS](macos/README.md) |
| --- | --- | --- |
| [AI 应用缓存清理](docs/ai-cache.md) | [PowerShell](windows/cleanup-ai-app-cache.ps1) | [Bun](macos/cleanup-ai-app-cache.ts) |
| 查询显示器 SDR 白值 | [PowerShell](windows/check-sdr-white-level.ps1) | [Objective-C](macos/check-sdr-white-level.m) |
| 检查 Hyper-V、VBS 和内存完整性 | [虚拟化安全检查](windows/check-windows-virtualization-security.ps1) | — |
| 清理重复且为空的注册表类项 | [注册表清理](windows/context-menu-encoding-fix.ps1) | — |
| 隐藏 KOOK 推广并管理净化设置 | [KOOK Quiet 安装与恢复](windows/kook-quiet/README.md) | — |
| 突击小队 2 单人成就与地狱之门高分屏 | [GEM Kit](windows/games/gem/README.md) | — |

## 先预览缓存

两个平台默认检查 **ChatGPT（含 Codex 桌面端）、VS Code（含 Copilot）、Google Antigravity 和 OpenCode**。`ChatGPT` 和 `Codex` 选择同一组桌面缓存。具体路径和保留范围见[清理说明](docs/ai-cache.md)。

在仓库根目录运行下列命令可以预览候选项和预计可释放空间。

**Windows** · PowerShell 7

```powershell
pwsh -NoProfile -File .\windows\cleanup-ai-app-cache.ps1 -WhatIf
```

**macOS** · Bun

```sh
bun macos/cleanup-ai-app-cache.ts --dry-run
```

## 使用前注意

- 两个平台的显示器检查和 Windows 虚拟化检查只读取状态。
- 注册表清理会删除系统级键。先用 `-WhatIf` 核对每一项，执行时保留默认备份。
- KOOK Quiet 修改本机客户端资源。应用或恢复前请从托盘退出 KOOK，更新客户端后先核对版本和补丁状态。

## 开发检查

修改脚本后，在仓库根目录使用 Bun 安装开发依赖，检查 TypeScript 和 KOOK 的 CommonJS 源码，再运行清理范围测试。

```sh
bun install --frozen-lockfile
bun run typecheck
bun test
```
