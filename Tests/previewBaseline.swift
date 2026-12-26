import SwiftUI
import WebKit

func previewBaseline(_ root:URL) throws {
    let file = root.appendingPathComponent("index.html")
    try Data("<body><h2>Sample</h2></body>".utf8).write(to:root.appendingPathComponent("frame.html"))
    let html = "<body><iframe src='frame.html'></iframe>" + String(repeating:"<div><span>Sample</span></div>",count:3000)
    try Data(html.utf8).write(to:file)
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:850,height:600),styleMask:[.titled],backing:.buffered,defer:false)
    defer {window.orderOut(nil)}
    var times = [Int]()
    for _ in 0..<6 {
        let start = ProcessInfo.processInfo.systemUptime
        let note = try Note(file)
        window.contentView = NSHostingView(rootView:Preview(note:note,zoom:1))
        window.orderBack(nil)
        let web = try requireWeb(note)
        precondition(evaluate(web,"document.querySelectorAll('span').length===3000 && !!document.querySelector('iframe').contentDocument?.querySelector('h2')") as? Bool == true)
        times.append(Int(1000*(ProcessInfo.processInfo.systemUptime-start)))
        window.contentView = nil
        spin(0.1)
    }
    print("HTML load ms (cold + 5 warm)",times,"warm median",times.dropFirst().sorted()[2])
    let list = (0..<50).map {root.appendingPathComponent("note-\($0).html")}
    for url in list {try Data(html.utf8).write(to:url)}
    let lib = Library()
    let start = ProcessInfo.processInfo.systemUptime
    lib.open(list)
    print("50 local tabs, open batch ms",Int(1000*(ProcessInfo.processInfo.systemUptime-start)))
    precondition(lib.notes.filter(\.loaded).count == 1)
    let restored = Library()
    let restoreStart = ProcessInfo.processInfo.systemUptime
    restored.restoreFolder()
    print("50 local tabs, restore ms",Int(1000*(ProcessInfo.processInfo.systemUptime-restoreStart)))
    precondition(restored.notes.count == 50 && restored.notes.filter(\.loaded).count == 1)
    let note = lib.current!
    window.contentView = NSHostingView(rootView:Preview(note:note,zoom:1))
    let web = try requireWeb(note)
    spin(0.6)
    var a = rusage(), b = rusage()
    func seconds(_ t:timeval)->Double {Double(t.tv_sec)+Double(t.tv_usec)/1e6}
    getrusage(RUSAGE_SELF,&a)
    spin(3)
    getrusage(RUSAGE_SELF,&b)
    print("host peak RSS MiB",b.ru_maxrss/1048576,"host idle CPU ms in 3s",Int(1000*(seconds(b.ru_utime)+seconds(b.ru_stime)-seconds(a.ru_utime)-seconds(a.ru_stime))))
    precondition(lib.tabs.count == 50 && web.window === window)
    window.contentView = nil
}
