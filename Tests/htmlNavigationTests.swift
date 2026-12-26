import SwiftUI
import WebKit

// Use WebKit mouse events: element.click() cannot exercise the trusted click bridge.
func htmlNavigationTests(_ root:URL) throws {
    let sub = root.appendingPathComponent("子 页",isDirectory:true)
    try FileManager.default.createDirectory(at:sub,withIntermediateDirectories:true)
    let file = root.appendingPathComponent("首页.html")
    let child = sub.appendingPathComponent("child.html")
    let target = sub.appendingPathComponent("示 例.html")
    let params = "?tab=a%26b#trace&node=%E7%94%B2%2B%23%25"
    try Data("<body><script>document.title=location.search+location.hash</script>".utf8).write(to:target)
    let style = "<style>body{margin:0}a,button{display:block;height:40px;width:250px}iframe{border:0;display:block;height:120px}</style>"
    try Data("""
    \(style)<a target="_blank" rel="noopener noreferrer" href="示 例.html\(params)"><span>open</span></a>
    <a href="../首页.html#chapter" target="_top">top</a>
    <a href="#detail">child route</a>
    """.utf8).write(to:child)
    try Data("""
    \(style)<iframe src="\(child.absoluteString)?embed=1"></iframe>
    <div id="host"></div>
    <script>document.querySelector('#host').attachShadow({mode:'open'}).innerHTML =
    '<a style="display:block;height:40px" target="_blank" href="\(target.absoluteString)?s=2#tag">shadow</a>'</script>
    <button onclick="window.open('子 页/示 例.html?from=popup#inside','_blank')">popup</button>
    <a href="子 页/示 例.html" onclick="event.preventDefault();this.id='prevented'">custom</a>
    <a href="子 页/示 例.html?plain#view">normal</a>
    <div id="matches"></div><button onclick="this.id='switched'">switch</button>
    """.utf8).write(to:file)
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:750,height:520),styleMask:[.titled],backing:.buffered,defer:false)
    defer {window.orderOut(nil)}
    let lib = Library()
    lib.open(file)
    let home = lib.current!
    func show(_ note:Note) throws -> WKWebView {
        window.contentView = NSHostingView(rootView:Preview(note:note,zoom:1))
        window.makeKeyAndOrderFront(nil)
        waitFor("预览挂载") {note.navigation.preview?.web?.window === window}
        let view = try requireWeb(note)
        spin(0.1)
        return view
    }
    var web = try show(home)
    func click(_ y:Int) {
        let point = web.convert(NSPoint(x:18,y:y),to:nil)
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let e = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            if type == .leftMouseDown {web.mouseDown(with:e)} else {web.mouseUp(with:e)}
            spin(0.05)
        }
        spin(0.12)
    }
    click(100)
    precondition(evaluate(web,"document.querySelector('iframe').contentWindow.location.hash") as? String == "#detail")
    click(60)
    precondition(web.url?.fragment == "chapter" && lib.current === home)
    click(220)
    precondition(lib.tabs.count == 1 && evaluate(web,"!!document.querySelector('#prevented')") as? Bool == true)
    click(300)
    precondition(evaluate(web,"!!document.querySelector('#switched')") as? Bool == true)
    precondition(home.previewIssues.isEmpty && lib.tabs.count == 1)
    for (y,expected) in [(20,params),(140,"?s=2#tag"),(180,"?from=popup#inside"),(260,"?plain#view")] {
        click(y)
        precondition(home.previewIssues.isEmpty,"unexpected warning \(home.previewIssues)")
        guard let note = lib.current, note.url == target else {throw problem("本地链接未打开 \(y)")}
        let dest = try show(note)
        precondition(dest.title == expected && lib.tabs.count == 2, "route \(dest.title ?? "-")")
        if y == 20 {
            _ = evaluate(dest,"history.replaceState({},'','?second=1#state');1")
            note.reloadID += 1
            waitFor("刷新保留动态路由") {dest.title == "?second=1#state"}
        }
        lib.current = home
        web = try show(home)
    }
    print("PASS  Trusted child links, _top, shadow links, window.open, page handlers, encoded routes & history")
    try Data("{\"value\":42}".utf8).write(to:root.appendingPathComponent("data.json"))
    try Data("document.body.dataset.module='loaded'".utf8).write(to:root.appendingPathComponent("module.mjs"))
    let sample = """
    <body><script type="module" src="module.mjs"></script>
    <script>
    fetch('data.json').then(r=>r.json()).then(d=>document.body.dataset.value=d.value)
    window.open("子 页/示 例.html?auto=1","_blank")
    </script>
    """
    home.text = sample + "<img src='missing.png'><script>throw Error('private test message')</script>"
    waitFor("资源和脚本错误分开提示") {
        home.previewIssues.contains("部分资源无法加载") && home.previewIssues.contains("页面脚本运行出错")
    }
    precondition(home.previewIssues.allSatisfy {!$0.contains("private")})
    precondition(lib.current === home && lib.tabs.count == 2)
    home.text = sample
    waitFor("本地模块、JSON、重试清除警告") {
        home.previewIssues.isEmpty && evaluate(web,"document.body?.dataset.value==='42' && document.body?.dataset.module==='loaded' && !document.querySelector('img')") as? Bool == true
    }
    precondition(lib.current === home && home.dirty && home.text == sample)
    // Exercise script-driven navigation with a real click, and a srcdoc whose
    // relative URL inherits the embedding document's base (including subfolders).
    try Data((style + "<iframe srcdoc=\"<a href='示 例.html?inline=1#ok'>inner</a>\"></iframe>").utf8).write(to:child)
    home.text = style + """
    <button onclick="location.href='子 页/示 例.html?button=1#ok'">button</button>
    <iframe src="子 页/child.html"></iframe>
    <button onclick="setTimeout(()=>location.assign('子 页/示 例.html?later=1'),100)">timer</button>
    <script>setTimeout(()=>location.assign('子 页/示 例.html?auto=1'),100)</script>
    """
    waitFor("自动跳转被拦截"){home.previewIssues.contains("此跳转受到限制")}
    precondition(lib.current === home)
    home.previewIssues.removeAll()
    click(180)
    waitFor("过期点击不可复用"){home.previewIssues.contains("此跳转受到限制")}
    precondition(lib.current === home)
    click(20)
    precondition(lib.current?.url == target && lib.current?.htmlQuery == "button=1" && lib.current?.htmlFragment == "ok","脚本按钮未打开目标")
    lib.current = home
    spin()
    click(55)
    precondition(lib.current?.url == target && lib.current?.htmlQuery == "inline=1" && lib.current?.htmlFragment == "ok","srcdoc 相对链接错误")
    lib.current = home
    print("PASS  Trusted location.href, nested srcdoc and blocked automatic navigation")

    // Only test the result of dialogs on this temporary window. Never open a real external app.
    home.text = """
    <button style="width:100px;height:50px" onclick="alert('test');document.title=confirm('test')?prompt('test','ok'):'cancel'">test</button>
    <a style="display:block;height:40px" href="leaf-missing-protocol-test://demo">test</a>
    """
    waitFor("交互测试加载") {evaluate(web,"!!document.querySelector('a[href^=leaf-missing-protocol-test]')") as? Bool == true}
    click(80)
    waitFor("无处理应用的协议提示") {home.previewIssues.contains("链接协议不可用")}
    click(25)
    for _ in 0..<3 {
        waitFor("网页对话框") {window.attachedSheet != nil}
        let sheet = window.attachedSheet!
        window.endSheet(sheet,returnCode:.alertFirstButtonReturn)
        waitFor("完成对话框") {window.attachedSheet !== sheet}
    }
    waitFor("页面收到用户选择") {web.title == "ok"}
    // Simulate WebKit's termination callback, not a process kill.
    let preview = home.navigation.preview!
    preview.webViewWebContentProcessDidTerminate(web)
    precondition(!preview.ready && home.previewIssues.contains("网页进程已退出，请重新加载"))
    home.reloadID += 1
    waitFor("预览重试保留草稿") {preview.ready && home.previewIssues.isEmpty && home.dirty}
    print("PASS  Custom protocol unavailable, alert, confirm, prompt and retry after simulated termination")
    print("PASS  Resource failures, diagnostics, module scripts, JSON, blocked automatic popup & preserved drafts")
    try Data(#"{"value":99}"#.utf8).write(to:sub.appendingPathComponent("data.json"))
    home.text = "<body><script>fetch('data.json').then(r=>r.json()).then(v=>document.title='data'+v.value)</script>"
    waitFor("根目录数据"){web.title == "data42"}
    _ = evaluate(web,"history.replaceState({},'', '子%20页/virtual.html?step=2#details');1")
    waitFor("动态路径生效"){web.url?.lastPathComponent == "virtual.html"}
    home.reloadID += 1
    waitFor("刷新后使用动态路由目录"){web.title == "data99"}
    precondition(web.url?.query == "step=2" && web.url?.fragment == "details" && home.url == file)
    print("PASS  History path, relative JSON, query and fragment on preview reload")
}
