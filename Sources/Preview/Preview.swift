import SwiftUI
import Combine
import WebKit
import UniformTypeIdentifiers

func markdown(_ source:String, positions:Bool, job:RenderJob = RenderJob()) throws -> String {
    let process = Process()
    guard let pandoc = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("pandoc"),
          FileManager.default.isExecutableFile(atPath:pandoc.path) else {
        throw problem("缺少内置 Pandoc，暂时显示 Markdown 源码。请重新安装 Leaf。")
    }
    process.executableURL = pandoc
    process.arguments = ["--sandbox","-f",positions ? "gfm-raw_html+sourcepos" : "gfm-raw_html","-t","html5","--wrap=none","--no-highlight"]
    let input = Pipe(), output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    // The reader can terminate during a write when a newer edit supersedes it.
    _ = fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
    try job.start(process)
    DispatchQueue.global().async {
        try? input.fileHandleForWriting.write(contentsOf:Data(source.utf8))
        try? input.fileHandleForWriting.close()
    }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw problem("无法渲染，暂时显示源码。") }
    return String(decoding:data,as:UTF8.self)
}

func page(_ source:String, _ kind:Kind, positions:Bool = false, ext:String = "", job:RenderJob = RenderJob()) -> String {
    if kind == .html { return LocalPage.previewHTML(source) }
    var plain:String {"<div class='plain'>\(escape(source))</div>"}
    let body:String
    var extraStyle = ""
    if kind.table || kind == .code {
        body = kind == .code && !ext.isEmpty ? (CodePreview.html(source,ext:ext) ?? plain) : plain
        extraStyle = CodePreview.style + "article{max-width:none;padding:24px} .plain{font:14px/1.7 ui-monospace,Menlo,monospace}"
    } else if kind == .md {
        do {
            body = try markdown(source,positions:positions,job:job)
                .replacingOccurrences(of:"<pre class=\"mermaid\"",with:"<pre class=\"leaf-diagram\"")
        }
        catch { job.failed = true; body = "<blockquote>\(escape(error.localizedDescription))</blockquote>" + plain }
    } else {body = plain}
    return "<!doctype html><meta charset='utf-8'><style>\(css)\(extraStyle)</style><article data-leaf>\(body)</article>"
}

// Give each document an isolated origin. Only serve local assets within its directory.
final class LocalPage: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
    let note:Note
    let origin = URL(string:"leaf-local://\(UUID().uuidString.lowercased())/")!
    var html = ""
    weak var web:WKWebView?
    var history:AnyCancellable?
    var pending:Heading?
    var activeForms = Set<String>()
    var click:(url:URL?,main:Bool,time:TimeInterval)?
    func accepts(_ frame:WKFrameInfo)->Bool {
        if frame.isMainFrame {return true}
        guard allowsScripts,let url = frame.request.url else {return false}
        if framePage(url) {return true}
        return url.absoluteString == "about:srcdoc" && frame.securityOrigin.protocol == origin.scheme &&
            frame.securityOrigin.host == origin.host
    }
    var sourcePositions = false
    var offset:Double = 0
    var ready = false
    private var rendered:Int?
    var job:RenderJob?
    private var reloadOnEdit = false
    private var requestedReload = 0
    private var displayedReload = 0
    private var bookmark:[String:Any]?
    var allowsScripts:Bool { note.kind == .html }
    var revision = 0
    var mermaidLoaded = false
    private var fitted:Bool?
    private var palette:Palette?
    static func resource(_ name:String) -> String {
        guard let path = Bundle.main.url(forResource:name,withExtension:"js",subdirectory:"Web") else {return ""}
        return (try? String(contentsOf:path,encoding:.utf8)) ?? ""
    }
    static let client = resource("leaf")
    static let mermaid = resource("mermaid.min")
    init(_ note:Note) { self.note = note; offset = note.readOffset }
    private var contentPolicy:String {
        let scripts = allowsScripts ? "'unsafe-inline' leaf-local:" : "'none'"
        let frames = allowsScripts ? "leaf-local:" : "'none'"
        return "default-src 'none'; frame-src \(frames); script-src \(scripts); style-src 'unsafe-inline' leaf-local:; img-src leaf-local: data: blob:; font-src leaf-local: data:; media-src leaf-local: data:; connect-src leaf-local:; base-uri 'none'; form-action 'none'"
    }
    func local(_ url:URL) -> Bool {
        url.scheme == origin.scheme && url.host == origin.host && url.port == nil && url.user == nil && url.password == nil
    }
    func framePage(_ url:URL) -> Bool {
        allowsScripts && local(url) && (Kind(url) == .html || url.path == "/.leaf-frame-error")
    }
    // Scheme callbacks run on the UI thread. Limit disk reads per preview and
    // never send a response to WebKit after it has stopped a request.
    private let resources = DispatchQueue(label:"Leaf.preview.resources",qos:.userInitiated)
    private var reads = [ObjectIdentifier:DispatchWorkItem]()

    private static func resource(_ url:URL,document:URL,frame:Bool,scripts:Bool) throws -> (Data,String) {
        let root = document.deletingLastPathComponent()
        let file = root.appendingPathComponent(url.path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"), file != document,
              (try? file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true
        else {throw URLError(.noPermissionsToReadFile)}
        if frame {
            guard Kind(file) == .html else {throw URLError(.noPermissionsToReadFile)}
            let source = try Data(contentsOf:file,options:.mappedIfSafe)
            guard !source.isEmpty else {throw URLError(.zeroByteResource)}
            if source.range(of:Data("file:".utf8)) != nil, let text = String(data:source,encoding:.utf8) {
                return (Data(previewHTML(text).utf8),"text/html; charset=utf-8")
            }
            return (source,"text/html; charset=utf-8")
        }
        let ext = file.pathExtension.lowercased()
        let allowed = ["css","jpg","jpeg","webp","gif","png","svg","avif","bmp","ico","woff","woff2","ttf","otf","mp3","mp4","mov","webm"]
        guard allowed.contains(ext) || (scripts && ["js","mjs","json"].contains(ext))
        else {throw URLError(.noPermissionsToReadFile)}
        let types = ["css":"text/css","js":"text/javascript","mjs":"text/javascript","svg":"image/svg+xml","json":"application/json"]
        let type = types[ext] ?? UTType(filenameExtension:ext)?.preferredMIMEType ?? "application/octet-stream"
        return (try Data(contentsOf:file,options:.mappedIfSafe),type)
    }

    func webView(_ webView:WKWebView,start task:WKURLSchemeTask) {
        guard let url = task.request.url, local(url) else {task.didFailWithError(URLError(.badURL));return}
        let main = url.path == documentURL.path
        let frame = framePage(url)
        let document = note.url, scripts = allowsScripts, source = main ? html : nil
        let key = ObjectIdentifier(task)
        let work = DispatchWorkItem { [weak self] in
            let result = Result { () throws -> (Data,String) in
                if let source {return (Data(source.utf8),"text/html; charset=utf-8")}
                return try LocalPage.resource(url,document:document,frame:frame,scripts:scripts)
            }
            DispatchQueue.main.async {
                guard let self, self.reads.removeValue(forKey:key) != nil else {return}
                let data:Data, mime:String
                switch result {
                case .success(let value): (data,mime) = value
                case .failure(let error):
                    if !frame {
                        self.issue("部分资源无法加载")
                        task.didFailWithError(error)
                        return
                    }
                    self.issue("嵌入页面缺失或无权访问")
                    mime = "text/html; charset=utf-8"
                    data = Data("<!doctype html><meta charset=utf-8><p role=alert>无法加载嵌入页面。请检查文件是否存在，并使用当前文档目录或子目录中的 HTML 文件。</p>".utf8)
                }
                var headers = ["Cache-Control":"no-store","X-Content-Type-Options":"nosniff","Content-Type":mime]
                if main || frame {headers["Content-Security-Policy"] = self.contentPolicy}
                let response = HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:headers)!
                task.didReceive(response)
                task.didReceive(data)
                task.didFinish()
            }
        }
        reads[key] = work
        resources.async(execute:work)
    }
    func webView(_ webView:WKWebView,stop task:WKURLSchemeTask) {
        reads.removeValue(forKey:ObjectIdentifier(task))?.cancel()
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if action.targetFrame?.isMainFrame == true && local(url) {
            // pushState/replaceState may have changed the base before a query-only link.
            if allowsScripts && action.sourceFrame.isMainFrame && url.path == webView.url?.path && url.path != documentURL.path {
                saveRoute(webView)
            }
            if url.path == documentURL.path {
                decisionHandler(.allow)
                return
            }
        }
        if action.targetFrame?.isMainFrame == false,
           (framePage(url) && url.path != documentURL.path) || (allowsScripts && ["about:blank","about:srcdoc"].contains(url.absoluteString)) {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        route(action,url)
    }

    func route(_ action:WKNavigationAction,_ url:URL) {
        guard note.navigation.preview === self, note.library?.current === note,
              accepts(action.sourceFrame) else {return}
        let gesture = click
        click = nil
        let clicked = gesture.map {
            $0.main == action.sourceFrame.isMainFrame && $0.url == action.sourceFrame.request.url &&
                ProcessInfo.processInfo.systemUptime - $0.time < 0.15
        } ?? false
        // WebKit blocks automatic popups. In-place script navigation additionally
        // needs a recent trusted click and may only use the normal GET routes.
        let scripted = allowsScripts && action.navigationType == .other && action.request.httpMethod == "GET"
            && (action.targetFrame == nil || clicked)
        if action.navigationType == .linkActivated || scripted {
            if WebSession.allows(url) {note.library?.openWebLink(url,from:note);return}
            if allowsScripts && local(url) {
                followLink(url.absoluteString,source:action.sourceFrame.request.url)
                return
            }
        }
        if allowsScripts {issue("此跳转受到限制")}
    }
    func issue(_ text:String) {
        guard allowsScripts, note.navigation.preview === self, !note.previewIssues.contains(text) else {return}
        note.previewIssues.insert(text)
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {
        ready = false
        issue("网页进程已退出，请重新加载")
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        if (error as? URLError)?.code != .cancelled {issue("页面加载失败")}
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {
        if (error as? URLError)?.code != .cancelled {issue("页面加载中断")}
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        ready = true
        fitted = nil
        applyTheme()
        applyWidth()
        let lines = note.index.headings.map(\.line)
        webView.callAsyncJavaScript("LeafScroll.start(lines,count,offset,mark)",
            arguments:["lines":lines,"count":note.index.starts.count,"offset":offset,"mark":bookmark ?? [:]],
            in:nil,in:.defaultClient,completionHandler:nil)
        bookmark = nil
        afterRender()
    }
    private func afterRender() {
        if note.kind == .md && html.contains("leaf-diagram") {
            if !mermaidLoaded {
                mermaidLoaded = true
                run(Self.mermaid)
            }
            run("void LeafPage.diagrams()")
        }
        if note.navigation.anchor != nil {pending = nil; locate()}
        else if let heading = pending {pending = nil; jump(heading)}
        else if note.navigation.linked {note.navigation.editor?.scrolled()}
    }
    func setTheme(_ colors:Palette) {
        guard note.kind != .html, palette != colors else {return}
        palette = colors
        web?.underPageBackgroundColor = colors.color(colors.background)
        applyTheme()
    }
    private func applyTheme() {
        guard ready, let palette else {return}
        web?.callAsyncJavaScript("LeafPage.theme(rules)",arguments:["rules":palette.cssRules],in:nil,in:.defaultClient,completionHandler:nil)
    }
    private func applyWidth() {
        guard note.kind == .html || note.kind == .md, ready, fitted != note.fitWidth else {return}
        fitted = note.fitWidth
        run("LeafPage.fit(\(note.fitWidth),\(note.kind == .md))")
    }
    func render(_ view:WKWebView) {
        applyWidth()
        if note.indexing {
            if job?.cancelled == false {job?.cancel();revision += 1}
            return
        }
        // Keep the live DOM while the user is filling in a form. Only an explicit
        // reload may replace it. Invalidate even an already queued render.
        if note.hasFormInput && note.reloadID == displayedReload {
            if rendered != note.revision && job?.cancelled == false {
                job?.cancel()
                revision += 1
            }
            return
        }
        let source = note.text, kind = note.kind, ext = note.url.pathExtension.lowercased()
        let positions = kind == .md && note.mode == .split
        let reload = note.reloadID
        let refreshing = reload != displayedReload
        guard sourcePositions != positions || rendered != note.revision || requestedReload != reload else { return }
        requestedReload = reload
        if let target = note.navigation.resumePreview {
            pending = target
            note.navigation.resumePreview = nil
        }
        sourcePositions = positions
        let first = rendered == nil
        rendered = note.revision
        revision += 1
        let version = revision
        job?.cancel()
        let request = RenderJob()
        job = request
        let key = RenderCache.key(note,positions:positions)
        let task = BlockOperation { [weak self,weak view] in
            guard !request.cancelled else {return}
            let cached = RenderCache.get(key)
            let html = cached ?? page(source,kind,positions:positions,ext:ext,job:request)
            guard !request.cancelled else {return}
            if cached == nil && !request.failed {RenderCache.store(html,key:key)}
            // Patching cannot rerun initialization or clear handlers left by a previous script.
            let scripted = kind == .html && html.range(of:#"(?i)<(?:script|iframe)\b|\bonload\s*="#,options:.regularExpression) != nil
            DispatchQueue.main.async {
                guard let self,let view, self.revision == version else { return }
                if self.note.hasFormInput && !refreshing {self.rendered = nil;return}
                let load = {
                    guard self.revision == version else { return }
                    if self.ready {self.offset = self.note.readOffset}
                    self.displayedReload = reload
                    self.reloadOnEdit = scripted
                    self.ready = false
                    self.mermaidLoaded = false
                    self.html = html
                    self.click = nil
                    self.activeForms.removeAll()
                    if self.note.library?.liveForms.contains(self.note.id) == true {
                        self.note.library?.liveForms.remove(self.note.id)
                    }
                    self.note.previewIssues.removeAll()
                    self.saveRoute(view)
                    view.load(URLRequest(url:self.documentURL,cachePolicy:.reloadIgnoringLocalCacheData))
                }
                if self.ready && refreshing {
                    view.evaluateJavaScript("LeafScroll.bookmark()",in:nil,in:.defaultClient) { result in
                        guard self.revision == version else {return}
                        if case let .success(value) = result {self.bookmark = value as? [String:Any]}
                        load()
                    }
                } else if self.ready && !self.reloadOnEdit && !scripted {
                    let args:[String:Any] = ["source":html, "titles":self.note.index.headings.map(\.line), "count":self.note.index.starts.count]
                    view.callAsyncJavaScript("return LeafPage.patch(source,titles,count)",arguments:args,in:nil,in:.defaultClient) { result in
                        guard self.revision == version else {return}
                        if case .success(let value) = result, value as? Bool == true {
                            self.html = html
                            self.afterRender()
                        } else {
                            load()
                        }
                    }
                } else { load() }
            }
        }
        if first || (kind == .html && source.utf8.count > Note.backgroundLimit) {RenderCache.queue.addOperation(task)}
        else {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.18) {
                if !request.cancelled {RenderCache.queue.addOperation(task)}
            }
        }
    }
}

struct Preview: NSViewRepresentable {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var note:Note
    let zoom:Double
    func makeCoordinator() -> LocalPage { LocalPage(note) }
    func makeNSView(context:Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(context.coordinator,forURLScheme:"leaf-local")
        config.defaultWebpagePreferences.allowsContentJavaScript = context.coordinator.allowsScripts
        if context.coordinator.allowsScripts {
            config.userContentController.add(context.coordinator,contentWorld:.defaultClient,name:"previewIssue")
            config.userContentController.addUserScript(context.coordinator.frameScript)
            config.userContentController.addUserScript(LocalPage.shadowRootScript)
        }
        config.userContentController.add(context.coordinator,contentWorld:.defaultClient,name:"position")
        config.userContentController.add(context.coordinator,contentWorld:.defaultClient,name:"documentLink")
        let script = scrollScript + "\nconst leafIsHTML = \(note.kind == .html);\n" + LocalPage.client
        config.userContentController.addUserScript(WKUserScript(source:script,injectionTime:.atDocumentStart,forMainFrameOnly:false,in:.defaultClient))
        let view = WKWebView(frame:.zero,configuration:config)
        context.coordinator.web = view
        note.navigation.preview = context.coordinator
        view.navigationDelegate = context.coordinator
        if note.kind == .html {
            view.uiDelegate = context.coordinator
            context.coordinator.history = view.publisher(for:\.canGoBack).combineLatest(view.publisher(for:\.canGoForward))
                .receive(on:DispatchQueue.main).sink { [weak view, weak note] back,forward in
                    guard let note,let view,note.navigation.preview?.web === view else {return}
                    note.reader.canGoBack = back
                    note.reader.canGoForward = forward
                }
        }
        view.allowsMagnification = true
        view.allowsLinkPreview = false
        return view
    }
    func updateNSView(_ view:WKWebView,context:Context) {
        if view.pageZoom != zoom { view.pageZoom = zoom }
        context.coordinator.setTheme(colors)
        context.coordinator.render(view)
    }
    static func dismantleNSView(_ view:WKWebView,coordinator:LocalPage) {
        coordinator.revision += 1
        coordinator.job?.cancel()
        coordinator.history = nil
        if coordinator.note.navigation.preview === coordinator {coordinator.saveRoute(view)}
        view.configuration.userContentController.removeScriptMessageHandler(forName:"previewIssue",contentWorld:.defaultClient)
        view.configuration.userContentController.removeScriptMessageHandler(forName:"position",contentWorld:.defaultClient)
        view.configuration.userContentController.removeScriptMessageHandler(forName:"documentLink",contentWorld:.defaultClient)
        view.navigationDelegate = nil
        view.uiDelegate = nil
        if coordinator.ready {
            view.evaluateJavaScript("window.scrollY") { value,_ in
                guard let y = value as? Double, let current = coordinator.note.navigation.preview,
                      current === coordinator,abs(y-coordinator.note.readOffset) > 1.5 else {return}
                coordinator.note.readOffset = y
            }
        }
    }
}
