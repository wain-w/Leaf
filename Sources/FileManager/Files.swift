import SwiftUI

enum Mode: String, CaseIterable { case read = "阅读", edit = "编辑", split = "分屏", source = "源码" }
enum Kind {
    case md, html, txt, csv, tsv, code, pdf, image, word, sheet, slides

    static let extensions:[Kind:String] = [
        .md:"md markdown mdown mkd mkdn",
        .html:"html htm",
        .txt:"txt text",
        .csv:"csv",
        .tsv:"tsv",
        .code:"json jsonl ndjson jsonc yaml yml xml toml ini conf cfg properties log sql py java js ts jsx tsx mjs cjs css sh zsh bash swift go rs c h cpp hpp cs rb php kt kts dart vue scss diff patch",
        .pdf:"pdf",
        .image:"png jpg jpeg gif webp heic heif bmp tif tiff avif",
        .word:"doc docx rtf",
        .sheet:"xls xlsx",
        .slides:"ppt pptx"
    ]
    private static let types = Dictionary(uniqueKeysWithValues:extensions.flatMap {kind,list in
        list.split(separator:" ").map {(String($0),kind)}
    })
    init?(_ url:URL) {
        guard let kind = Self.types[url.pathExtension.lowercased()] else {return nil}
        self = kind
    }
    var editable:Bool {
        switch self {
        case .md,.html,.txt,.csv,.tsv,.code: return true
        case .pdf,.image,.word,.sheet,.slides: return false
        }
    }
    var icon:String {
        switch self {
        case .md: return "text.alignleft"
        case .html,.code: return "chevron.left.forwardslash.chevron.right"
        case .txt: return "doc.plaintext"
        case .csv,.tsv,.sheet: return "tablecells"
        case .pdf: return "doc.richtext"
        case .word: return "doc.text"
        case .slides: return "rectangle.on.rectangle"
        case .image: return "photo"
        }
    }
}
func ask(_ title:String, _ message:String, _ buttons:[String] = ["好"]) -> Int {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    for label in buttons { alert.addButton(withTitle:label) }
    return alert.runModal().rawValue - 1000
}
func showError(_ error:Error) { NSAlert(error:error).runModal() }
func problem(_ message:String) -> Error { NSError(domain:"Leaf",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }

final class Note: ObservableObject, Identifiable {
    let id = UUID()
    let url: URL
    let kind: Kind
    var formatName:String {kind == .md ? "Markdown" : url.pathExtension.uppercased()}
    var name:String { url.lastPathComponent }
    @Published var text:String {
        didSet {
            index = preparedIndex ?? DocumentIndex(text,kind)
            revision += 1
            countCache = nil
            dirty = !text.utf8.elementsEqual(saved.utf8)
        }
    }
    private(set) var index:DocumentIndex
    let navigation = Navigation()
    weak var library:Library?
    var live:Bool { mode == .edit && kind == .md }
    @Published var mode:Mode = .read {
        didSet {
            guard oldValue != mode else {return}
            let i = navigation.active
            let heading = index.headings.indices.contains(i) ? index.headings[i] : nil
            navigation.resumeEditor = (oldValue == .read || (kind == .md && (oldValue == .edit || mode == .edit))) && mode != .read && i > 0 ? heading : nil
            navigation.resumePreview = mode == .read && (oldValue != .split || kind == .md) ? heading : nil
        }
    }
    @Published var fitWidth = true
    @Published var zoom = 1.0
    func adjustZoom(_ step:Int) {zoom = min(2.5,max(0.6,zoom + Double(step)/10))}
    @Published private var saved:String
    private(set) var revision = 0
    private var countCache:Int?
    var characterCount:Int {
        if let countCache {return countCache}
        let count = text.count
        countCache = count
        return count
    }
    private(set) var original:Data
    private var bom:Bool
    private var crlf:Bool
    private var preparedIndex:DocumentIndex?
    private(set) var savedVersion = 0
    @Published var notice:FileNotice?
    @Published var reloadID = 0
    var ignoredChange:FileStamp?
    var htmlFragment:String?
    private(set) var dirty = false
    var selection = NSRange(location:0,length:0)
    var editOffset = NSPoint.zero
    var readOffset:Double = 0
    init(_ file:URL) throws {
        url = file.standardizedFileURL.resolvingSymlinksInPath()
        guard let kind = Kind(url) else {throw problem("Leaf 暂不支持「\(file.lastPathComponent)」的文件格式。")}
        self.kind = kind
        guard (try url.resourceValues(forKeys:[.isRegularFileKey])).isRegularFile == true,
              FileManager.default.isReadableFile(atPath:url.path) else {throw problem("无法读取此文件。")}
        // Quick Look loads only the selected tab. Never decode a preview file as UTF-8.
        let data = kind.editable ? try Data(contentsOf:url) : Data()
        original = data
        let decoded = try Self.decode(data,file)
        bom = decoded.bom
        crlf = decoded.crlf
        let value = decoded.text
        index = DocumentIndex(value,kind)
        text = value
        saved = value
    }
    // Search ranges and editor selections must use the same normalized UTF-16 offsets.
    static func decode(_ data:Data,_ file:URL) throws -> (text:String,bom:Bool,crlf:Bool) {
        let bom = data.starts(with:[0xef,0xbb,0xbf])
        guard let source = String(data:data.dropFirst(bom ? 3:0),encoding:.utf8), !source.utf8.contains(0)
        else {throw problem("无法以 UTF-8 读取 \(file.lastPathComponent)，原文件保持不变。")}
        let crlf = source.utf8.contains(13) && source.contains("\r\n") && !source.replacingOccurrences(of:"\r\n",with:"").contains("\n")
        return (crlf ? source.replacingOccurrences(of:"\r\n",with:"\n") : source,bom,crlf)
    }
    func replaceFromDisk(_ snapshot:DiskText) {
        let editor = navigation.editor
        let range = editor?.view?.selectedRange() ?? selection
        let length = snapshot.text.utf16.count
        selection = NSMaxRange(range) <= length ? range : NSRange(location:min(range.location,length),length:0)
        original = snapshot.data
        bom = snapshot.bom
        crlf = snapshot.crlf
        saved = snapshot.text
        preparedIndex = snapshot.index
        text = snapshot.text
        preparedIndex = nil
        navigation.searchSelection = nil
        navigation.active = min(navigation.active,max(0,index.headings.count-1))
        editor?.reloadText()
        reloadID += 1
    }

    func write() throws {
        guard kind.editable else {throw problem("此格式仅支持只读预览。")}
        guard dirty else { return }
        let disk = try Data(contentsOf:url)
        guard disk == original else { throw problem("磁盘上的文件已被其他程序修改。为避免覆盖，请用「文件 → 存储副本」保留你的修改。") }
        let data = encoded()
        try data.write(to:url,options:.atomic)
        original = data
        savedVersion += 1
        notice = nil
        ignoredChange = nil
        saved = text
        dirty = false
    }
    func encoded() -> Data {
        let value = crlf ? text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\n",with:"\r\n") : text
        return Data(((bom ? "\u{FEFF}":"") + value).utf8)
    }
}

struct TreeOrder:Equatable {
    enum Sort:String,CaseIterable {
        case name = "名称升序", reverseName = "名称降序"
        case newest = "修改时间（最新优先）", oldest = "修改时间（最早优先）"
        case created = "创建时间（最新优先）"
    }
    var sort:Sort = .name
    var foldersFirst = false

    func precedes(_ a:Entry,_ b:Entry) -> Bool {
        if foldersFirst && a.folder != b.folder {return a.folder}
        if sort != .name && sort != .reverseName && a.date != b.date {
            guard let left = a.date else {return false}
            guard let right = b.date else {return true}
            return sort == .oldest ? left < right : left > right
        }
        return a.name.localizedStandardCompare(b.name) == (sort == .reverseName ? .orderedDescending : .orderedAscending)
    }
}

struct Entry: Identifiable {
    let url: URL
    let folder: Bool
    let date:Date?
    var id:URL { url }
    var name:String { url.lastPathComponent }
    static func children(_ directory:URL, order:TreeOrder? = TreeOrder()) throws -> [Entry] {
        var keys:[URLResourceKey] = [.isDirectoryKey,.isPackageKey,.isRegularFileKey,.isSymbolicLinkKey]
        switch order?.sort {
        case .newest,.oldest: keys.append(.contentModificationDateKey)
        case .created: keys.append(.creationDateKey)
        default: break
        }
        let files = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:keys,options:.skipsHiddenFiles)
        let requested = Set(keys)
        let entries = files.compactMap { url -> Entry? in
            guard !Task.isCancelled, let v = try? url.resourceValues(forKeys:requested), v.isPackage != true, v.isSymbolicLink != true else { return nil }
            let folder = v.isDirectory == true
            guard folder || (v.isRegularFile == true && Kind(url) != nil) else {return nil}
            let date = order?.sort == .created ? v.creationDate : v.contentModificationDate
            return Entry(url:url.standardizedFileURL,folder:folder,date:date)
        }
        guard let order else {return entries}
        return entries.sorted(by:order.precedes)
    }
    // Visit each directory once, including when roots overlap. Stop at the search limit.
    static func walk(_ roots:[URL],sorted:Bool,visit:(Entry) throws -> Bool) rethrows -> Int {
        var pending = Array(roots.reversed()), seen = Set<URL>()
        var skipped = 0
        while !Task.isCancelled,let folder = pending.popLast() {
            guard seen.insert(folder).inserted else {continue}
            guard let items = try? children(folder,order:sorted ? TreeOrder() : nil) else {skipped += 1; continue}
            for entry in items {
                if Task.isCancelled {return skipped}
                if entry.folder {pending.append(entry.url)}
                else if try !visit(entry) {return skipped}
            }
        }
        return skipped
    }
}

// One row per visible entry. Reuse folder listings only while they remain expanded.
struct TreeListing {
    struct Row:Identifiable {
        let entry:Entry
        let depth:Int
        var hint:String?
        var id:URL {entry.url}
    }
    private var children:[URL:[Entry]] = [:]
    private(set) var rows:[Row] = []
    private(set) var message = ""
    private var generation = -1
    private var order = TreeOrder()

    init() {}
    // Keep the cached order intact when pins change.
    static func pinnedFirst<T>(_ items:[T], pins:Set<String>, url:(T)->URL) -> [T] {
        guard !pins.isEmpty else {return items}
        var first:[T] = [], rest:[T] = []
        for item in items {
            if pins.contains(url(item).path) {first.append(item)} else {rest.append(item)}
        }
        return first + rest
    }

    init(root:URL, expanded:Set<URL>, generation:Int, previous:TreeListing, pins:Set<String> = [], order:TreeOrder = TreeOrder()) {
        self.generation = generation
        self.order = order
        let cache = previous.generation == generation && previous.order == order ? previous.children : [:]
        func append(_ folder:URL, depth:Int) -> String? {
            guard !Task.isCancelled else {return nil}
            guard let entries = cache[folder] ?? (try? Entry.children(folder,order:order)) else {return "无法读取文件夹"}
            children[folder] = entries
            if entries.isEmpty {return "没有可显示的文件"}
            for entry in Self.pinnedFirst(entries,pins:pins,url:\.url) {
                let index = rows.count
                rows.append(Row(entry:entry,depth:depth))
                if entry.folder && expanded.contains(entry.url) {
                    let hint = append(entry.url,depth:depth+1)
                    rows[index].hint = hint
                }
            }
            return nil
        }
        message = append(root,depth:0) ?? ""
    }
}

enum WorkspaceTab:Identifiable {
    case file(Note)
    case web(WebSession)

    var id:UUID {
        switch self {
        case .file(let note): return note.id
        case .web(let session): return session.id
        }
    }
    var note:Note? {
        if case .file(let note) = self {return note}
        return nil
    }
}

final class Library: ObservableObject {
    let refresh = FileRefresh()
    @Published var query = ""
    @Published var searchFocus:UUID?
    @Published private(set) var roots:[URL] = []
    private(set) var hasWorkspace = false
    func root(for file:URL) -> URL? {
        roots.filter {file == $0 || file.path.hasPrefix($0.path == "/" ? "/" : $0.path + "/")}
            .max {$0.path.count < $1.path.count}
    }
    func contains(_ file:URL) -> Bool {root(for:file) != nil}
    private var preferredFolder:URL? {
        if let file = current?.url, contains(file) {return file.deletingLastPathComponent()}
        return roots.last
    }
    @Published var generation = 0
    @Published private(set) var tabs:[WorkspaceTab] = []
    var notes:[Note] {tabs.compactMap(\.note)}
    private weak var lastDocument:Note?
    var tabFrames:[UUID:CGRect] = [:]
    @Published var pinned:Set<UUID> = []
    @Published private(set) var treePins = Set(UserDefaults.standard.stringArray(forKey:"leafTreePins") ?? []) {
        didSet {UserDefaults.standard.set(Array(treePins),forKey:"leafTreePins")}
    }
    var sidebarRoots:[URL] {TreeListing.pinnedFirst(roots,pins:treePins) {$0}}
    func toggleTreePin(_ url:URL) {
        treePins.formSymmetricDifference([url.path])
    }
    @Published var favorites = (UserDefaults.standard.stringArray(forKey:"leafFavorites") ?? []).map {URL(fileURLWithPath:$0)} {
        didSet {UserDefaults.standard.set(favorites.map {$0.path + ($0.hasDirectoryPath && $0.path != "/" ? "/" : "")},forKey:"leafFavorites")}
    }
    @Published var expanded:[URL:Set<URL>] = [:]
    @Published var collapsed:Set<URL> = []
    @Published var revealTarget:URL?
    @Published var missing:[URL] = []
    @Published var quickOpen = false
    @Published var findFocus:UUID?
    @Published var findStep = 0
    @Published private(set) var closed:[(url:URL,source:UUID?)] = []
    var positions = ReadingState.load()

    @Published var selected:WorkspaceTab? {
        didSet {
            if oldValue?.id != selected?.id {findFocus = nil}
            guard let note = selected?.note else {return}
            note.library = self
            lastDocument = note
            if hasWorkspace {UserDefaults.standard.set(note.url.path,forKey:"selectedTab")}
        }
    }
    var current:Note? {
        get {selected?.note}
        set {selected = newValue.map(WorkspaceTab.file)}
    }
    var browser:WebSession? {
        if case .web(let session) = selected {return session}
        return nil
    }
    // Keep the source preview mounted during a direct switch to its web tab.
    var visibleDocument:Note? {
        if let current {return current}
        return browser?.sourceID == lastDocument?.id ? lastDocument : nil
    }
    func openWebLink(_ url:URL, from note:Note) {
        guard current === note, note.kind == .html || note.kind == .md, WebSession.allows(url),
              let index = tabs.firstIndex(where:{$0.id == note.id}) else {return}
        let tab = WorkspaceTab.web(WebSession(url,sourceID:note.id))
        tabs.insert(tab,at:max(pinned.count,index+1))
        selected = tab
    }
    @Published var theme = LeafTheme(rawValue:UserDefaults.standard.string(forKey:"leafTheme") ?? "") ?? .system {
        didSet {UserDefaults.standard.set(theme.rawValue,forKey:"leafTheme")}
    }
    @Published var showThemes = false
    @Published var outline = false
    var showsOutline:Bool {outline && current?.kind.editable == true}
    @Published var sync = true
    private func rememberFolders() {
        hasWorkspace = true
        let records = roots.map { url -> [String:Any] in
            var record:[String:Any] = ["path":url.path]
            record["bookmark"] = try? url.bookmarkData()
            return record
        }
        UserDefaults.standard.set(records,forKey:"leafFolders")
        rememberTabs()
    }
    func addFolders(_ urls:[URL]) {
        var next = hasWorkspace ? roots : []
        for url in urls {
            let folder = url.standardizedFileURL.resolvingSymlinksInPath()
            guard !next.contains(folder),
                  (try? folder.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true else {continue}
            next.append(folder)
        }
        guard !next.isEmpty else {return}
        sidebar = true
        query = ""
        if !hasWorkspace || next != roots {
            roots = next
            rememberFolders()
        }
    }
    func removeFolder(_ folder:URL) {
        roots.removeAll {$0 == folder}
        collapsed.remove(folder)
        expanded.removeValue(forKey:folder)
        if roots.isEmpty {query = ""}
        rememberFolders()
    }
    func rememberTabs() {
        let notes = self.notes
        let paths = notes.map { $0.url.path }
        for note in notes where note.kind.editable {positions[note.url.path] = ReadingState(note)}
        ReadingState.store(&positions,open:Set(paths))
        guard hasWorkspace else {return}
        let defaults = UserDefaults.standard
        defaults.set(paths,forKey:"lastTabs")
        defaults.set(notes.filter{pinned.contains($0.id)}.map{$0.url.path},forKey:"leafPinned")
        defaults.set(collapsed.map(\.path),forKey:"leafCollapsed")
        let folders = Dictionary(uniqueKeysWithValues:roots.map {($0.path,expanded[$0,default:[]].map(\.path))})
        defaults.set(folders,forKey:"leafExpanded")
        defaults.set(missing.map(\.path),forKey:"leafMissing")
        defaults.set(lastDocument?.url.path,forKey:"selectedTab")
    }
    func restoreFolder() {
        let defaults = UserDefaults.standard
        let records:[[String:Any]]
        if let saved = defaults.array(forKey:"leafFolders") as? [[String:Any]] {
            records = saved
        } else if let path = defaults.string(forKey:"lastFolderPath") {
            // Existing single-folder settings remain usable on the first upgrade.
            var legacy:[String:Any] = ["path":path]
            legacy["bookmark"] = defaults.data(forKey:"lastFolder")
            records = [legacy]
        } else {return}
        hasWorkspace = true
        for record in records {
            guard let path = record["path"] as? String else {continue}
            var stale = false
            let bookmark = (record["bookmark"] as? Data).flatMap {
                try? URL(resolvingBookmarkData:$0,options:[.withoutUI,.withoutMounting],relativeTo:nil,bookmarkDataIsStale:&stale)
            }
            let folder = (bookmark ?? URL(fileURLWithPath:path)).standardizedFileURL.resolvingSymlinksInPath()
            if !roots.contains(folder), (try? folder.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true,
               FileManager.default.isReadableFile(atPath:folder.path) {roots.append(folder)}
        }
        let tree = defaults.dictionary(forKey:"leafExpanded") as? [String:[String]] ?? [:]
        let shut = Set(defaults.stringArray(forKey:"leafCollapsed") ?? [])
        for folder in roots {
            if shut.contains(folder.path) {collapsed.insert(folder)}
            expanded[folder] = Set((tree[folder.path] ?? []).map {URL(fileURLWithPath:$0,isDirectory:true)})
        }
        if let saved = defaults.stringArray(forKey:"lastTabs") {
            let paths = saved + (defaults.stringArray(forKey:"leafMissing") ?? [])
            load(paths.map {URL(fileURLWithPath:$0)},restoring:true)
        } else if let folder = roots.first,let name = defaults.string(forKey:"lastFile") {
            let url = folder.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
            if contains(url) {load([url],restoring:true)}
        }
    }
    @Published var sidebar = true
    func open(_ url:URL,sample:Bool = false) {open([url],sample:sample)}
    func open(_ urls:[URL],sample:Bool = false) {
        let oldCount = tabs.count
        load(urls,restoring:false)
        guard tabs.count > oldCount,let current else {return}
        if hasWorkspace {rememberTabs()}
        else {
            roots = [current.url.deletingLastPathComponent()]
            if !sample {rememberFolders()}
        }
    }
    // All entry points use one document per canonical path and publish the batch once.
    private func load(_ urls:[URL],restoring:Bool) {
        var existing = Dictionary(uniqueKeysWithValues:notes.map {($0.url,$0)})
        var folders:[URL] = [], added:[WorkspaceTab] = []
        var last:Note?
        for url in urls {
            let file = url.standardizedFileURL.resolvingSymlinksInPath()
            if let note = existing[file] {last = note;continue}
            if !restoring && (try? file.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true {
                folders.append(file)
                continue
            }
            do {
                let note = try Note(file)
                positions[file.path]?.restore(note)
                existing[file] = note
                added.append(.file(note))
                last = note
            } catch {
                if !restoring {showError(error)}
                else if Kind(file) != nil && !missing.contains(file) {missing.append(file)}
            }
        }
        if !folders.isEmpty {addFolders(folders)}
        if !added.isEmpty {
            missing.removeAll {existing[$0] != nil}
            tabs.append(contentsOf:added)
        }
        if restoring {
            let defaults = UserDefaults.standard
            let pins = Set(defaults.stringArray(forKey:"leafPinned") ?? [])
            pinned = Set(notes.filter {pins.contains($0.url.path)}.map(\.id))
            let path = defaults.string(forKey:"selectedTab")
            current = notes.first {$0.url.path == path} ?? notes.last
        } else if let last {current = last}
    }
    func choose(_ folder:Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        panel.allowsMultipleSelection = true
        panel.directoryURL = folder ? roots.last?.deletingLastPathComponent() : preferredFolder
        panel.prompt = folder ? "添加文件夹":"打开"
        guard panel.runModal() == .OK else {return}
        if folder {addFolders(panel.urls)} else {open(panel.urls)}
    }
    func create(_ copy:Note? = nil) {
        guard copy?.kind.editable != false else {return}
        let panel = NSSavePanel()
        panel.nameFieldStringValue = copy.map { $0.url.deletingPathExtension().lastPathComponent + " 副本." + $0.url.pathExtension } ?? "未命名.md"
        panel.directoryURL = preferredFolder
        panel.isExtensionHidden = false
        panel.canSelectHiddenExtension = true
        panel.message = "使用 .md、.html、.txt、.csv、.json 等文本扩展名"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard Kind(url)?.editable == true else {throw problem("请使用 Leaf 可编辑的文本扩展名。")}
            try (copy?.encoded() ?? Data()).write(to:url,options:.withoutOverwriting)
            generation += 1
            open(url)
            if current?.url == url.standardizedFileURL.resolvingSymlinksInPath() {current?.mode = .edit}
        } catch { showError(error) }
    }
    @discardableResult func save(_ note:Note) -> Bool {
        do { try note.write(); return true } catch { showError(error); return false }
    }
    func confirm(_ note:Note) -> Bool {
        guard note.dirty else { return true }
        current = note
        switch ask("要存储对「\(note.name)」的修改吗？","不存储将丢失此次修改。",["存储","取消","不存储"]) {
        case 0: return save(note)
        case 2: return true
        default: return false
        }
    }
    func trashItem(_ url:URL,confirm:()->Bool,move:(URL)throws->Void = {
        try FileManager.default.trashItem(at:$0,resultingItemURL:nil)
    }) throws {
        let directory = url.hasDirectoryPath
        let path = url.path
        func affected(_ candidate:String) -> Bool {
            candidate == path || (directory && candidate.hasPrefix(path + "/"))
        }
        func checkedItem() throws -> FileStamp {
            guard url.isFileURL, directory || Kind(url) != nil,
                  url.standardizedFileURL.resolvingSymlinksInPath().path == url.path else {
                throw problem("只能将本地普通文件或文件夹移到废纸篓。")
            }
            if directory {
                let values = try url.resourceValues(forKeys:[.isVolumeKey,.isPackageKey])
                guard path != "/", !affected(FileManager.default.homeDirectoryForCurrentUser.path),
                      values.isVolume != true, values.isPackage != true else {
                    throw problem("无法将卷、主目录或软件包移到废纸篓。")
                }
            }
            if let note = notes.first(where:{affected($0.url.path) &&
                ($0.dirty || $0.navigation.editor?.view?.hasMarkedText() == true)}) {
                throw problem("「\(note.name)」有未保存的编辑。请先保存或处理草稿，再移到废纸篓。")
            }
            return try FileStamp(url,directory:directory)
        }
        let original = try checkedItem()
        guard confirm() else {return}
        // The confirmation dialog runs a nested event loop. Check for a replacement or new draft.
        guard try checkedItem() == original else {
            throw problem("确认期间文件或文件夹已变化，请核对后重试。")
        }
        try move(url)
        treePins = treePins.filter {!affected($0)}
        favorites.removeAll {affected($0.path)}
        closed.removeAll {$0.url.isFileURL && affected($0.url.path)}
        missing.removeAll {affected($0.path)}
        positions = positions.filter {!affected($0.key)}
        if let revealTarget, affected(revealTarget.path) {self.revealTarget = nil}
        let closing = tabs.filter {$0.note.map {affected($0.url.path)} ?? false}
        if !closing.isEmpty {closeTabs(closing,trashed:true)}
        if directory {
            expanded = expanded.filter {!affected($0.key.path)}.mapValues {$0.filter {!affected($0.path)}}
            collapsed = collapsed.filter {!affected($0.path)}
            roots.removeAll {affected($0.path)}
            if roots.isEmpty {query = ""}
            rememberFolders()
        } else if closing.isEmpty {
            rememberTabs()
        }
        generation += 1
    }
    func close(_ tab:WorkspaceTab) {closeTabs([tab])}
    func closeOthers(_ tab:WorkspaceTab,rightOnly:Bool) {
        guard let i = tabs.firstIndex(where:{$0.id == tab.id}) else {return}
        let others = tabs.dropFirst(rightOnly ? i+1 : 0).filter {$0.id != tab.id && !pinned.contains($0.id)}
        closeTabs(others.reversed(),keeping:tab)
    }
    private func closeTabs(_ closing:[WorkspaceTab],keeping:WorkspaceTab? = nil,trashed:Bool = false) {
        let ids = Set(closing.map(\.id))
        guard !ids.isEmpty,ids.isSubset(of:Set(tabs.map(\.id))) else {return}
        // Confirm the whole batch before discarding any document or web session.
        let previous = selected
        let opener = browser?.sourceID
        guard closing.compactMap(\.note).allSatisfy(confirm) else {return}
        let index = tabs.firstIndex {$0.id == previous?.id} ?? 0
        for tab in closing {
            switch tab {
            case .file(let note):
                if !trashed {
                    if note.kind.editable {positions[note.url.path] = ReadingState(note)}
                    closed.append((note.url,nil))
                }
            case .web(let session):
                closed.append((session.address,session.sourceID))
                session.close()
            }
            tabFrames.removeValue(forKey:tab.id)
        }
        if closed.count > 30 {closed.removeFirst(closed.count-30)}
        pinned.subtract(ids)
        tabs.removeAll {ids.contains($0.id)}
        selected = keeping ?? tabs.first {$0.id == previous?.id} ?? tabs.first {$0.id == opener}
            ?? (tabs.isEmpty ? nil : tabs[min(index,tabs.count-1)])
        if let lastDocument,ids.contains(lastDocument.id) {self.lastDocument = notes.last}
        rememberTabs()
    }
    func reopen() {
        guard let (url,source) = closed.popLast() else {return}
        if url.isFileURL {open(url)}
        else if let source, WebSession.allows(url) {
            let tab = WorkspaceTab.web(WebSession(url,sourceID:source))
            tabs.append(tab)
            selected = tab
        }
    }
    func pin(_ tab:WorkspaceTab) {
        guard let i = tabs.firstIndex(where:{$0.id == tab.id}) else {return}
        tabs.remove(at:i)
        if pinned.remove(tab.id) == nil {pinned.insert(tab.id); tabs.insert(tab,at:0)}
        else {tabs.insert(tab,at:pinned.count)}
        rememberTabs()
    }
    func moveTab(_ id:UUID, onto target:UUID) {
        guard id != target, let from = tabs.firstIndex(where:{$0.id == id}),
              let to = tabs.firstIndex(where:{$0.id == target}) else {return}
        let destination = pinned.contains(id) ? min(to,pinned.count-1) : max(to,pinned.count)
        let tab = tabs.remove(at:from)
        tabs.insert(tab,at:destination)
        rememberTabs()
    }
}
