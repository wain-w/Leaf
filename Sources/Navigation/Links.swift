import AppKit
import WebKit

extension Library {
    func follow(_ raw:String,from origin:Note,relativeTo source:URL? = nil) {
        guard current === origin else {return}
        if raw.hasPrefix("//") {
            if let url = URL(string:"https:" + raw) {openWebLink(url,from:origin)}
            return
        }
        // Keep percent-encoded delimiters inside query and hash values intact.
        let allowed = CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn:"#%"))
        guard let encoded = raw.addingPercentEncoding(withAllowedCharacters:allowed),
              let parts = URLComponents(string:encoded), parts.user == nil, parts.password == nil,
              parts.port == nil, parts.host?.isEmpty != false,
              parts.scheme == nil || parts.scheme?.lowercased() == "file",
              !parts.path.utf8.contains(0) else {
            origin.navigation.preview?.issue("无法解析本地链接")
            return
        }
        let base = origin.url.deletingLastPathComponent()
        let document = source ?? origin.url
        let folder = document.hasDirectoryPath ? document : document.deletingLastPathComponent()
        let file = parts.path.isEmpty ? document : URL(fileURLWithPath:parts.path,relativeTo:folder)
        let target = file.standardizedFileURL.resolvingSymlinksInPath()
        guard Kind(target) != nil else {
            _ = ask("无法打开此链接","Leaf 暂不支持此链接的文件格式。")
            return
        }
        if !target.path.hasPrefix(base.path + "/") && !contains(target) {
            guard ask("打开文件夹之外的文档？",target.path,["打开","取消"]) == 0 else {return}
        }
        guard (try? target.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true else {
            _ = ask("找不到链接的文档",target.path)
            return
        }
        open(target)
        guard let note = current, note.url == target else {return}
        if note.mode != .split { note.mode = .read }
        if note.kind == .html {
            note.htmlPath = nil
            note.htmlQuery = parts.percentEncodedQuery
            note.htmlFragment = parts.percentEncodedFragment
            note.navigation.anchor = nil
            // Keep Leaf's heading offset for plain anchors, never interpret a route as a heading.
            if let fragment = parts.fragment, !fragment.isEmpty,
               fragment.rangeOfCharacter(from:CharacterSet(charactersIn:"/=&?")) == nil {
                note.navigation.anchor = fragment
            }
            if let preview = note.navigation.preview, preview.web?.window != nil {
                preview.navigate()
            }
        } else if note.kind.editable, let fragment = parts.fragment, !fragment.isEmpty {
            note.navigation.anchor = fragment
            note.navigation.preview?.locate()
        }
    }
}

extension LocalPage {
    var documentURL:URL {
        guard allowsScripts else {return origin}
        var parts = URLComponents(url:origin.appendingPathComponent(note.url.lastPathComponent),resolvingAgainstBaseURL:false)!
        if let path = note.htmlPath {parts.percentEncodedPath = path}
        parts.percentEncodedQuery = note.htmlQuery
        parts.percentEncodedFragment = note.htmlFragment
        return parts.url!
    }

    func navigate() {
        guard let web, ready else {return}
        let url = documentURL
        if web.url == url {locate(); return}
        if web.url?.path != url.path || web.url?.query != url.query {
            ready = false
            web.load(URLRequest(url:url))
        } else {
            web.callAsyncJavaScript("location.assign(destination)",arguments:["destination":url.absoluteString],
                                    in:nil,in:.defaultClient) { [weak self] _ in self?.locate() }
        }
    }

    func locate() {
        guard ready, let fragment = note.navigation.anchor, let web else {return}
        note.navigation.anchor = nil
        web.callAsyncJavaScript("return LeafPage.locate(target)",arguments:["target":fragment],in:nil,in:.defaultClient) { [weak self] result in
            guard let self,case .success(let id) = result, let index = id as? Int else {return}
            if self.note.index.headings.indices.contains(index) {
                self.note.navigation.active = index
                self.note.navigation.editor?.jump(self.note.index.headings[index])
            }
        }
    }

    func saveRoute(_ view:WKWebView) {
        guard allowsScripts, let url = view.url, local(url),
              let parts = URLComponents(url:url,resolvingAgainstBaseURL:false) else {return}
        note.htmlPath = parts.percentEncodedPath
        note.htmlQuery = parts.percentEncodedQuery
        note.htmlFragment = parts.percentEncodedFragment
    }

    // The isolated click bridge sends the original href. WebKit's fallback supplies
    // an absolute URL. Resolve both against the actual source frame, never the CWD.
    func followLink(_ raw:String,source:URL?) {
        guard let library = note.library, library.current === note else {return}
        let root = note.url.deletingLastPathComponent()
        if let url = URL(string:raw), let scheme = url.scheme?.lowercased(), scheme != "file" {
            guard allowsScripts else {return}
            if local(url), var parts = URLComponents(url:url,resolvingAgainstBaseURL:false) {
                parts.scheme = nil
                parts.host = nil
                parts.path = root.appendingPathComponent(url.path).path
                if let link = parts.string {library.follow(link,from:note)}
            } else {
                openProtocol(url)
            }
            return
        }
        let sourceFile = source.flatMap {local($0) && allowsScripts ? root.appendingPathComponent($0.path,isDirectory:$0.hasDirectoryPath) : nil}
        library.follow(raw,from:note,relativeTo:sourceFile)
    }

    private func openProtocol(_ url:URL) {
        guard let scheme = url.scheme?.lowercased(),
              !["file","leaf-local","data","javascript","blob","about","http","https"].contains(scheme),
              let app = NSWorkspace.shared.urlForApplication(toOpen:url),
              app != Bundle.main.bundleURL else {issue("链接协议不可用");return}
        let name = app.deletingPathExtension().lastPathComponent
        let action = url.host.map {"（\($0)）"} ?? ""
        guard ask("允许打开「\(name)」？","当前文档请求使用 \(scheme) 协议\(action)，可能在外部应用中执行操作。",["取消","打开"]) == 1 else {return}
        NSWorkspace.shared.open([url],withApplicationAt:app,configuration:.init()) { [weak self] _,error in
            if error != nil {DispatchQueue.main.async {self?.issue("外部应用无法打开链接")}}
        }
    }
}

// WebKit may send window.open directly here without calling the navigation delegate.
extension LocalPage:WKUIDelegate {
    func webView(_ webView:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,
                 for navigationAction:WKNavigationAction,windowFeatures:WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {route(navigationAction,url)}
        return nil
    }

    // Run as a sheet on the originating document. Never let an inactive page
    // display an application-wide modal or present its text as a Leaf warning.
    private func dialog(_ message:String,frame:WKFrameInfo,canCancel:Bool,input:String? = nil,
                        finish:@escaping (String?)->Void) {
        guard let window = web?.window, window.attachedSheet == nil,
              note.library?.current === note, note.navigation.preview === self,
              accepts(frame) else {finish(nil);return}
        let alert = NSAlert()
        alert.messageText = "网页提示 · " + note.name
        alert.informativeText = String(message.prefix(1200))
        alert.addButton(withTitle:"好")
        if canCancel {alert.addButton(withTitle:"取消").keyEquivalent = "\u{1b}"}
        let field = input.map { value -> NSTextField in
            let text = NSTextField(frame:NSRect(x:0,y:0,width:300,height:24))
            text.stringValue = value
            alert.accessoryView = text
            alert.window.initialFirstResponder = text
            return text
        }
        alert.beginSheetModal(for:window) { response in
            finish(response == .alertFirstButtonReturn ? field?.stringValue ?? "" : nil)
        }
    }

    func webView(_ webView:WKWebView,runJavaScriptAlertPanelWithMessage message:String,initiatedByFrame frame:WKFrameInfo,
                 completionHandler:@escaping () -> Void) {
        dialog(message,frame:frame,canCancel:false) { _ in completionHandler() }
    }
    func webView(_ webView:WKWebView,runJavaScriptConfirmPanelWithMessage message:String,initiatedByFrame frame:WKFrameInfo,
                 completionHandler:@escaping (Bool) -> Void) {
        dialog(message,frame:frame,canCancel:true) {completionHandler($0 != nil)}
    }
    func webView(_ webView:WKWebView,runJavaScriptTextInputPanelWithPrompt prompt:String,defaultText:String?,
                 initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping (String?) -> Void) {
        dialog(prompt,frame:frame,canCancel:true,input:defaultText ?? "",finish:completionHandler)
    }
}
