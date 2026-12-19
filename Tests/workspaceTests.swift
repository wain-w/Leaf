import SwiftUI
import WebKit

func workspaceTests(_ root:URL) throws {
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
    article.fitHTML = false
    widthCheck("document.querySelector('main').offsetWidth===990")
    article.fitHTML = true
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
    lib.current = n
    lib.rememberTabs()
    let restored = Library()
    restored.restoreFolder()
    precondition(restored.notes.map { $0.url } == [file,other] && restored.current?.url == file)
    precondition(restored.notes.allSatisfy { !$0.dirty && !$0.interactive })
    print("PASS  Restored tab order & selection")
    lib.query="普通文本"
    lib.visit(results.hits.first(where:{$0.url == txt})!)
    waitFor("全文搜索跳转") {
        guard let view = lib.current?.navigation.editor?.view else { return false }
        return (view.string as NSString).substring(with:view.selectedRange()) == "普通文本"
    }
}
