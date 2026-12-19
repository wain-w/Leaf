# Leaf

轻量的 macOS 本地文档阅读器和编辑器。支持多标签、文件夹搜索、分屏编辑和只读预览。

## 本地开发

目标系统为 macOS 14 及以上。使用 Xcode Command Line Tools 提供的 Swift 和系统 SDK，按当前 Mac 的架构构建。Markdown 预览和测试需要 `/usr/local/bin/pandoc` 或 `/opt/homebrew/bin/pandoc`。没有 Pandoc 时，主应用会提示并显示 Markdown 源码。Mermaid 随应用打包。

在项目根目录按需执行以下命令。

| 命令 | 用途 |
| --- | --- |
| `./Scripts/build.sh` | 构建本机签名的 `build/Leaf.app`，包含 Quick Look 扩展 |
| `./Scripts/test.sh` | 重新构建，在 macOS 图形会话中使用临时文件测试 |
| `./Scripts/install.sh` | 重新构建并测试，通过后安装到 `/Applications/Leaf.app` 并注册扩展 |
| `open /Applications/Leaf.app` | 启动安装版 |

更新前先保存并退出 Leaf。安装需要有权写入「应用程序」目录。本机签名用于本地自用，未做分发公证。

## 文件格式

- 可编辑 UTF-8 文本，包括 Markdown、HTML、TXT、CSV、TSV、JSON、XML、YAML、TOML、日志、SQL、Python、Java、JavaScript 和 Swift 等。CSV、TSV 阅读时显示表格，编辑时保留原文。超过 2 MB 或 2 万个单元格的表格会回退到文本显示。
- PDF、图片、Word、Excel、PowerPoint 和 RTF 由 macOS 快速查看在标签页内只读预览。具体显示效果取决于系统支持。文件夹搜索仅匹配这些文件的文件名。

## 常用操作

- ⌘O 打开文件，⇧⌘O 添加一个或多个文件夹，⌘P 按文件名快速打开，支持不连续的字母或汉字。
- ⌘F 查找当前阅读页或编辑区的文字，⌘G 和 ⇧⌘G 切换匹配项。⇧⌘F 跨文件夹搜索文件名和正文。
- 拖动侧栏右侧分隔线调整宽度，双击恢复默认宽度。右键收藏文件或目录。点击目录旁的减号只移除侧栏入口。
- ⌥⌘T 或右上角调色板打开主题面板。可固定新叶、暖纸、夜航、石墨，也可跟随系统。HTML 预览保留网页配色。
- Markdown 和 HTML 底栏可切换适宽或原有宽度。HTTP 和 HTTPS 链接在同一窗口的新标签中打开，⌘W 关闭网页并返回仍打开的原文。
- 拖动标签调整顺序，右键固定或批量关闭。批量关闭会跳过固定标签。Control + Tab 切换标签，⇧⌘T 重开本次会话中关闭的标签。
- 正常退出后恢复本地文件标签、固定状态和目录展开状态。可编辑文档还会恢复模式、缩放和滚动位置。失效路径可从侧栏重新定位。网页、未保存内容与 HTML 脚本授权不会写入会话。
- ⌘1 阅读，⌘2 编辑，⌘3 分屏，⌘4 查看 Markdown 源码。
- ⌥⌘O 切换大纲，⌥⌘L 切换分屏同步滚动。
- ⌘S 保存，⇧⌘S 存储副本，⇧⌘R 在访达中显示。选中 Markdown 文件后按空格可快速预览。

建议使用 UTF-8 文档。HTML 默认关闭页面脚本，只为可信文档开启。遇到外部修改冲突时，先存储副本再比较内容。

## 目录

- `Sources/` 包含 App 入口、Editor 编辑器、Preview 预览、Navigation 导航、FileManager 文件与搜索、UI 界面。
- `QuickLook/` 是访达的静态 Markdown 预览扩展。
- `Resources/` 包含图标、预览脚本与示例笔记。`ThirdParty/Mermaid/` 保留 Mermaid 和许可。
- `Tests/` 放回归测试与样例图片。`Scripts/` 放开发脚本。`build/` 只放可重新生成的产物。
