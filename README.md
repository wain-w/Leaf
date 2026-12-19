# Leaf

轻量的 macOS 本地文档阅读器和编辑器。直接打开 Markdown、HTML 和 TXT 文件，支持多标签、文件夹搜索和分屏预览。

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

## 常用操作

- ⌘O 打开文件，⇧⌘O 添加一个或多个文件夹，⇧⌘F 跨文件夹搜索文件名和正文。
- 拖动侧栏右侧分隔线调整宽度，双击恢复默认宽度。点击文件夹旁的减号仅从侧栏移除，保留文件和已打开的标签。
- ⌥⌘T 或右上角调色板打开主题面板。可固定新叶、暖纸、夜航、石墨，也可跟随系统。HTML 预览保留网页配色。
- HTML 底栏可切换「适宽」与「原版」。点击 HTTP 或 HTTPS 链接会在 Leaf 内打开独立网页，按 ⌘W 或「返回文档」回到笔记。
- 打开文件夹后，正常退出时记录标签路径与顺序，下次启动会恢复仍可读取的文件。未保存内容和 HTML 脚本授权不会写入标签记录。
- ⌘1 阅读，⌘2 编辑，⌘3 分屏，⌘4 查看 Markdown 源码。
- ⌥⌘O 切换大纲，⌥⌘L 切换分屏同步滚动。
- ⌘S 保存，⇧⌘S 存储副本，⇧⌘R 在访达中显示。选中 Markdown 文件后按空格可快速预览。

建议使用 UTF-8 文档。HTML 默认关闭页面脚本，只为可信文档开启。遇到外部修改冲突时，先存储副本再比较内容。

## 目录

- `Sources/` 包含 App 入口、Editor 编辑器、Preview 预览、Navigation 导航、FileManager 文件与搜索、UI 界面。
- `QuickLook/` 是访达的静态 Markdown 预览扩展。
- `Resources/` 包含图标、预览脚本与示例笔记。`ThirdParty/Mermaid/` 保留 Mermaid 和许可。
- `Tests/` 放回归测试与样例图片。`Scripts/` 放开发脚本。`build/` 只放可重新生成的产物。
