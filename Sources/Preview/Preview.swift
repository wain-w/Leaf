import SwiftUI
import WebKit
import UniformTypeIdentifiers

func markdown(_ source:String, positions:Bool) throws -> String {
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
    try process.run()
    DispatchQueue.global().async {
        try? input.fileHandleForWriting.write(contentsOf:Data(source.utf8))
        try? input.fileHandleForWriting.close()
    }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw problem("无法渲染，暂时显示源码。") }
    return String(decoding:data,as:UTF8.self)
}

// Preserve literal cell text, including leading zeros, quoted line breaks and escaped quotes.
// Fall back to the complete source for unfinished edits or oversized tables.
private func tableHTML(_ source:String, separator:Character) -> String? {
    guard !source.isEmpty, source.utf8.count <= 2_000_000 else {return nil}
    var html = "<table>", tag = "th", field = ""
    var quoted = false, closed = false, startRow = true, cells = 0
    func appendField() {
        if startRow {html += "<tr>"; startRow = false}
        html += "<\(tag)>\(escape(field))</\(tag)>"
        cells += 1
        field = ""
        closed = false
    }
    for c in source {
        guard cells < 20_000 else {return nil}
        if quoted {
            if c == "\"" {quoted = false; closed = true}
            else {field.append(c)}
        } else if c == separator {
            appendField()
        } else if c == "\n" || c == "\r" || c == "\r\n" {
            appendField()
            html += "</tr>"
            startRow = true
            tag = "td"
        } else if c == "\"" && (field.isEmpty || closed) {
            if closed {field.append(c)}
            quoted = true
            closed = false
        } else {
            guard !closed else {return nil}
            field.append(c)
        }
    }
    guard !quoted else {return nil}
    if !startRow || !field.isEmpty || closed {appendField(); html += "</tr>"}
    return html + "</table>"
}

func page(_ source:String, _ kind:Kind, positions:Bool = false) -> String {
    if kind == .html { return source }
    var plain:String {"<div class='plain'>\(escape(source))</div>"}
    let body:String
    var extraStyle = ""
    if kind == .csv || kind == .tsv {
        body = tableHTML(source,separator:kind == .csv ? "," : "\t") ?? plain
        extraStyle = "article{max-width:none;padding:20px} table{margin:0} th,td{white-space:pre-wrap;min-width:5em;max-width:36em;vertical-align:top}"
    } else if kind == .code {
        body = plain
        extraStyle = "article{max-width:none;padding:24px} .plain{font:14px/1.7 ui-monospace,Menlo,monospace}"
    } else if kind == .md {
        do {
            body = try markdown(source,positions:positions)
                .replacingOccurrences(of:"<pre class=\"mermaid\"",with:"<pre class=\"leaf-diagram\"")
        }
        catch { body = "<blockquote>\(escape(error.localizedDescription))</blockquote>" + plain }
    } else {body = plain}
    return "<!doctype html><meta charset='utf-8'><style>\(css)\(extraStyle)</style><article data-leaf>\(body)</article>"
}

// Give each document an isolated origin. Only serve local assets within its directory.
final class LocalPage: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
    let note:Note
    let origin = URL(string:"leaf-local://\(UUID().uuidString.lowercased())/")!
    var html = ""
    weak var web:WKWebView?
    var pending:Heading?
    var sourcePositions = false
    var offset:Double = 0
    var ready = false
    private var rendered:Int?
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
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        do {
            guard let url = task.request.url, url.host == origin.host else { throw URLError(.noPermissionsToReadFile) }
            var headers = ["Cache-Control":"no-store","X-Content-Type-Options":"nosniff"]
            let data:Data
            if url.path == "/" {
                let scripts = allowsScripts ? "'unsafe-inline' leaf-local:" : "'none'"
                headers["Content-Security-Policy"] = "default-src 'none'; script-src \(scripts); style-src 'unsafe-inline' leaf-local:; img-src leaf-local: data: blob:; font-src leaf-local: data:; media-src leaf-local: data:; connect-src leaf-local:; base-uri 'none'; form-action 'none'"
                headers["Content-Type"] = "text/html; charset=utf-8"
                data = Data(html.utf8)
            } else {
                let root = note.url.deletingLastPathComponent().resolvingSymlinksInPath()
                let file = root.appendingPathComponent(url.path).standardizedFileURL.resolvingSymlinksInPath()
                let ext = file.pathExtension.lowercased()
                let allowed = ["css","jpg","jpeg","webp","gif","png","svg","avif","bmp","ico","woff","woff2","ttf","otf","mp3","mp4","mov","webm"]
                guard file.path.hasPrefix(root.path + "/"), allowed.contains(ext) || (allowsScripts && ["js","mjs","json"].contains(ext)),
                      (try file.resourceValues(forKeys:[.isRegularFileKey])).isRegularFile == true
                else { throw URLError(.noPermissionsToReadFile) }
                let types = ["css":"text/css","js":"text/javascript","mjs":"text/javascript","svg":"image/svg+xml"]
                headers["Content-Type"] = types[ext] ?? UTType(filenameExtension:ext)?.preferredMIMEType ?? "application/octet-stream"
                data = try Data(contentsOf:file)
            }
            let response = HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:headers)!
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        } catch { task.didFailWithError(error) }
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if action.targetFrame?.isMainFrame == true && url.scheme == origin.scheme && url.host == origin.host && url.path == "/" {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        guard action.navigationType == .linkActivated, action.sourceFrame.isMainFrame,
              action.targetFrame?.isMainFrame != false, WebSession.allows(url) else {return}
        note.library?.openWebLink(url,from:note)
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
        let source = note.text, kind = note.kind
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
        DispatchQueue.global(qos:.userInitiated).asyncAfter(deadline:.now() + (first ? 0 : 0.18)) { [weak self,weak view] in
            guard DispatchQueue.main.sync(execute:{self?.revision == version}) else { return }
            let html = page(source,kind,positions:positions)
            // Patching cannot rerun initialization or clear handlers left by a previous script.
            let scripted = kind == .html && html.range(of:#"(?i)<script\b|\bonload\s*="#,options:.regularExpression) != nil
            DispatchQueue.main.async {
                guard let self,let view, self.revision == version else { return }
                let load = {
                    guard self.revision == version else { return }
                    if self.ready {self.offset = self.note.readOffset}
                    self.displayedReload = reload
                    self.reloadOnEdit = scripted
                    self.ready = false
                    self.mermaidLoaded = false
                    self.html = html
                    if kind == .html, view.url?.fragment != nil {
                        view.reloadFromOrigin()
                    } else {
                        var url = URLComponents(url:self.origin,resolvingAgainstBaseURL:false)!
                        if kind == .html && view.url == nil {url.percentEncodedFragment = self.note.htmlFragment}
                        view.load(URLRequest(url:url.url!,cachePolicy:.reloadIgnoringLocalCacheData))
                    }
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
        config.setURLSchemeHandler(context.coordinator,forURLScheme:"leaf-local")
        config.defaultWebpagePreferences.allowsContentJavaScript = context.coordinator.allowsScripts
        config.userContentController.add(context.coordinator,contentWorld:.defaultClient,name:"position")
        config.userContentController.add(context.coordinator,contentWorld:.defaultClient,name:"documentLink")
        let script = scrollScript + "\nconst leafIsHTML = \(note.kind == .html);\n" + LocalPage.client
        config.userContentController.addUserScript(WKUserScript(source:script,injectionTime:.atDocumentEnd,forMainFrameOnly:true,in:.defaultClient))
        let view = WKWebView(frame:.zero,configuration:config)
        context.coordinator.web = view
        note.navigation.preview = context.coordinator
        view.navigationDelegate = context.coordinator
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
        if coordinator.note.kind == .html, let url = view.url {
            coordinator.note.htmlFragment = URLComponents(url:url,resolvingAgainstBaseURL:false)?.percentEncodedFragment
        }
        view.configuration.userContentController.removeScriptMessageHandler(forName:"position",contentWorld:.defaultClient)
        view.configuration.userContentController.removeScriptMessageHandler(forName:"documentLink",contentWorld:.defaultClient)
        view.navigationDelegate = nil
        if coordinator.ready {
            view.evaluateJavaScript("window.scrollY") { value,_ in
                guard let y = value as? Double, let current = coordinator.note.navigation.preview,
                      current === coordinator,abs(y-coordinator.note.readOffset) > 1.5 else {return}
                coordinator.note.readOffset = y
            }
        }
    }
}
