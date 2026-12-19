import SwiftUI
import WebKit

func renderTests(_ root:URL) throws {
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
