# Leaf

Leaf 是一款轻量的 macOS 本地文档阅读器和编辑器。把几个笔记目录一起放进侧栏，就能跨目录搜索、分屏编辑 Markdown、预览 HTML，并在同一窗口的不同标签里对照原文和网页。文件保留在原来的位置，无需导入。

**1.6.1 · macOS 14 及以上 · SwiftUI、AppKit 和 WebKit**

[安装与更新](#安装与更新) · [试用示例](#试用示例) · [文件格式](#文件格式) · [查找与导航](#查找与导航) · [快捷键](#快捷键) · [本地开发](#本地开发)

## 安装与更新

**[下载 Leaf 1.6.1 通用安装包](https://github.com/wain-w/Leaf/releases/download/v1.6.1/Leaf-1.6.1-universal.dmg)** · [版本说明与校验值](https://github.com/wain-w/Leaf/releases/tag/v1.6.1)

> 从 1.6.0 起，预览本地 HTML 会自动运行页面脚本。请只打开来源可信的 HTML。

1. 更新前请保存文档，按 `⌘Q` 退出旧版 Leaf。
2. 打开 DMG，把 Leaf.app 拖到 Applications（应用程序）文件夹。推出磁盘映像后，从「应用程序」打开 Leaf。

支持 Apple 芯片和 Intel Mac。从 1.5.1 起，Markdown 预览可离线使用内置 Pandoc，无需安装 Homebrew 或其他工具，也不会修改系统里的 Pandoc。

应用使用本机临时签名，未经 Apple 公证。首次打开可能受到系统限制，请先核对下载来源和校验值，遇到开发者验证提示可参阅 [Apple 官方说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。

## 试用示例

1. 按 `⇧⌘O` 添加仓库里的[示例笔记](Resources/示例笔记/)文件夹。按 `⌘P` 输入「体验」，打开 [Leaf 1.2 体验.md](Resources/示例笔记/Leaf%201.2%20体验.md)。
2. 按 `⌘3` 分屏，把左侧 Mermaid 代码里的「整理笔记」改成「写周报」，观察右侧流程图更新。按 `⌘Z` 撤销试改。Mermaid 已随应用打包，可离线渲染。
3. 按 `⌘1` 回到阅读模式，点击「打开 HTML 阅读月报」。直接点击「切换单位」，查看阅读时长的变化。
4. 按 `⇧⌘F` 搜索「溪边」，点击正文结果跳到对应文字。清空搜索框即可回到文件树。

## 文件格式

Leaf 根据扩展名识别文件。下表列出常用格式，[完整扩展名列表](Sources/FileManager/Files.swift)见 `Kind.extensions`。

| 文件 | 阅读方式 | 编辑方式 |
| --- | --- | --- |
| Markdown（`.md`、`.markdown` 等） | 渲染正文、表格和 Mermaid 图表 | 即时编辑、源码或分屏 |
| HTML（`.html`、`.htm`） | 保留页面配色，默认运行 JavaScript | 编辑 HTML 源码，可分屏预览 |
| CSV、TSV | 表格预览，保留前导零和引号内的换行 | 编辑原始文本 |
| TXT、JSON、YAML、XML、TOML、日志、SQL、Python、Java、JavaScript、Swift 等 | 纯文本 | 文本编辑 |
| PDF、图片、Word、Excel、PowerPoint、RTF | 在标签页中使用 macOS 快速查看 | 只读，显示效果取决于系统支持 |

- CSV、TSV 超过 2 MB 或 2 万个单元格，或引号尚未闭合时，会显示原始文本。
- 可编辑文件须使用 UTF-8。保存时保留原有的 UTF-8 BOM 和统一的 CRLF 换行。如果文件已被其他程序修改，Leaf 会阻止覆盖。按 `⇧⌘S` 将当前内容存到新文件，再比较两个版本。
- 在访达中选中 Markdown 文件后按空格，可用 Leaf 扩展快速查看。扩展只生成静态预览，完整渲染和交互请在主应用中查看。

## 查找与导航

| 想做什么 | 操作 | 查找范围 |
| --- | --- | --- |
| 记得部分文件名 | `⌘P` 快速打开 | 已打开的本地文件、收藏的文件和已添加目录。支持按顺序输入不连续的字符，如「阅报」可匹配「阅读月报.html」，最多显示 80 项 |
| 在眼前的文档中找文字 | `⌘F` 查找，`⌘G` 下一处，`⇧⌘G` 上一处 | 阅读模式和网页查找页面文字，编辑、源码和分屏查找编辑区，包含未保存修改。系统快速查看不支持此操作 |
| 只记得正文中的一句话 | `⇧⌘F` 在文件夹中查找 | 跨已添加目录搜索文件名和可编辑文本的正文，重叠目录自动去重，最多显示 500 条。只读附件仅匹配文件名 |

**文件树与收藏**　可一次添加多个文件夹。拖动侧栏右边缘调整宽度，双击恢复默认宽度。右键文件或目录可加入收藏夹。点击目录旁的减号只移除侧栏入口，磁盘文件和已打开的标签都会保留。

**阅读与外链**　Markdown 和 HTML 默认适宽。阅读或分屏时，点击底栏的「适宽」可切换到 Markdown 窄栏或 HTML 原版布局，不改动文件。点击预览中的 HTTP 或 HTTPS 链接会在当前窗口新建网页标签，包括 HTML 的 `target="_blank"` 链接。按 `⌘W` 关闭网页时，优先回到仍然打开的来源文档。

**用其他应用打开**　点击 HTML 工具栏的指南针，用系统默认浏览器对照查看原文件。其他本地文档也可以按 `⌃⌘O`，或右键标签页、文件树和收藏夹中的文件，选择「用其他应用打开…」。可用应用由 macOS 提供，也可以手动选取。此操作保留 Leaf 标签，不更改默认打开方式。有未保存的修改时，可先保存、仅打开磁盘版本或取消。

**HTML 交互**　阅读和分屏预览本地 HTML 时，Leaf 会自动运行内联脚本和本地脚本。以 `#` 开头的页内链接由 WebKit 处理，支持跳到指定位置或切换页面内容。脚本能读取文档所在目录及其子目录中允许的资源，包括 JSON 文件。请只预览来源可信的 HTML。依赖远程脚本或在线接口的页面可能显示不完整。

**标签与恢复**　拖动标签排序，右键可固定标签、关闭其他标签或关闭右侧标签。批量关闭会跳过固定标签。正常退出后，Leaf 会恢复本地标签顺序、选中项、固定状态和目录展开状态，并记住可编辑文档的模式、预览宽度、缩放、滚动位置和光标。文件移走后可在侧栏选择「重新定位」。**网页标签和未保存的正文不会随重启恢复。**

## 快捷键

| 操作 | 快捷键 |
| --- | --- |
| 新建 / 打开文件 / 添加文件夹 | `⌘N` / `⌘O` / `⇧⌘O` |
| 用其他应用打开 | `⌃⌘O` |
| 保存 / 存储副本 / 在访达中显示 | `⌘S` / `⇧⌘S` / `⇧⌘R` |
| 阅读 / 编辑 / 分屏 / Markdown 源码 | `⌘1` / `⌘2` / `⌘3` / `⌘4` |
| 切换侧栏 / 文档大纲 / 分屏同步滚动 | `⌥⌘S` / `⌥⌘O` / `⌥⌘L` |
| 放大 / 缩小 / 实际大小 | `⌘=` / `⌘-` / `⌘0` |
| 下一个 / 上一个标签 | `⌃Tab` / `⌃⇧Tab` |
| 关闭 / 重开本次会话最近关闭的标签（最多 30 个） | `⌘W` / `⇧⌘T` |
| 选择主题 | `⌥⌘T`，或点击右上角调色板 |

主题可选新叶、暖纸、夜航和石墨。选择「跟随系统」时，浅色外观使用新叶，深色外观使用石墨。

## 本地开发

从源码构建需要 Xcode Command Line Tools 和系统 SDK。首次构建会下载对应架构的 [Pandoc 3.6.3](https://github.com/jgm/pandoc/releases/tag/3.6.3) 和源码，校验 SHA-256 后缓存到 `build/pandoc/`，后续可复用。只有构建时需要下载。

```sh
git clone https://github.com/wain-w/Leaf.git
cd Leaf
./Scripts/install.sh
```

在仓库根目录按需执行下列命令。只想试用构建结果时，先退出已打开的 Leaf，再运行 `./Scripts/build.sh && open build/Leaf.app`。构建版与安装版共用本机的 Leaf 偏好和会话记录。

| 命令 | 作用 |
| --- | --- |
| `./Scripts/build.sh` | 构建主程序和 Quick Look 扩展，校验签名，输出 `build/Leaf.app` |
| `./Scripts/test.sh` | 重新构建，在 macOS 图形会话中用临时文件运行回归测试，不替换安装版 |
| `./Scripts/install.sh` | 调用测试脚本，检查 Leaf 已退出，再安装并注册扩展 |
| `./Scripts/test.sh --universal && ./Scripts/package.sh` | 构建双架构应用，在本机运行测试，再生成通用 DMG 和 SHA-256 校验值 |

Leaf 通过标准输入和输出调用随应用提供的独立 Pandoc 命令行程序。Pandoc 的[版权说明](https://github.com/jgm/pandoc/blob/3.6.3/COPYRIGHT)、GPL 许可和对应版本源码随应用放在 `Leaf.app/Contents/Resources/Pandoc/`。如果内置组件缺失，请重新安装完整的 Leaf。

## 目录

- [Sources/](Sources/) 包含应用入口、编辑器、文件管理、导航、预览和界面。菜单及快捷键定义在 [main.swift](Sources/App/main.swift)。
- [QuickLook/](QuickLook/) 是访达使用的 Markdown 静态预览扩展。
- [Resources/](Resources/) 包含图标、预览脚本和示例笔记。[ThirdParty/Mermaid/](ThirdParty/Mermaid/) 包含 Mermaid 和[许可文件](ThirdParty/Mermaid/Mermaid-LICENSE.txt)。
- [Tests/](Tests/) 存放回归测试和样例图片，[Scripts/](Scripts/) 存放构建、测试和安装脚本。`build/` 只存放可重新生成的产物。
