# GEM Kit

[Windows 工具](../../README.md) · [PC Kit](../../../README.md)

一个管理两款 GEM 系列游戏的 Windows 桌面工具。它会读取 Steam 游戏库，分别显示两款游戏的状态。打开工具只检查文件，点击对应游戏的按钮才会应用或还原。

## 使用

运行 `dist/GemKit.exe`，需要 Windows x64 和 .NET 10 桌面运行时。可以单独复制这个 EXE，无需放在游戏目录。安装在其他位置时，用「选择目录」指定游戏根目录。手选目录仅对当前会话有效。地狱之门通过 Steam 启动，只在目录与 Steam 登记一致时提供启动按钮。

### 突击小队 2 · 单人战役成就

1. 用 AS64 Launcher 安装 AS64。当前适配 1.2.32，按原程序 SHA-256 识别。
2. 退出游戏与编辑器，点击「应用补丁」。已有相同的 `as64_sp.exe` 会直接显示为「已应用」。
3. 登录 Steam，点击「启动单人副本」。Classic 与 Enhanced 均可用，模组仍在游戏内管理。
4. 退出后点击「一键还原」只移除校验通过的副本。AS64 更新后仍可还原旧副本。

只在没有多人对局对象时跳过任务成就的模组限制。任务需要实际执行成就指令。工具不会补发历史成就、修改 Steam 数据或禁用联机菜单。联机建议从 Steam 启动原版《突击小队 2》，不要使用单人副本。

### 战争号令：地狱之门 · 高分屏界面

1. 退出游戏，点击「启用高分屏」。只在游戏的 `binaries/x64` 内新增 UI4K 的 `d3d11.dll` 与 GEM Kit 的 `ui4k.ini`。
2. 点击「通过 Steam 启动」。在「选项 → 视频 → 分辨率」选择场景分辨率和界面倍率。4K 屏建议从 `3840×2160 ×2` 开始，界面大小接近 1080p。希望多看一些战场，可试 `3840×2160 ×1.5`。以游戏内列表为准。
3. 退出游戏，点击「一键还原」移除上述两个文件。若产生了 `ui4k_labels.pak`，工具会将它保存在 `%LOCALAPPDATA%\GemKit\Backups`。不会重置画面选项、存档或创意工坊订阅。

使用上游的分辨率预设，默认倍率为 2，已保存的游戏设置可能影响初始选项。保留游戏原字体，中文随界面放大，不包含中文字形重绘。若发现其他图形组件、未知同名文件或被手动修改的配置，工具会停止写入。不要与占用同名文件的 ReShade 配置叠加。

[UI4K 作者](https://github.com/kuladun404/Call-to-Arms-Gates-of-hell-4K-UI-Fix-AI#multiplayer)说明联机兼容性未经官方验证。游戏启动时会加载本地的 `d3d11.dll`。建议仅在单机时启用。准备联机或合作时，先退出游戏，点击「一键还原」，确认显示「未启用」后再通过 Steam 启动。关闭 GEM Kit 不会停用已安装的组件。

## 构建

在此目录运行 PowerShell 7 和 .NET 10 SDK。

```powershell
./build.ps1 -Dotnet (mise which dotnet)
```

首次发布下载 [UI4K 2.0](https://github.com/kuladun404/Call-to-Arms-Gates-of-hell-4K-UI-Fix-AI/releases/tag/v2.0) 的指定版本并核对压缩包和渲染组件的 SHA-256。离线可追加 `-Archive '本地压缩包路径'`。已验证的组件放在忽略的 `vendor/` 下，后续构建直接复用。工具运行时无需下载组件。

高分屏渲染使用 kuladun404 的 [Gates of Hell 4K UI Fix](https://github.com/kuladun404/Call-to-Arms-Gates-of-hell-4K-UI-Fix-AI)，[MIT 许可](UI4K-LICENSE.txt) 同时嵌入工具的「组件与许可」。不打包上游替换字体、游戏程序或玩家数据。
