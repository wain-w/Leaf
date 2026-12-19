import SwiftUI

let formats = ["md","markdown","mdown","html","htm","txt","text"]
enum Mode: String, CaseIterable { case read = "阅读", edit = "编辑", split = "分屏", source = "源码" }
enum Kind: String {
    case md = "Markdown", html = "HTML", txt = "TXT"
    init(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case "html","htm": self = .html
        case "txt","text": self = .txt
        default: self = .md
        }
    }
    var icon: String { self == .html ? "chevron.left.forwardslash.chevron.right" : self == .md ? "text.alignleft" : "doc.plaintext" }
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
    var name:String { url.lastPathComponent }
    @Published var text:String {
        didSet { index = DocumentIndex(text,kind) }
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
    @Published var interactive = false
    @Published var fitHTML = true
    @Published private(set) var saved:String
    private var original:Data
    private let bom:Bool
    private let crlf:Bool
    var dirty:Bool { !text.utf8.elementsEqual(saved.utf8) }
    var selection = NSRange(location:0,length:0)
    var editOffset = NSPoint.zero
    var readOffset:Double = 0
    init(_ file:URL) throws {
        url = file.standardizedFileURL.resolvingSymlinksInPath()
        kind = Kind(file)
        guard formats.contains(file.pathExtension.lowercased()) else { throw problem("Leaf 支持 Markdown、HTML 和 TXT 文件。") }
        let data = try Data(contentsOf:url)
        original = data
        bom = data.starts(with:[0xef,0xbb,0xbf])
        guard let source = String(data:data.dropFirst(bom ? 3:0),encoding:.utf8), !source.utf8.contains(0)
        else { throw problem("无法以 UTF-8 读取 \(file.lastPathComponent)，原文件保持不变。") }
        crlf = source.contains("\r\n") && !source.replacingOccurrences(of:"\r\n",with:"").contains("\n")
        let value = crlf ? source.replacingOccurrences(of:"\r\n",with:"\n") : source
        index = DocumentIndex(value,kind)
        text = value
        saved = value
    }
    func write() throws {
        guard dirty else { return }
        let disk = try Data(contentsOf:url)
        guard disk == original else { throw problem("磁盘上的文件已被其他程序修改。为避免覆盖，请用「文件 → 存储副本」保留你的修改。") }
        let data = encoded()
        try data.write(to:url,options:.atomic)
        original = data
        saved = text
    }
    func encoded() -> Data {
        let value = crlf ? text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\n",with:"\r\n") : text
        return Data(((bom ? "\u{FEFF}":"") + value).utf8)
    }
}

struct Entry: Identifiable {
    let url: URL
    let folder: Bool
    var id:URL { url }
    var name:String { url.lastPathComponent }
    static func children(_ directory:URL) throws -> [Entry] {
        let keys:[URLResourceKey] = [.isDirectoryKey,.isPackageKey,.isRegularFileKey,.isSymbolicLinkKey]
        let files = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:keys,options:.skipsHiddenFiles)
        return files.compactMap { url -> Entry? in
            guard let v = try? url.resourceValues(forKeys:Set(keys)), v.isPackage != true, v.isSymbolicLink != true else { return nil }
            if v.isDirectory == true { return Entry(url:url.standardizedFileURL,folder:true) }
            if v.isRegularFile == true && formats.contains(url.pathExtension.lowercased()) { return Entry(url:url.standardizedFileURL,folder:false) }
            return nil
        }.sorted { $0.folder == $1.folder ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.folder }
    }
}

final class Library: ObservableObject {
    @Published var query = ""
    @Published var searchFocus:UUID?
    @Published var root: URL? { didSet {if root != oldValue {query = ""}} }
    @Published var generation = 0
    @Published var notes:[Note] = []
    @Published var current: Note? {
        didSet {
            current?.library = self
            if let root, let url = current?.url, url.path.hasPrefix(root.path + "/"), root == remembered {
                UserDefaults.standard.set(String(url.path.dropFirst(root.path.count+1)), forKey:"lastFile")
            }
        }
    }
    @Published var theme = LeafTheme(rawValue:UserDefaults.standard.string(forKey:"leafTheme") ?? "") ?? .system {
        didSet {UserDefaults.standard.set(theme.rawValue,forKey:"leafTheme")}
    }
    @Published var showThemes = false
    @Published var browser:WebSession?
    @Published var outline = false
    @Published var sync = true
    private var remembered:URL?
    private func remember(_ folder:URL) {
        let defaults = UserDefaults.standard
        if folder != remembered {
            for key in ["lastFile","lastTabs","selectedTab"] {defaults.removeObject(forKey:key)}
        }
        remembered = folder
        defaults.set(try? folder.bookmarkData(), forKey:"lastFolder")
        defaults.set(folder.path, forKey:"lastFolderPath")
    }
    func rememberTabs() {
        guard let root, root == remembered else {return}
        let defaults = UserDefaults.standard
        defaults.set(notes.map { $0.url.path },forKey:"lastTabs")
        defaults.set(current?.url.path,forKey:"selectedTab")
    }
    func restoreFolder() {
        let defaults = UserDefaults.standard
        guard let path = defaults.string(forKey:"lastFolderPath") else { return }
        var stale = false
        let bookmark = defaults.data(forKey:"lastFolder").flatMap {
            try? URL(resolvingBookmarkData:$0, options:[.withoutUI,.withoutMounting], relativeTo:nil, bookmarkDataIsStale:&stale)
        }
        let folder = (bookmark ?? URL(fileURLWithPath:path)).standardizedFileURL.resolvingSymlinksInPath()
        guard (try? folder.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true,
              FileManager.default.isReadableFile(atPath:folder.path) else { return }
        remembered = folder
        open(folder)
        if let paths = defaults.stringArray(forKey:"lastTabs") {
            let selected = defaults.string(forKey:"selectedTab")
            for path in paths {
                let file = URL(fileURLWithPath:path).standardizedFileURL
                guard formats.contains(file.pathExtension.lowercased()),
                      (try? file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true,
                      let note = try? Note(file) else {continue}
                notes.append(note)
            }
            current = notes.first(where:{$0.url.path == selected}) ?? notes.last
        } else if let name = defaults.string(forKey:"lastFile") {
            let file = folder.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
            if file.path.hasPrefix(folder.path + "/"), (try? file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true,
               let note = try? Note(file) { notes.append(note); current = note }
        }
    }
    @Published var sidebar = true
    @Published var zoom = 1.0
    func open(_ url:URL) {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        if (try? resolved.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true {
            remember(resolved)
            root = resolved
            sidebar = true
            generation += 1
            return
        }
        if let note = notes.first(where:{$0.url == resolved}) { current = note; return }
        do {
            let note = try Note(resolved)
            notes.append(note)
            current = note
            if root == nil { root = resolved.deletingLastPathComponent() }
        } catch { showError(error) }
    }
    func choose(_ folder:Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        panel.allowsMultipleSelection = !folder
        panel.directoryURL = root
        panel.prompt = folder ? "打开文件夹":"打开"
        if panel.runModal() == .OK { panel.urls.forEach(open) }
    }
    func create(_ copy:Note? = nil) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = copy.map { $0.url.deletingPathExtension().lastPathComponent + " 副本." + $0.url.pathExtension } ?? "未命名.md"
        panel.directoryURL = root
        panel.isExtensionHidden = false
        panel.canSelectHiddenExtension = true
        panel.message = "使用 .md、.html 或 .txt 扩展名"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard formats.contains(url.pathExtension.lowercased()) else { throw problem("请使用 .md、.html 或 .txt 文件名。") }
            try (copy?.encoded() ?? Data()).write(to:url,options:.withoutOverwriting)
            generation += 1
            open(url)
            current?.mode = .edit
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
    func close(_ note:Note) {
        guard let index = notes.firstIndex(where:{$0 === note}), confirm(note) else { return }
        notes.remove(at:index)
        if current === note { current = notes.isEmpty ? nil : notes[min(index,notes.count-1)] }
    }
    func trust(_ n:Note) {
        if n.interactive { n.interactive = false }
        else if ask("允许此页面运行 JavaScript？","仅对可信的本地文件开启。脚本可以读取当前目录下允许的资源。关闭标签后失效。",["允许","取消"]) == 0 { n.interactive = true }
    }
}
