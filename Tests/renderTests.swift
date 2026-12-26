import SwiftUI
import WebKit

func renderTests(_ root:URL) throws {
    let sample = "# Leaf 中文\n\n**离线预览**"
    let plain = try markdown(sample,positions:false)
    let positioned = try markdown(sample,positions:true)
    precondition(plain.contains("<strong>离线预览</strong>") && positioned.contains("data-pos="))
    print("PASS  Bundled Pandoc, Unicode and source positions")
    let csv = try TableRows(source:"名称,编号,说明,\r\n\"苹果,梨\",001,\"a\"\"b\n<script>\",\r\n",url:root,stamp:nil,separator:44)
    precondition(csv.row(0) == ["名称","编号","说明",""] && csv.row(1) == ["苹果,梨","001","a\"b\n<script>",""])
    let tsv = try TableRows(source:"x\ty\n1\t2",url:root,stamp:nil,separator:9)
    precondition(tsv.row(1) == ["1","2"])
    precondition((try? TableRows(source:"x,\"unfinished",url:root,stamp:nil,separator:44)) == nil)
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
    try frameTests(root,window)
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

private func frameTests(_ root:URL,_ window:NSWindow) throws {
    let strict = #"<meta http-equiv="Content-Security-Policy" content="frame-src 'none'; script-src file:">"#
    precondition(page(strict,.html) == strict)
    let local = #"<meta content="child-src 'self' file:; connect-src 'none'" http-equiv="Content-Security-Policy">"#
    precondition(page(local,.html) == local.replacingOccurrences(of:"file:",with:"leaf-local:"))
    let fm = FileManager.default
    let base = root.appendingPathComponent("文档",isDirectory:true)
    let sub = base.appendingPathComponent("子 页面",isDirectory:true)
    try fm.createDirectory(at:sub,withIntermediateDirectories:true)
    let main = base.appendingPathComponent("index.html")
    let child = sub.appendingPathComponent("图表.html")
    let outside = root.appendingPathComponent("外部.html")
    try Data("<script>parent.postMessage('outside','*')</script>".utf8).write(to:outside)
    try fm.createSymbolicLink(at:base.appendingPathComponent("alias.html"),withDestinationURL:outside)
    try Data("document.title='local'".utf8).write(to:sub.appendingPathComponent("child.js"))
    try Data("<script>top.postMessage('nested','*')</script>".utf8).write(to:sub.appendingPathComponent("nested.htm"))
    try Data("""
    <script src="child.js"></script>
    <script src="data:text/javascript,document.title='unexpected'"></script><script>
    addEventListener('message',e=>{if(e.data==='ping')parent.postMessage(document.title+location.search+location.hash,'*')});
    parent.postMessage('ready','*')
    </script><iframe src="nested.htm"></iframe>
    """.utf8).write(to:child)
    try Data("""
    <meta http-equiv="Content-Security-Policy" content="default-src 'none';frame-src file:;script-src 'unsafe-inline'">
    <body><script>
    const frame=document.createElement('iframe');
    addEventListener('message',e=>{
        if(e.source===frame.contentWindow && e.data==='ready')frame.contentWindow.postMessage('ping','*');
        else document.body.dataset.results=(document.body.dataset.results||'')+e.data+';';
    });
    frame.src='\(child.absoluteString)?embed=1#entry';
    const host=document.createElement('div');
    document.body.append(host);
    host.attachShadow({mode:'open'}).append(frame);
    </script>
    <section id="late"></section>
    <button id="mount">Mount</button>
    <script>
    document.querySelector('#mount').onclick = () => {
        const root = document.querySelector('#late').attachShadow({mode:'open'});
        const child = document.createElement('iframe');
        child.src = '\(child.absoluteString)?late=1#route';
        addEventListener('message',e=>{
            if(e.source===child.contentWindow && e.data==='ready')child.contentWindow.postMessage('ping','*');
        });
        root.append(child);
    };
    </script>
    <iframe src="子 页面/nested.htm"></iframe>
    <iframe class="invalid" src="missing.html"></iframe>
    <iframe class="invalid" src="alias.html"></iframe>
    <iframe class="invalid" src="\(outside.absoluteString)"></iframe>
    <iframe class="invalid" src="https://example.invalid/map.html"></iframe>
    <iframe class="invalid" src="子 页面/child.js"></iframe>
    """.utf8).write(to:main)
    let note = try Note(main)
    window.contentView = NSHostingView(rootView:Preview(note:note,zoom:1))
    window.orderBack(nil)
    let view = try requireWeb(note)
    waitFor("嵌入页面双向通信、查询参数、锚点和嵌套资源") {
        evaluate(view,"document.body.dataset.results?.split('nested;').length===3 && document.body.dataset.results.includes('local?embed=1#entry;')") as? Bool == true
    }
    waitFor("拦截无效、外部和越界嵌入并显示提示") {
        evaluate(view,"[...document.querySelectorAll('.invalid')].every(f=>f.contentDocument?.body?.innerText.includes('无法加载嵌入页面'))") as? Bool == true
    }
    precondition(evaluate(view,"!document.body.dataset.results.includes('outside')") as? Bool == true)
    _ = evaluate(view,"document.querySelector('div').shadowRoot.querySelector('iframe').src='子 页面/nested.htm#other'; 1")
    waitFor("切换已加载的嵌入页面") {
        evaluate(view,"document.body.dataset.results.split('nested;').length===4") as? Bool == true
    }
    _ = evaluate(view,"document.querySelector('#mount').click(); 1")
    waitFor("首页加载后再挂载开放的 Shadow DOM，嵌入页面完成双向通信") {
        evaluate(view,"document.body.dataset.results.includes('local?late=1#route;')") as? Bool == true
    }
    _ = evaluate(view,"document.querySelector('#late').shadowRoot.querySelector('iframe').src='\(outside.absoluteString)'; 1")
    waitFor("动态嵌入页面仍然拦截越界路径") {
        evaluate(view,"document.querySelector('#late').shadowRoot.querySelector('iframe').contentDocument?.body?.innerText.includes('无法加载嵌入页面')") as? Bool == true
    }
    try Data("document.title='refreshed'".utf8).write(to:sub.appendingPathComponent("child.js"))
    note.reloadID += 1
    waitFor("刷新嵌入页面") {
        evaluate(view,"!!document.body?.dataset.results?.includes('refreshed?embed=1#entry;')") as? Bool == true
    }
    precondition(!note.dirty && note.text.contains("frame-src file:"))
    print("PASS  Local frames, nested assets, messaging, blocked paths and reload")
}
