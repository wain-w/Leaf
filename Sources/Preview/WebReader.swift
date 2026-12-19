import SwiftUI
import WebKit

extension Library {
    func openWebLink(_ url:URL, from note:Note) {
        guard current === note, note.kind == .html, browser == nil, WebSession.allows(url) else {return}
        browser = WebSession(url)
    }
}

// Web content never shares the local preview's scheme handler or message bridges.
final class WebSession: NSObject, ObservableObject, WKNavigationDelegate {
    let view:WKWebView
    @Published var address:URL
    @Published var failure:String?
    @Published var loading = true

    static func allows(_ url:URL) -> Bool {
        ["http","https"].contains(url.scheme?.lowercased() ?? "") &&
            url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    init(_ url:URL) {
        address = url
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        view = WKWebView(frame:.zero,configuration:config)
        super.init()
        view.navigationDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.allowsLinkPreview = false
        load(url)
    }

    func load(_ url:URL) {
        guard Self.allows(url) else {return}
        address = url
        failure = nil
        view.load(URLRequest(url:url))
    }

    func webView(_ web:WKWebView, decidePolicyFor action:WKNavigationAction,
                 decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        guard let url = action.request.url, Self.allows(url) else {decisionHandler(.cancel); return}
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated {load(url)}
        } else {decisionHandler(.allow)}
    }
    func webView(_ web:WKWebView, didStartProvisionalNavigation navigation:WKNavigation!) {
        failure = nil
        loading = true
        if let url = web.url {address = url}
    }
    func webView(_ web:WKWebView, didCommit navigation:WKNavigation!) {
        if let url = web.url {address = url}
    }
    func webView(_ web:WKWebView, didFinish navigation:WKNavigation!) {
        loading = false
    }
    func webView(_ web:WKWebView, didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        if (error as? URLError)?.code == .cancelled {return}
        failure = error.localizedDescription
        loading = false
    }
    func webView(_ web:WKWebView, didFail navigation:WKNavigation!,withError error:Error) {
        webView(web,didFailProvisionalNavigation:navigation,withError:error)
    }
}

private struct WebContent:NSViewRepresentable {
    let view:WKWebView
    func makeNSView(context:Context) -> WKWebView {view}
    func updateNSView(_ view:WKWebView,context:Context) {}
    static func dismantleNSView(_ view:WKWebView,coordinator:()) {
        view.navigationDelegate = nil
        view.stopLoading()
    }
}

struct WebReader:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var session:WebSession
    let close:()->Void
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Button(action:close) {Label("返回文档",systemImage:"chevron.backward")}
                    .keyboardShortcut(.cancelAction)
                Divider().frame(height:16)
                Tool(icon:"arrow.left",label:"后退"){session.view.goBack()}.disabled(!session.view.canGoBack)
                Tool(icon:"arrow.right",label:"前进"){session.view.goForward()}.disabled(!session.view.canGoForward)
                if session.loading {ProgressView().controlSize(.small)}
                Image(systemName:"globe").foregroundStyle(.secondary)
                Text(session.address.host ?? "").lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(session.address.absoluteString)
                Spacer()
                Tool(icon:"arrow.clockwise",label:"刷新"){session.load(session.address)}
                Tool(icon:"xmark",label:"关闭网页  ⌘W",action:close)
            }.padding(.horizontal,14).frame(height:48).background(colors.chrome)
            Divider()
            WebContent(view:session.view).frame(maxWidth:.infinity,maxHeight:.infinity)
                .overlay {
                    if let message = session.failure {
                        VStack(spacing:12) {
                            Text("无法打开网页").font(.headline)
                            Text(message).foregroundStyle(.secondary)
                            Button("重试"){session.load(session.address)}
                        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(colors.page)
                    }
                }
        }.background(colors.page)
    }
}
