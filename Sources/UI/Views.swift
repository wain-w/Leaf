import SwiftUI

struct Tool:View {
    let icon:String
    let label:String
    let action:()->Void
    @State private var hover = false
    var body:some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:14,weight:.medium)).frame(width:28,height:26)
                .background(hover ? Color.secondary.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label).onHover {hover = $0}
    }
}

struct Tree:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var lib:Library
    let folder:URL
    let order:TreeOrder
    private struct LoadKey:Equatable {
        let generation:Int
        let expanded:Set<URL>
        let pins:Set<String>
        let order:TreeOrder
    }
    @State private var listing = TreeListing()
    let proxy:ScrollViewProxy
    private var expanded:Set<URL> {lib.expanded[folder] ?? []}
    var body:some View {
        let key = LoadKey(generation:lib.generation,expanded:expanded,pins:lib.treePins,order:order)
        // Nesting lazy stacks here makes SwiftUI estimate heights for entire subtrees.
        LazyVStack(alignment:.leading,spacing:2) {
            if !listing.message.isEmpty {
                Text(listing.message).font(.caption).foregroundStyle(.secondary).padding(.leading,14)
            }
            ForEach(listing.rows) { row in
                let item = row.entry
                let open = expanded.contains(item.url)
                let active = lib.current?.url == item.url
                Button {
                    if item.folder {
                        if open {
                            lib.expanded[folder] = expanded.filter { $0 != item.url && !$0.path.hasPrefix(item.url.path + "/") }
                        } else { lib.expanded[folder,default:[]].insert(item.url) }
                    } else { lib.open(item.url) }
                } label: {
                    HStack(spacing:7) {
                        if item.folder {
                            Image(systemName:open ? "chevron.down":"chevron.right").font(.system(size:9,weight:.semibold)).frame(width:8)
                        }
                        Image(systemName:item.folder ? "folder" : (Kind(item.url)?.icon ?? "doc")).frame(width:16)
                            .foregroundStyle(active ? colors.tint : .secondary)
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength:0)
                        if key.pins.contains(item.url.path) {TreePinIcon()}
                        if let hint = row.hint {
                            Image(systemName:"info.circle").foregroundStyle(.secondary).help(hint).accessibilityLabel(hint)
                        }
                    }.padding(.leading,CGFloat(row.depth*13+10)).padding(.trailing,7).frame(height:31)
                    .foregroundStyle(active ? colors.tint : .primary)
                    .background(active ? colors.tint.opacity(0.13):.clear,in:RoundedRectangle(cornerRadius:7))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.name)
                    .contextMenu {
                        TreeActions(lib:lib,url:item.url)
                    }
            }
        }.task(id:key) {
            guard let result = try? await readInBackground({ [folder,previous = listing] in
                TreeListing(root:folder,expanded:key.expanded,generation:key.generation,previous:previous,pins:key.pins,order:key.order)
            }) else {return}
            listing = result
            if let url = lib.revealTarget, url == folder || result.rows.contains(where:{$0.id == url}) {
                DispatchQueue.main.async {
                    guard lib.revealTarget == url else {return}
                    proxy.scrollTo(url,anchor:.center)
                    lib.revealTarget = nil
                }
            }
        }
    }
}

struct TrashAction:View {
    let lib:Library
    let url:URL
    var body:some View {
        Divider()
        Button("移到废纸篓…",systemImage:"trash",role:.destructive) {
            do {
                try lib.trashItem(url,confirm:{
                    let warning = url.hasDirectoryPath
                        ? "将移走整个文件夹及其所有内容，包括 Leaf 未显示的文件。"
                        : "将移走磁盘上的原文件。"
                    return ask("要将「\(url.lastPathComponent)」移到废纸篓吗？",
                        "\(url.path)\n\n\(warning)相关标签会关闭，收藏和置顶会移除。可在访达的废纸篓中恢复。",
                        ["取消","移到废纸篓"]) == 1
                })
            } catch {showError(error)}
        }
    }
}

struct OpenWithAction:View {
    let lib:Library
    let url:URL
    var body:some View {
        Button("用其他应用打开…"){lib.chooseApplication(url)}
    }
}

private struct TabLabel:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var lib:Library
    let tab:WorkspaceTab
    let icon:String
    let title:String
    let detail:String
    let dirty:Bool
    @GestureState private var shift:CGFloat = 0
    @State private var hover = false
    var body:some View {
        let active = lib.selected?.id == tab.id
        HStack(spacing:8) {
            Image(systemName:lib.pinned.contains(tab.id) ? "pin.fill" : icon).foregroundStyle(active ? colors.tint : .secondary)
            Text(title).lineLimit(1).truncationMode(.middle).font(.system(size:12,weight:active ? .medium:.regular))
            Button { lib.close(tab) } label:{
                Image(systemName:dirty && !hover ? "circle.fill":"xmark").font(.system(size:9,weight:.bold))
                    .foregroundStyle(dirty ? colors.tint : .secondary).frame(width:15,height:18).contentShape(Rectangle())
            }.buttonStyle(.plain).help("关闭标签页")
        }.padding(.horizontal,12).frame(maxWidth:255).frame(height:36)
            .background(active ? colors.page : hover ? colors.page.opacity(0.5):.clear)
            .overlay(alignment:.top){ if active {colors.tint.frame(height:2)} }
            .overlay(alignment:.trailing){Color(nsColor:.separatorColor).frame(width:1)}
            .contentShape(Rectangle()).onTapGesture {lib.selected = tab}.onHover {hover = $0}
            .help(detail)
            .contextMenu {
                Button("重新加载"){lib.reload(tab)}
                Button(lib.pinned.contains(tab.id) ? "取消固定" : "固定标签页"){lib.pin(tab)}
                if let note = tab.note {
                    FavoriteAction(lib:lib,url:note.url)
                    Divider()
                    OpenWithAction(lib:lib,url:note.url)
                    Button("复制文件路径"){
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(note.url.path,forType:.string)
                    }
                    Button("在文件树中定位"){lib.locate(note.url)}
                    Button("在访达中显示"){NSWorkspace.shared.activateFileViewerSelecting([note.url])}
                }
                Divider()
                Button("关闭标签页"){lib.close(tab)}
                Button("关闭其他标签页"){lib.closeOthers(tab,rightOnly:false)}
                    .disabled(!lib.tabs.contains {$0.id != tab.id && !lib.pinned.contains($0.id)})
                Button("关闭右侧标签页"){lib.closeOthers(tab,rightOnly:true)}
                    .disabled(lib.tabs.last?.id == tab.id || lib.pinned.count == lib.tabs.count)
                Button("重新打开关闭的标签页"){lib.reopen()}.disabled(lib.closed.isEmpty)
                if let note = tab.note {TrashAction(lib:lib,url:note.url)}
            }
            .offset(x:shift)
            .onGeometryChange(for:CGRect.self) {$0.frame(in:.named("tabStrip"))} action:{lib.tabFrames[tab.id] = $0}
            .gesture(DragGesture(minimumDistance:5,coordinateSpace:.named("tabStrip"))
                .updating($shift) {value,offset,_ in offset = value.translation.width}
                .onEnded {value in
                    guard let target = lib.tabFrames.min(by:{
                        abs($0.value.midX-value.location.x) < abs($1.value.midX-value.location.x)
                    }) else {return}
                    lib.moveTab(tab.id,onto:target.key)
                })
    }
}

private struct FileTab:View {
    let lib:Library
    @ObservedObject var note:Note
    var body:some View {
        TabLabel(lib:lib,tab:.file(note),icon:note.kind.icon,title:note.name,detail:note.url.path,dirty:note.dirty)
    }
}

private struct WebTab:View {
    let lib:Library
    @ObservedObject var session:WebSession
    var body:some View {
        let title = session.title.isEmpty ? session.address.host ?? "网页" : session.title
        TabLabel(lib:lib,tab:.web(session),icon:"globe",title:title,detail:session.address.absoluteString,dirty:false)
    }
}

struct Controls:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var lib:Library
    @ObservedObject var note:Note
    var body:some View {
        if note.mode == .split {
            Tool(icon:lib.sync ? "link" : "link.badge.plus",label:lib.sync ? "关闭同步滚动  ⌥⌘L" : "开启同步滚动  ⌥⌘L"){lib.sync.toggle()}
                .foregroundStyle(lib.sync ? colors.tint : .secondary)
        }
        Picker("显示方式",selection:$note.mode) {
            ForEach(Mode.allCases.filter { note.kind == .md || $0 != .source },id:\.self) { mode in
                Text(mode == .edit && note.kind == .md ? "即时" : mode.rawValue).tag(mode)
            }
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
        Button {lib.save(note)} label:{Label("保存",systemImage:"square.and.arrow.down")}
            .disabled(!note.dirty).help("保存到原文件  ⌘S")
        Tool(icon:"list.bullet.indent",label:"文档大纲  ⌥⌘O"){lib.outline.toggle()}
            .foregroundStyle(lib.outline ? colors.tint : .primary)
            .background(lib.outline ? colors.tint.opacity(0.1) : .clear,in:RoundedRectangle(cornerRadius:6))
    }
}

struct Document:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var lib:Library
    @ObservedObject var note:Note
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                if note.mode != .read { Editor(note:note,zoom:note.zoom,live:note.live).id(note.live).frame(minWidth:180,idealWidth:350,maxWidth:.infinity) }
                if note.mode == .split { Divider() }
                if note.mode == .read || note.mode == .split { Preview(note:note,zoom:note.zoom).frame(minWidth:180,idealWidth:350,maxWidth:.infinity) }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .onChange(of:note.mode) {lib.findFocus = nil}
            .onChange(of:lib.sync && note.mode == .split,initial:true) { _,linked in
                note.navigation.linked = linked
                if linked {note.navigation.editor?.scrolled()}
            }
            Divider()
            HStack(spacing:12) {
                Text(note.formatName).foregroundStyle(colors.tint).fontWeight(.medium)
                if (note.kind == .html || note.kind == .md) && (note.mode == .read || note.mode == .split) {
                    let original = note.kind == .html ? "原版" : "窄栏"
                    Button { note.fitWidth.toggle() } label: {
                        Label(note.fitWidth ? "适宽" : original,systemImage:"arrow.left.and.right")
                    }.foregroundStyle(note.fitWidth ? colors.tint : .secondary)
                        .help(note.fitWidth ? (note.kind == .html ? "恢复 HTML 原始宽度" : "切换到窄栏阅读") : "适应预览宽度")
                }
                Text("UTF-8")
                Text("\(note.characterCount) 字符")
                if note.live {Text("光标所在段落显示标记").lineLimit(1)}
                if note.mode == .split { Text(lib.sync ? "同步滚动" : "独立滚动").lineLimit(1) }
                if note.dirty {Text("未保存").foregroundStyle(.orange)}
                Spacer()
                Button {note.adjustZoom(-1)} label:{Image(systemName:"minus").frame(width:18)}
                Button("\(Int((note.zoom*100).rounded()))%"){note.zoom = 1}.frame(width:38)
                Button {note.adjustZoom(1)} label:{Image(systemName:"plus").frame(width:18)}
            }.font(.system(size:11)).monospacedDigit().buttonStyle(.plain).foregroundStyle(.secondary)
                .padding(.horizontal,14).frame(height:28).background(colors.chrome)
        }
    }
}

private struct ReloadNotice:View {
    let lib:Library
    @ObservedObject var note:Note
    var body:some View {
        if let notice = note.notice {
            HStack {
                Image(systemName:"exclamationmark.triangle").foregroundStyle(.orange)
                switch notice {
                case .conflict:
                    Text("外部文件已更新，Leaf 中的修改尚未保存。")
                    Spacer()
                    Button("保留编辑"){lib.refresh.keepDraft(note)}
                case .unavailable(let message):
                    Text(message)
                    Spacer()
                }
                if note.kind.editable {Button("存储副本…"){lib.create(note)}}
                Button("重新加载"){lib.reload(.file(note))}
            }
            .font(.callout).padding(.horizontal,12).padding(.vertical,7)
            .background(.orange.opacity(0.09))
            Divider()
        }
    }
}

struct Workspace:View {
    @Environment(\.colorScheme) private var scheme
    private var colors:Palette {lib.theme.palette(scheme)}
    @ObservedObject var lib:Library
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Tool(icon:"sidebar.left",label:"切换侧边栏  ⌘⌥S"){lib.sidebar.toggle()}
                Divider().frame(height:16)
                Tool(icon:"square.and.pencil",label:"新建  ⌘N"){lib.create()}
                Button {lib.choose(false)} label:{Label("打开文件",systemImage:"doc.badge.plus")}
                Button {lib.choose(true)} label:{Label("添加文件夹",systemImage:"folder.badge.plus")}
                Spacer()
                if let browser = lib.browser {
                    WebControls(session:browser)
                } else if let n = lib.current {
                    Tool(icon:"arrow.clockwise",label:"重新加载当前文档  ⌘R"){lib.reload(.file(n))}
                    if n.kind == .html {
                        Tool(icon:"safari",label:"用默认浏览器打开"){lib.openInBrowser(n.url)}
                    }
                    if n.kind.editable {
                        Controls(lib:lib,note:n)
                    } else {
                        Label("只读预览",systemImage:"eye").foregroundStyle(.secondary)
                        Tool(icon:"folder",label:"在访达中显示  ⇧⌘R"){NSWorkspace.shared.activateFileViewerSelecting([n.url])}
                    }
                }
                if lib.current?.kind.editable == true || lib.browser != nil {
                    Tool(icon:"text.magnifyingglass",label:"在当前文档中查找  ⌘F"){lib.findFocus = UUID()}
                }
                Tool(icon:"paintpalette",label:"主题  ⌥⌘T"){lib.showThemes.toggle()}
                    .foregroundStyle(lib.showThemes ? colors.tint:colors.foreground)
                    .popover(isPresented:$lib.showThemes,arrowEdge:.bottom) {
                        ThemePanel(lib:lib).environment(\.leafPalette,colors)
                    }
            }.padding(.horizontal,14).frame(height:50).background(colors.chrome)
            Divider()
            GeometryReader { bounds in
                HStack(spacing:0) {
                    if lib.sidebar {
                        FolderSidebar(lib:lib,available:bounds.size.width)
                    }
                    VStack(spacing:0) {
                        if let selected = lib.selected {
                            ScrollViewReader { proxy in
                                ScrollView(.horizontal,showsIndicators:false) {
                                    HStack(spacing:0) {
                                        ForEach(lib.tabs) { tab in
                                            switch tab {
                                            case .file(let note): FileTab(lib:lib,note:note).id(tab.id)
                                            case .web(let session): WebTab(lib:lib,session:session).id(tab.id)
                                            }
                                        }
                                    }.coordinateSpace(name:"tabStrip")
                                }.onChange(of:selected.id,initial:true){_,id in proxy.scrollTo(id)}
                                .onChange(of:lib.tabs.map(\.id)){proxy.scrollTo(selected.id)}
                            }.frame(height:36).background(colors.chrome)
                            Divider()
                            if let note = lib.current {ReloadNotice(lib:lib,note:note)}
                            if let focus = lib.findFocus {
                                DocumentFind(lib:lib,focus:focus).id(selected.id)
                                Divider()
                            }
                            if let n = lib.current, !n.kind.editable {
                                FilePreview(note:n).id(n.id).frame(maxWidth:.infinity,maxHeight:.infinity)
                                Divider()
                                HStack {
                                    Text(n.formatName).fontWeight(.medium).foregroundStyle(colors.tint)
                                    Text(n.name).lineLimit(1).truncationMode(.middle).help(n.url.path)
                                    Spacer()
                                    Text("macOS 快速查看")
                                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,14).frame(height:28).background(colors.chrome)
                            } else {
                                ZStack {
                                    if let n = lib.visibleDocument {
                                        Document(lib:lib,note:n).id(n.id)
                                            .opacity(lib.browser == nil ? 1 : 0)
                                            .disabled(lib.browser != nil)
                                            .allowsHitTesting(lib.browser == nil)
                                            .accessibilityHidden(lib.browser != nil)
                                    }
                                    if let browser = lib.browser {
                                        WebReader(session:browser).id(browser.id)
                                    }
                                }
                            }
                        } else {
                            Spacer()
                            Image(systemName:"leaf").font(.system(size:42,weight:.light)).foregroundStyle(colors.tint)
                            Text("Leaf").font(.largeTitle.bold()).padding(.vertical,10)
                            Text("从左侧选择文档，或拖入文本、PDF、图片、Office 文档或文件夹").foregroundStyle(.secondary)
                            HStack {Button("打开文件"){lib.choose(false)};Button("新建笔记"){lib.create()}}.padding()
                            Spacer()
                        }
                    }.frame(minWidth:370,maxWidth:.infinity,maxHeight:.infinity).background(colors.page)
                    if lib.showsOutline, let note = lib.current {
                        Divider()
                        Outline(note:note,navigation:note.navigation).id(note.id)
                    }
                }
            }
        }.tint(colors.tint)
        .environment(\.leafPalette,colors)
        .environment(\.colorScheme,colors.dark ? .dark:.light)
        .onChange(of:lib.current?.id,initial:true){lib.refresh.select(lib.current)}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in lib.refresh.check()}
        .onDisappear {lib.refresh.select(nil)}
        .sheet(isPresented:$lib.quickOpen) {QuickOpen(lib:lib).environment(\.leafPalette,colors)}
        .dropDestination(for:URL.self) {urls,_ in
            let files = urls.filter(\.isFileURL)
            lib.open(files)
            return !files.isEmpty
        }
    }
}

struct Outline:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var note:Note
    @ObservedObject var navigation:Navigation
    var body:some View {
        let headings = note.index.headings
        VStack(spacing:0) {
            HStack {
                Text("文档大纲").font(.system(size:12,weight:.semibold))
                Spacer()
                Text("\(headings.count)").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,15).frame(height:36)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:3) {
                        if headings.isEmpty {
                            Text(note.kind == .md || note.kind == .html ? "尚未找到标题" : "纯文本没有标题层级").font(.caption).foregroundStyle(.secondary).padding(8)
                        }
                        ForEach(headings) { h in
                            let active = h.id == navigation.active
                            Button {navigation.jump(h)} label:{
                                HStack(spacing:6) {
                                    Capsule().fill(active ? colors.tint : .clear).frame(width:3,height:14)
                                    Text(h.title.isEmpty ? "未命名标题" : h.title).lineLimit(2).multilineTextAlignment(.leading)
                                        .font(.system(size:h.level == 1 ? 13:12.5,weight:h.level == 1 || active ? .semibold:.regular))
                                    Spacer(minLength:0)
                                }.padding(.leading,CGFloat(4+min(4,h.level-1)*10)).padding(.trailing,6).padding(.vertical,7)
                                    .foregroundStyle(active ? colors.tint : .primary)
                                    .background(active ? colors.tint.opacity(0.1):.clear,in:RoundedRectangle(cornerRadius:6))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).help(h.title).id(h.id)
                        }
                    }.padding(8)
                }.onChange(of:navigation.active,initial:true) {_,id in proxy.scrollTo(id)}
            }
        }.frame(width:196).background(colors.side)
    }
}
