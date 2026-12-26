import AppKit
import WebKit

func spin(_ seconds:Double = 0.25) {
    RunLoop.current.run(until:Date(timeIntervalSinceNow:seconds))
}

func waitFor(_ label:String, until ready:()->Bool) {
    let end = Date(timeIntervalSinceNow:10)
    while !ready() {
        precondition(Date() < end,"超时 \(label)")
        spin(0.04)
    }
}

func runAsync<T>(_ action:@escaping @MainActor () async -> T) -> T {
    var result:T?
    Task { @MainActor in result = .some(await action()) }
    waitFor("异步操作完成"){result != nil}
    return result!
}

func requireWeb(_ note:Note) throws -> WKWebView {
    waitFor("WebKit 载入文档") { note.navigation.preview?.ready == true }
    guard let web = note.navigation.preview?.web else {throw problem("未找到预览视图")}
    return web
}

func evaluate(_ view:WKWebView, _ command:String) -> Any {
    var result:Result<Any,Error>?
    view.evaluateJavaScript(command,in:nil,in:.defaultClient) { result = $0 }
    waitFor("执行预览检查") {result != nil}
    return try! result!.get()
}

setbuf(stdout,nil)
let app = NSApplication.shared
let suites: [(String,(URL) throws -> Void)] = [
    ("Files & Quick Look",fileTests),
    ("Local resources",renderTests),
    ("HTML navigation",htmlNavigationTests),
    ("External document refresh",refreshTests),
    ("Editor & navigation",editorTests),
    ("Search, links & diagrams",workspaceTests),
    ("Native readers",nativeReaderTests),
    ("Tab lifecycle",lifecycleTests),
    ("Draft recovery",recoveryTests),
    ("Reading workspace",readingTests)
]
let fm = FileManager.default
let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
func resetTestDefaults() {
    for key in ["leafFolders","lastFile","lastFolder","lastFolderPath","lastTabs","selectedTab","leafTheme","leafReading","leafPinned","leafTreePins","leafFavorites","leafCollapsed","leafExpanded","leafMissing","leafRecentFiles"] { UserDefaults.standard.removeObject(forKey:key) }
}
resetTestDefaults()
defer {
    try? fm.removeItem(at:scratch)
    resetTestDefaults()
    let runner = ProcessInfo.processInfo.processName
    if runner.hasPrefix("LeafTests-") {
        UserDefaults.standard.removePersistentDomain(forName:runner)
    }
}
if ProcessInfo.processInfo.environment["LEAF_BASELINE"] == "1" {
    try fm.createDirectory(at:scratch,withIntermediateDirectories:true)
    try previewBaseline(scratch.resolvingSymlinksInPath())
    resetTestDefaults()
}
for (label, suite) in suites {
    let folder = scratch.appendingPathComponent(label,isDirectory:true)
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    try autoreleasepool {try suite(folder.resolvingSymlinksInPath())}
    print("PASS  \(label)")
}
