import SwiftUI

struct FolderSidebar:View {
    @ObservedObject var lib:Library
    @Environment(\.leafPalette) private var colors
    @AppStorage("leafSidebarWidth") private var preferred = 205.0
    @AppStorage("leafTreeSort") private var sort = TreeOrder.Sort.name
    @AppStorage("leafFoldersFirst") private var foldersFirst = false
    @State private var dragging:CGFloat?
    @State private var hovering = false
    let available:CGFloat

    static func width(_ desired:CGFloat, available:CGFloat, outline:Bool) -> CGFloat {
        // Leave room for the document, the drag handle and the optional outline.
        let limit = available - 370 - 9 - (outline ? 197 : 0)
        return max(170,min(desired,520,limit))
    }

    private func clamped(_ value:CGFloat) -> CGFloat {
        Self.width(value,available:available,outline:lib.showsOutline)
    }

    private var handle:some View {
        let active = hovering || dragging != nil
        return Rectangle().fill(active ? colors.tint : Color(nsColor:.separatorColor))
            .frame(width:active ? 2 : 1)
            .frame(width:9)
            .overlay {
                SidebarGrip(width:clamped(preferred)) {value,finished in
                    if finished {preferred = clamped(value); dragging = nil}
                    else {dragging = value}
                }
            }
            .onHover {hovering = $0}
            .help("左右拖动调整侧栏宽度，双击恢复默认宽度")
            .accessibilityElement().accessibilityLabel("侧栏宽度")
            .accessibilityValue("\(Int(clamped(dragging ?? preferred))) 点")
            .accessibilityAdjustableAction {direction in
                preferred = clamped(clamped(preferred) + (direction == .increment ? 20 : -20))
            }
    }

    private var sortMenu:some View {
        Menu {
            Picker("排序方式",selection:$sort) {
                ForEach(TreeOrder.Sort.allCases,id:\.self) {option in
                    Text(option.rawValue).tag(option)
                }
            }.pickerStyle(.inline).labelsHidden()
            Divider()
            Toggle("文件夹优先",isOn:$foldersFirst)
        } label:{
            HStack(spacing:3) {
                Image(systemName:"arrow.up.arrow.down").font(.system(size:13,weight:.medium))
                if clamped(dragging ?? preferred) >= 215 {Text("排序").font(.system(size:12))}
            }.frame(minWidth:28,minHeight:26)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("排序").help("排序 · \(sort.rawValue)")
    }

    var body:some View {
        let width = clamped(dragging ?? preferred)
        HStack(spacing:0) {
            VStack(spacing:0) {
                HStack(spacing:0) {
                    Text("文件夹").font(.system(size:12,weight:.semibold))
                    if width >= 195 {Text("\(lib.roots.count)").font(.caption).foregroundStyle(.secondary).padding(.leading,5)}
                    Spacer(minLength:0)
                    Tool(icon:"magnifyingglass",label:"快速打开  ⌘P"){lib.quickOpen = true}
                    Tool(icon:"plus",label:"添加文件夹  ⇧⌘O"){lib.choose(true)}
                    sortMenu
                    Tool(icon:"arrow.clockwise",label:"刷新文件列表"){lib.generation += 1}
                }.padding(.leading,width < 195 ? 8 : 14).padding(.trailing,5).frame(height:36)
                FolderSearch(lib:lib)
                if lib.query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    ScrollViewReader {proxy in
                        ScrollView {
                            VStack(spacing:4) {
                                SidebarShortcuts(lib:lib)
                                ForEach(lib.sidebarRoots,id:\.self) {folder in
                                    FolderGroup(lib:lib,proxy:proxy,folder:folder,order:TreeOrder(sort:sort,foldersFirst:foldersFirst))
                                }
                                if lib.roots.isEmpty {
                                    Button("添加文件夹"){lib.choose(true)}.padding(.top,12)
                                }
                            }.padding(.horizontal,8).padding(.bottom,8)
                        }
                    }
                }
                Divider()
                HStack {
                    Image(systemName:"leaf.fill").foregroundStyle(colors.tint)
                    Text("Leaf").fontWeight(.semibold)
                    Spacer()
                    Text(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "Leaf").foregroundStyle(.secondary)
                }.font(.caption).padding(.horizontal,16).frame(height:28)
            }.frame(width:width).background(colors.side)
            handle
        }
    }
}

private struct FolderGroup:View {
    @ObservedObject var lib:Library
    @Environment(\.leafPalette) private var colors
    private var open:Bool {!lib.collapsed.contains(folder)}
    let proxy:ScrollViewProxy
    let folder:URL
    let order:TreeOrder
    var body:some View {
        VStack(spacing:2) {
            HStack(spacing:3) {
                Button {
                    if open {lib.collapsed.insert(folder)} else {lib.collapsed.remove(folder)}
                } label:{
                    HStack(spacing:6) {
                        Image(systemName:open ? "chevron.down":"chevron.right").font(.system(size:10,weight:.semibold)).frame(width:10)
                        Image(systemName:"folder.fill").foregroundStyle(colors.tint)
                        Text(folder.lastPathComponent).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength:0)
                        if lib.treePins.contains(folder.path) {TreePinIcon()}
                    }.frame(height:30).contentShape(Rectangle())
                }.buttonStyle(.plain).help(folder.path)
                    .contextMenu {TreeActions(lib:lib,url:folder)}
                Tool(icon:"minus.circle",label:"从侧栏移除「\(folder.lastPathComponent)」，不删除文件") {
                    lib.removeFolder(folder)
                }.foregroundStyle(.secondary)
            }.padding(.leading,6).background(colors.tint.opacity(0.07),in:RoundedRectangle(cornerRadius:6))
            if open { Tree(lib:lib,folder:folder,order:order,proxy:proxy) }
        }
    }
}

// Measure in window coordinates so the grip moving with the sidebar doesn't affect the delta.
private struct SidebarGrip:NSViewRepresentable {
    let width:CGFloat
    let resize:(CGFloat,Bool)->Void

    func makeNSView(context:Context) -> Grip { Grip() }
    func updateNSView(_ view:Grip,context:Context) {
        view.width = width
        view.resize = resize
    }
    final class Grip:NSView {
        var width:CGFloat = 0
        var resize:((CGFloat,Bool)->Void)?
        private var offset:CGFloat?
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
        override func resetCursorRects() {addCursorRect(bounds,cursor:.resizeLeftRight)}
        override func mouseDown(with event:NSEvent) {
            if event.clickCount == 2 {resize?(205,true); return}
            offset = event.locationInWindow.x - width
        }
        override func mouseDragged(with event:NSEvent) {
            if let offset {resize?(event.locationInWindow.x - offset,false)}
        }
        override func mouseUp(with event:NSEvent) {
            if let offset {resize?(event.locationInWindow.x - offset,true)}
            offset = nil
        }
    }
}

struct TreePinIcon:View {
    @Environment(\.leafPalette) private var colors
    var body:some View {
        Image(systemName:"pin.fill").font(.caption).foregroundStyle(colors.tint).accessibilityLabel("已置顶")
    }
}

struct TreeActions:View {
    @ObservedObject var lib:Library
    let url:URL
    var body:some View {
        let pinned = lib.treePins.contains(url.path)
        Button(pinned ? "取消置顶" : "置顶",systemImage:pinned ? "pin.slash" : "pin") {lib.toggleTreePin(url)}
        SidebarFileActions(lib:lib,url:url)
    }
}

private struct SidebarFileActions:View {
    @ObservedObject var lib:Library
    let url:URL
    private func newFolder() {
        let alert = NSAlert()
        alert.messageText = "新建文件夹"
        alert.informativeText = url.path
        let field = NSTextField(frame:NSRect(x:0,y:0,width:300,height:24))
        field.placeholderString = "文件夹名称"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle:"新建")
        alert.addButton(withTitle:"取消")
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        do {try lib.createFolder(field.stringValue,in:url)} catch {showError(error)}
    }
    var body:some View {
        FavoriteAction(lib:lib,url:url)
        if url.hasDirectoryPath {
            Button("在此新建文件…",systemImage:"doc.badge.plus"){lib.create(in:url)}
            Button("新建文件夹…",systemImage:"folder.badge.plus",action:newFolder)
        }
        CopyPathAction(url:url)
        Button("打开本地目录",systemImage:"folder") {
            do {try Library.openDirectory(url)} catch {showError(error)}
        }
        if !url.hasDirectoryPath {OpenWithAction(lib:lib,url:url)}
        TrashAction(lib:lib,url:url)
    }
}

struct CopyPathAction:View {
    let url:URL
    var body:some View {
        Button(url.hasDirectoryPath ? "复制文件夹路径":"复制文件路径",systemImage:"doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path,forType:.string)
        }
    }
}

struct FavoriteAction:View {
    @ObservedObject var lib:Library
    let url:URL
    var body:some View {
        Button(lib.favorites.contains(url) ? "取消收藏" : "添加到收藏夹"){lib.toggleFavorite(url)}
    }
}

private struct SidebarShortcuts:View {
    @ObservedObject var lib:Library
    @State private var expanded = true
    var body:some View {
        if !lib.missing.isEmpty {
            Menu("未能恢复 \(lib.missing.count) 个文件") {
                ForEach(lib.missing,id:\.self) {url in
                    Menu(url.path) {
                        Button("重新定位…"){lib.reconnect(url)}
                        Button("忽略"){lib.missing.removeAll {$0 == url};lib.rememberTabs()}
                    }
                }
            }
        }
        if !lib.favorites.isEmpty {
            DisclosureGroup(isExpanded:$expanded) {
                ForEach(lib.favorites,id:\.self) {url in
                    Button {
                        if !FileManager.default.fileExists(atPath:url.path) {
                            lib.reconnect(url)
                        } else if url.hasDirectoryPath {lib.locate(url)}
                        else {lib.open(url)}
                    } label:{
                        Label(url.lastPathComponent,systemImage:url.hasDirectoryPath ? "folder" : Kind(url)?.icon ?? "doc")
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,minHeight:27,alignment:.leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(url.path)
                        .contextMenu {SidebarFileActions(lib:lib,url:url)}
                }
            } label:{
                Label("收藏夹",systemImage:"star.fill").fontWeight(.semibold).frame(height:30)
            }.padding(.horizontal,6)
            Divider()
        }
    }
}
