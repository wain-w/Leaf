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
    private struct LoadKey:Equatable {
        let generation:Int
        let expanded:Set<URL>
    }
    @State private var listing = TreeListing()
    @State private var expanded:Set<URL> = []
    var body:some View {
        let key = LoadKey(generation:lib.generation,expanded:expanded)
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
                            expanded = expanded.filter { $0 != item.url && !$0.path.hasPrefix(item.url.path + "/") }
                        } else { expanded.insert(item.url) }
                    } else { lib.open(item.url) }
                } label: {
                    HStack(spacing:7) {
                        if item.folder {
                            Image(systemName:open ? "chevron.down":"chevron.right").font(.system(size:9,weight:.semibold)).frame(width:8)
                        }
                        Image(systemName:item.folder ? "folder" : Kind(item.url).icon).frame(width:16)
                            .foregroundStyle(active ? colors.tint : .secondary)
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength:0)
                        if let hint = row.hint {
                            Image(systemName:"info.circle").foregroundStyle(.secondary).help(hint).accessibilityLabel(hint)
                        }
                    }.padding(.leading,CGFloat(row.depth*13+10)).padding(.trailing,7).frame(height:31)
                    .foregroundStyle(active ? colors.tint : .primary)
                    .background(active ? colors.tint.opacity(0.13):.clear,in:RoundedRectangle(cornerRadius:7))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.name)
            }
        }.task(id:key) {
            let worker = Task.detached(priority:.userInitiated) { [folder,previous = listing] in
                TreeListing(root:folder,expanded:key.expanded,generation:key.generation,previous:previous)
            }
            let result = await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
            if !Task.isCancelled {listing = result}
        }
    }
}

struct Tab:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var lib:Library
    @ObservedObject var note:Note
    @State private var hover = false
    var body:some View {
        let active = lib.current === note
        HStack(spacing:8) {
            Image(systemName:note.kind.icon).foregroundStyle(active ? colors.tint : .secondary)
            Text(note.name).lineLimit(1).truncationMode(.middle).font(.system(size:12,weight:active ? .medium:.regular))
            Button { lib.close(note) } label:{
                Image(systemName:note.dirty && !hover ? "circle.fill":"xmark").font(.system(size:9,weight:.bold))
                    .foregroundStyle(note.dirty ? colors.tint : .secondary).frame(width:15,height:18).contentShape(Rectangle())
            }.buttonStyle(.plain).help("关闭标签页")
        }.padding(.horizontal,12).frame(maxWidth:255).frame(height:36)
            .background(active ? colors.page : hover ? colors.page.opacity(0.5):.clear)
            .overlay(alignment:.top){ if active {colors.tint.frame(height:2)} }
            .overlay(alignment:.trailing){Divider()}
            .contentShape(Rectangle()).onTapGesture {lib.current = note}.onHover {hover = $0}
            .help(note.url.path)
    }
}

struct Controls:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var lib:Library
    @ObservedObject var note:Note
    var body:some View {
        if note.kind == .html {
            Button {lib.trust(note)} label:{
                Label(note.interactive ? "交互已开":"启用交互",systemImage:note.interactive ? "bolt.fill":"bolt")
            }.help("切换此页的 JavaScript")
        }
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
                if note.mode != .read { Editor(note:note,zoom:lib.zoom,live:note.live).id(note.live).frame(minWidth:180,idealWidth:350,maxWidth:.infinity) }
                if note.mode == .split { Divider() }
                if note.mode == .read || note.mode == .split { Preview(note:note,zoom:lib.zoom).id(note.interactive).frame(minWidth:180,idealWidth:350,maxWidth:.infinity) }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .onChange(of:lib.sync && note.mode == .split,initial:true) { _,linked in
                note.navigation.linked = linked
                if linked {note.navigation.editor?.scrolled()}
            }
            Divider()
            HStack(spacing:12) {
                Text(note.kind.rawValue).foregroundStyle(colors.tint).fontWeight(.medium)
                if note.kind == .html && note.mode != .edit {
                    Button { note.fitHTML.toggle() } label: {
                        Label(note.fitHTML ? "适宽" : "原版",systemImage:"arrow.left.and.right")
                    }.foregroundStyle(note.fitHTML ? colors.tint : .secondary)
                        .help(note.fitHTML ? "恢复 HTML 原始宽度" : "适应预览宽度")
                }
                Text("UTF-8")
                Text("\(note.text.count) 字符")
                if note.live {Text("光标所在段落显示标记").lineLimit(1)}
                if note.mode == .split { Text(lib.sync ? "同步滚动" : "独立滚动").lineLimit(1) }
                if note.dirty {Text("未保存").foregroundStyle(.orange)}
                Spacer()
                Button {lib.zoom = max(0.6,lib.zoom-0.1)} label:{Image(systemName:"minus").frame(width:18)}
                Button("\(Int((lib.zoom*100).rounded()))%"){lib.zoom = 1}.frame(width:38)
                Button {lib.zoom = min(2.5,lib.zoom+0.1)} label:{Image(systemName:"plus").frame(width:18)}
            }.font(.system(size:11)).monospacedDigit().buttonStyle(.plain).foregroundStyle(.secondary)
                .padding(.horizontal,14).frame(height:28).background(colors.chrome)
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
                if let n = lib.current { Controls(lib:lib,note:n) }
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
                        if let n = lib.current {
                            ScrollViewReader { proxy in
                                ScrollView(.horizontal,showsIndicators:false) {
                                    HStack(spacing:0) {ForEach(lib.notes) {tab in Tab(lib:lib,note:tab).id(tab.id)}}
                                }.onChange(of:n.id,initial:true){_,id in proxy.scrollTo(id)}
                            }.frame(height:36).background(colors.chrome)
                            Divider()
                            Document(lib:lib,note:n).id(n.id)
                        } else {
                            Spacer()
                            Image(systemName:"leaf").font(.system(size:42,weight:.light)).foregroundStyle(colors.tint)
                            Text("Leaf").font(.largeTitle.bold()).padding(.vertical,10)
                            Text("从左侧选择文档，或拖入文件夹、Markdown、HTML 和 TXT 文件").foregroundStyle(.secondary)
                            HStack {Button("打开文件"){lib.choose(false)};Button("新建笔记"){lib.create()}}.padding()
                            Spacer()
                        }
                    }.frame(minWidth:370,maxWidth:.infinity,maxHeight:.infinity).background(colors.page)
                    if lib.outline, let note = lib.current {
                        Divider()
                        Outline(note:note,navigation:note.navigation).id(note.id)
                    }
                }
            }
        }.disabled(lib.browser != nil).accessibilityHidden(lib.browser != nil)
        .overlay {
            if let browser = lib.browser {
                WebReader(session:browser) {lib.browser = nil}
            }
        }.tint(colors.tint)
        .environment(\.leafPalette,colors)
        .environment(\.colorScheme,colors.dark ? .dark:.light)
        .dropDestination(for:URL.self) {urls,_ in
            let files = urls.filter(\.isFileURL)
            files.forEach(lib.open)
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
                            Text(note.kind == .txt ? "纯文本没有标题层级" : "尚未找到标题").font(.caption).foregroundStyle(.secondary).padding(8)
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
