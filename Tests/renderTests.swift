import SwiftUI
import WebKit

func renderTests(_ root:URL) throws {
    let sample = "# Leaf 中文\n\n**离线预览**"
    let plain = try markdown(sample,positions:false)
    let positioned = try markdown(sample,positions:true)
    precondition(plain.contains("<strong>离线预览</strong>") && positioned.contains("data-pos="))
    print("PASS  Bundled Pandoc, Unicode and source positions")
    let csv = page("名称,编号,说明,\r\n\"苹果,梨\",001,\"a\"\"b\n<script>\",\r\n",.csv)
    precondition(csv.contains("<th>名称</th>") && csv.contains("<td>苹果,梨</td><td>001</td><td>a\"b\n&lt;script&gt;</td><td></td>"))
    precondition(page("x\ty\n1\t2",.tsv).contains("<td>1</td><td>2</td>"))
    precondition(page("x,\"unfinished",.csv).contains("class='plain'"))
    precondition(page("# 文本\n<script>",.code).contains("# 文本\n&lt;script&gt;"))
    print("PASS  CSV/TSV tables and escaped code")
    let dir = root
    try Data("h1{color:rgb(10, 99, 70)}".utf8).write(to:dir.appendingPathComponent("theme.css"))
    try Data("document.title='interactive'".utf8).write(to:dir.appendingPathComponent("script.js"))
    try Data(contentsOf:URL(fileURLWithPath:"Tests/Fixture.png")).write(to:dir.appendingPathComponent("测试图.png"))
    let html = "<!doctype html><title>static</title><link rel='stylesheet' href='theme.css'><h1>样例</h1><img src='测试图.png'><script src='script.js'></script>"
    let samples = [("html",html,false),("html",html,true),("md","# 样例\n\n![](测试图.png)",false),("txt","<b>普通文本</b>",false)]
    for (ext,text,js) in samples {
        let start = Date()
        let file = dir.appendingPathComponent("input."+ext)
        try Data(text.utf8).write(to:file)
        let note = try Note(file)
        note.interactive = js
        let renderer = LocalPage(note)
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(renderer,forURLScheme:"leaf-local")
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = js
        let view = WKWebView(frame:NSRect(x:0,y:0,width:780,height:550),configuration:config)
        view.navigationDelegate = renderer
        renderer.render(view)
        var done = false, ok = false
        while !renderer.ready && Date().timeIntervalSince(start)<5 {RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01))}
        view.evaluateJavaScript("[document.title,document.body.innerText,document.querySelector('img')?.naturalWidth||0,getComputedStyle(document.querySelector('h1')||document.body).color].join('|')") { result,error in
            let r = result as? String ?? String(describing:error)
            print(ext,js,r,Date().timeIntervalSince(start))
            if ext == "html" {ok = r.hasPrefix(js ? "interactive":"static") && r.contains("128|rgb(10, 99, 70)")}
            else if ext == "md" {ok = r.contains("样例") && r.contains("128|")}
            else {ok = r.contains("<b>普通文本</b>")}
            done = true
        }
        while !done && Date().timeIntervalSince(start)<6 {RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01))}
        precondition(ok, "本地资源渲染异常")
    }
}
