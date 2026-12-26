# macOS 工具

[返回工具索引](../README.md)

以下命令从仓库的 `macos/` 目录运行。

## 清理 AI 应用缓存

[cleanup-ai-app-cache.ts](cleanup-ai-app-cache.ts) 使用 Bun 运行。请以当前登录用户执行，无需 sudo。

```sh
bun cleanup-ai-app-cache.ts --dry-run
bun cleanup-ai-app-cache.ts --app Codex,Claude --dry-run
bun cleanup-ai-app-cache.ts --help
```

默认扫描 Codex、Antigravity（含 agy）和 VS Code（含 Copilot）。指定 `--app` 后只扫描选中的应用。Claude 需要显式选择。

检查预览结果，退出所选应用及相关 CLI，再去掉 `--dry-run`，在终端输入 `y` 确认。例如，只清理 Codex 和 Claude 时运行以下命令。

```sh
bun cleanup-ai-app-cache.ts --app Codex,Claude
```

- `--what-if` 与 `--dry-run` 等效。预览不会删除文件或写入清理日志。
- `--include-plugin-caches` 和 `--include-runtime-caches` 分别包含至少 7 天未修改的 Codex 远程插件和运行时安装暂存。
- `--yes` 跳过交互确认，仍会检查应用进程。清理日志位于 `~/Library/Logs/ai-app-cache-cleanup/`。

## 查询 SDR 白值

[check-sdr-white-level.m](check-sdr-white-level.m) 读取各显示器的 SDR 参考亮度，接口可用时还会显示亮度滑块位置和 203 nits 对应的估值。工具不会修改显示设置。

在已登录 macOS 桌面的终端中，使用 Xcode Command Line Tools 自带的 Clang 编译运行。

```sh
mkdir -p ../.temp/macos
xcrun clang -fobjc-arc -framework AppKit -framework CoreGraphics \
  check-sdr-white-level.m -o ../.temp/macos/check-sdr-white-level
../.temp/macos/check-sdr-white-level
```

工具依赖 CoreBrightness 等系统私有接口。macOS 版本和显示器支持情况会影响可读取的数据。滑块估值仅供参考。
