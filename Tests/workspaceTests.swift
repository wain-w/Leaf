import SwiftUI
import WebKit

func workspaceTests(_ root:URL) throws {
    try previewWidthTests(root)
    let fm = FileManager.default
    try fm.createDirectory(at:root.appendingPathComponent("sub"),withIntermediateDirectories:true)
    let file = root.appendingPathComponent("长文.md")
    let text = """
    # 读书 🌿

    [前往下篇](sub/测试%20文档.html#more)

    ~~~mermaid
    flowchart LR
       A[打开文档] --> B{校对}
       B --> C[保存]
    ~~~

    ## 第二节

    普通文本
    """
    try Data(text.utf8).write(to:file)
    let other = root.appendingPathComponent("sub/测试 文档.html")
    try Data(("<h1>阅读报告</h1><p>普通文本</p><div style='height:1400px'></div><h2 id='more'>更多</h2><div style='height:1800px'></div>").utf8).write(to:other)
    let txt = root.appendingPathComponent("sub/说明.txt")
    try Data("信息\n普通文本\n".utf8).write(to:txt)
    let lib = Library()
    lib.open(root)
    lib.open(file)
    let n = lib.current!
    let results = try Matches.scan(roots:[root],query:"普通文本",drafts:[:])
    precondition(results.hits.count == 3 && results.hits.first(where:{$0.url == txt})?.line == 2)
    let drafts = try Matches.scan(roots:[root],query:"待保存",drafts:[file:"待保存"])
    precondition(drafts.hits.count == 1 && drafts.hits.first?.url == file)
    n.mode = .split
    let window = NSWindow(contentRect:NSRect(x:20,y:20,width:1160,height:750),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
    window.contentView = NSHostingView(rootView:Workspace(lib:lib))
    window.setContentSize(NSSize(width:1160,height:750))
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    let web = try requireWeb(n)
    func check(_ expression:String) {
        waitFor(expression) { evaluate(web,expression) as? Bool == true }
    }
    check("!!document.querySelector('pre svg.mermaid-flowchart')")
    _ = evaluate(web,"window.saved = [document.querySelector('h1'),document.querySelector('pre svg')]; 1")
    let editor = n.navigation.editor!.view!
    for theme in [LeafTheme.paper,.blue,.ink,.green] {
        lib.theme = theme
        let palette = theme.palette(.light)
        let rgb = String(format:"rgb(%d, %d, %d)",palette.background >> 16,palette.background >> 8 & 255,palette.background & 255)
        check("getComputedStyle(document.documentElement).backgroundColor === '\(rgb)'")
        check("window.saved[0] === document.querySelector('h1') && window.saved[1] === document.querySelector('pre svg')")
        check("(getComputedStyle(window.saved[1]).filter !== 'none') === \(palette.dark)")
        precondition(editor.backgroundColor == palette.color(palette.background) && !n.dirty)
    }
    lib.theme = .system
    print("PASS  Split preview & diagram theme changes")
    n.text += "\n\n更新内容"
    check("window.saved?.[0] === document.querySelector('h1') && window.saved[1] === document.querySelector('pre svg') && document.body.textContent.includes('更新内容')")
    n.text = n.text.replacingOccurrences(of:"打开文档",with:"开始画图")
    check("!!document.querySelector('pre svg')?.textContent.includes('开始画图') && window.saved[0]===document.querySelector('h1') && window.saved[1]!==document.querySelector('pre svg')")
    n.text = try String(contentsOfFile:"build/Leaf.app/Contents/Resources/示例笔记/Leaf 1.2 体验.md",encoding:.utf8)
    check("!!document.querySelector('svg.mermaid-flowchart') && !!document.querySelector('svg.mermaid-sequence')")
    lib.follow("sub/测试%20文档.html#more",from:n)
    precondition(lib.current?.url == other)
    let page = try requireWeb(lib.current!)
    waitFor("带空格、中文及锚点的链接") {
        evaluate(page,"Math.abs(document.querySelector('h2').getBoundingClientRect().top - 18)<3") as? Bool == true
    }
    _ = evaluate(page,"window.previous = document.querySelector('h1'); 1")
    lib.current!.text += "<p>测试修改</p>"
    waitFor("HTML 增量渲染") {
        evaluate(page,"window.previous===document.querySelector('h1') && document.body.innerText.includes('测试修改')") as? Bool == true
    }
    let article = lib.current!
    let sample = """
    <!doctype html><style>*{box-sizing:border-box}body{margin:0}
    main{max-width:990px;margin:32px auto;padding:0 20px}p{max-width:730px}</style>
    <main><h1>适宽讲义</h1><p>说明</p></main>
    """
    window.setContentSize(NSSize(width:1510,height:750))
    article.fitWidth = true
    article.text = sample
    func widthCheck(_ js:String) {
        waitFor(js) { evaluate(page,js) as? Bool == true }
    }
    let fits = "innerWidth>1100 && document.querySelector('main')?.offsetWidth===innerWidth && document.querySelector('h1').getBoundingClientRect().left===20"
    widthCheck(fits)
    widthCheck("document.querySelector('p').offsetWidth===730")
    lib.theme = .blue
    spin()
    widthCheck("getComputedStyle(document.documentElement).getPropertyValue('--fg') === ''")
    lib.theme = .system
    article.fitWidth = false
    widthCheck("document.querySelector('main').offsetWidth===990")
    article.fitWidth = true
    widthCheck(fits)
    precondition(article.text == sample)
    article.text += "<footer>更新</footer>"
    widthCheck("!!document.querySelector('footer') && " + fits)
    article.mode = .split
    let split = try requireWeb(article)
    waitFor("窄分屏不出现横向滚动条") {
        evaluate(split,"innerWidth<990 && document.documentElement.scrollWidth===innerWidth && document.querySelector('main')?.offsetWidth===innerWidth") as? Bool == true
    }
    for url in ["file:///tmp/test","leaf-local://host/","javascript:void(0)","data:text/html,hello","mailto:test@example.org"] {
        lib.openWebLink(URL(string:url)!,from:article)
        precondition(lib.browser == nil)
    }
    precondition(WebSession.allows(URL(string:"https://example.org/docs#chapter")!))
    precondition(WebSession.allows(URL(string:"http://example.org/")!))
    let local = URL(string:"http://127.0.0.1:0/leaf-test")!
    let original = article.text
    lib.openWebLink(local,from:article)
    let firstWeb = lib.browser!
    precondition(lib.tabs.map(\.id) == [n.id,article.id,firstWeb.id])
    precondition(lib.current == nil && lib.visibleDocument === article && !lib.showsOutline)
    precondition(firstWeb.view.configuration.urlSchemeHandler(forURLScheme:"leaf-local") == nil)
    precondition(!firstWeb.view.configuration.websiteDataStore.isPersistent)
    waitFor("网页挂载") {firstWeb.view.window === window}
    lib.open(other)
    waitFor("回到原文") {firstWeb.view.window == nil}
    precondition(lib.current === article && article.dirty && article.text == original && article.mode == .split)
    precondition(article.navigation.preview?.web === split)
    lib.selected = lib.tabs[2]
    waitFor("切回网页") {firstWeb.view.window === window}
    precondition(firstWeb.view.navigationDelegate === firstWeb)
    lib.current = n
    lib.openWebLink(local,from:article)
    precondition(lib.tabs.count == 3)
    lib.openWebLink(local,from:n)
    let secondWeb = lib.browser!
    precondition(lib.tabs.map(\.id) == [n.id,secondWeb.id,article.id,firstWeb.id])
    precondition(secondWeb.view !== firstWeb.view)
    lib.rememberTabs()
    let restored = Library()
    restored.restoreFolder()
    precondition(restored.notes.map { $0.url } == [file,other] && restored.current?.url == file)
    precondition(restored.notes.allSatisfy { !$0.dirty })
    precondition(restored.tabs.count == 2 && restored.browser == nil)
    lib.close(.web(firstWeb))
    precondition(lib.browser === secondWeb && firstWeb.view.navigationDelegate == nil)
    lib.close(lib.selected!)
    precondition(lib.current === n && lib.tabs.count == 2 && secondWeb.view.navigationDelegate == nil)
    lib.reopen()
    precondition(lib.browser?.sourceID == n.id && lib.browser?.address == local)
    lib.close(lib.selected!)
    precondition(lib.current === n)
    restored.openWebLink(local,from:restored.current!)
    restored.close(.file(restored.notes[0]))
    precondition(restored.browser != nil && restored.visibleDocument == nil)
    restored.close(restored.selected!)
    precondition(restored.current?.url == other)
    print("PASS  Web tabs, source state, isolation, close order & file-only restoration")
    lib.query="普通文本"
    lib.visit(results.hits.first(where:{$0.url == txt})!)
    waitFor("全文搜索跳转") {
        guard let view = lib.current?.navigation.editor?.view else { return false }
        return (view.string as NSString).substring(with:view.selectedRange()) == "普通文本"
    }
}


private func previewWidthTests(_ root:URL) throws {
    let lib = Library()
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1320,height:640),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
    window.contentView = NSHostingView(rootView:Workspace(lib:lib))
    window.setContentSize(NSSize(width:1320,height:640))
    window.orderBack(nil)
    defer {window.orderOut(nil)}
    func open(_ name:String,_ text:String) throws -> Note {
        let file = root.appendingPathComponent(name)
        try Data(text.utf8).write(to:file)
        lib.open(file)
        return lib.current!
    }
    func check(_ web:WKWebView,_ rule:String) {
        waitFor(rule) {evaluate(web,rule) as? Bool == true}
    }
    func measure(_ web:WKWebView,_ label:String) {
        let sizes = evaluate(web,"[innerWidth,document.querySelector('h1').getBoundingClientRect().left,document.querySelector('h1').offsetWidth].join('/')")
        print(label,"viewport/left/content",sizes)
    }
    let noOverflow = "document.documentElement.scrollWidth <= innerWidth+1"
    let md = try open("适宽.md","# 适宽\n\n|列|数值|\n|---|---|\n|A|1|\n\n~~~\n" + String(repeating:"long-code-",count:90) + "\n~~~")
    let web = try requireWeb(md)
    let wide = "innerWidth>1000 && document.querySelector('h1')?.offsetWidth >= innerWidth-56"
    check(web,wide)
    measure(web,"Markdown fit")
    check(web,noOverflow + " && !!document.querySelector('table') && document.querySelector('pre').scrollWidth>innerWidth")
    md.fitWidth = false
    check(web,"document.querySelector('h1').offsetWidth === 735")
    measure(web,"Markdown narrow")
    md.fitWidth = true
    check(web,wide)
    md.mode = .split
    let mdSplit = try requireWeb(md)
    check(mdSplit,"innerWidth<700 && document.querySelector('h1')?.offsetWidth >= innerWidth-30 && " + noOverflow)
    measure(mdSplit,"Markdown split")
    precondition(!md.dirty)
    let html = try open("多层.html","""
        <!doctype html><style>
        body{margin:0 auto;max-width:760px;padding:0 7%}
        .page{max-width:870px;margin:auto;padding:0 6%}
        main{width:740px;margin:auto}
        .card{width:50%;margin:auto;padding:12px;box-sizing:border-box}
        .columns{display:grid;grid-template-columns:1fr 1fr}
        main>article{max-width:420px;margin:auto;padding:0 8%}
        </style><div id="app"><div class="page"><main><h1>多层页面</h1>
        <div class="card">卡片</div><div class="columns"><article>左</article><article>右</article></div>
        <article>卡片一</article><article>卡片二</article></main></div></div>
        """)
    let page = try requireWeb(html)
    precondition(!html.fitWidth)
    html.fitWidth = true
    let fit = "document.querySelector('h1')?.offsetWidth>=innerWidth-58 && " + noOverflow
    check(page,fit)
    measure(page,"HTML fit")
    check(page,"Array.from(document.querySelectorAll('main>article')).every(el=>getComputedStyle(el).maxWidth==='420px' && parseFloat(getComputedStyle(el).paddingLeft)>60)")
    check(page,"Math.abs(document.querySelector('.card').offsetWidth*2-document.querySelector('main').offsetWidth)<=1 && getComputedStyle(document.querySelector('.card')).paddingLeft==='12px' && document.querySelector('article').offsetWidth<innerWidth*0.51")
    html.fitWidth = false
    check(page,"document.querySelector('main').offsetWidth===740 && document.body.clientWidth<innerWidth")
    measure(page,"HTML original")
    html.fitWidth = true
    check(page,fit)
    window.setContentSize(NSSize(width:810,height:620))
    check(page,"innerWidth<700 && " + fit)
    html.mode = .split
    let htmlSplit = try requireWeb(html)
    check(htmlSplit,"innerWidth<410 && " + fit)
    measure(htmlSplit,"HTML split")
    precondition(!html.dirty)
    print("PASS  Adaptive Markdown and nested HTML widths, narrow/original modes, split views & overflow")
}
