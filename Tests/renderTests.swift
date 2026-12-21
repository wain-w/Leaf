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
    let html = """
    <!doctype html><title>static</title><link rel="stylesheet" href="theme.css">
    <h1></h1><img src="测试图.png"><noscript><style>h1{display:none}</style>备用</noscript>
    <a href="#browse/group">目录</a><output></output>
    <script src="script.js"></script><script>
    document.querySelector('h1').textContent='功能树'
    addEventListener('hashchange', () => document.querySelector('output').value = location.hash)
    </script>
    """
    let samples = [("html",html),("htm",html),("md","# 样例\n\n![](测试图.png)"),("txt","<b>普通文本</b>")]
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:780,height:550),styleMask:[.titled],backing:.buffered,defer:false)
    defer {window.orderOut(nil)}
    for (ext,text) in samples {
        let file = dir.appendingPathComponent("input."+ext)
        try Data(text.utf8).write(to:file)
        let note = try Note(file)
        window.contentView = NSHostingView(rootView:Preview(note:note,zoom:1))
        window.orderBack(nil)
        let view = try requireWeb(note)
        let isHTML = ext == "html" || ext == "htm"
        precondition(view.configuration.defaultWebpagePreferences.allowsContentJavaScript == isHTML)
        if isHTML || ext == "md" {
            precondition(evaluate(view,"LeafPage.handlesLink('#browse/group')") as? Bool == !isHTML)
            precondition(evaluate(view,"LeafPage.handlesLink('next.html#more') && !LeafPage.handlesLink('https://example.org/#more')") as? Bool == true)
        }
        let body = evaluate(view,"document.body.innerText") as! String
        if isHTML {
            precondition(body.contains("功能树") && !body.contains("备用"))
            precondition(evaluate(view,"document.title") as? String == "interactive")
            precondition(evaluate(view,"getComputedStyle(document.querySelector('h1')).color") as? String == "rgb(10, 99, 70)")
            _ = evaluate(view,"document.querySelector('a').click(); 1")
            waitFor("HTML 页内跳转触发 hashchange") {
                evaluate(view,"document.querySelector('output').value === '#browse/group'") as? Bool == true
            }
            note.text = html.replacingOccurrences(of:"功能树",with:"新内容")
            waitFor("编辑后重新运行 HTML 脚本") {
                evaluate(view,"document.body.innerText.includes('新内容')") as? Bool == true
            }
        } else if ext == "md" {precondition(body.contains("样例"))}
        else {precondition(body.contains("<b>普通文本</b>"))}
        if isHTML || ext == "md" {precondition(evaluate(view,"document.querySelector('img').naturalWidth") as? Int == 128)}
        if ext == "html" {
            for label in ["首次","修改"] {
                note.text = #"<body onLoad = "document.querySelector('p').textContent='\#(label)'"><p>加载中</p>"#
                waitFor("编辑后执行 onload") {
                    evaluate(view,"document.querySelector('p')?.textContent || ''") as? String == label
                }
            }
            note.text = "<p>静态正文</p>"
            waitFor("移除页面脚本") {
                evaluate(view,"document.body.innerText === '静态正文' && !document.body.onload") as? Bool == true
            }
        }
    }
}
