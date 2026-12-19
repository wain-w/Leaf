import SwiftUI
import WebKit
import Combine

// Web content never shares the local preview's scheme handler or message bridges.
final class WebSession: NSObject, ObservableObject, WKNavigationDelegate {
    let id = UUID()
    let sourceID:UUID
    let view:WKWebView
    @Published var title = ""
    @Published var address:URL
    @Published var failure:String?
    @Published var loading = true

    static func allows(_ url:URL) -> Bool {
        ["http","https"].contains(url.scheme?.lowercased() ?? "") &&
            url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    init(_ url:URL,sourceID:UUID) {
        self.sourceID = sourceID
        address = url
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        view = WKWebView(frame:.zero,configuration:config)
        super.init()
        view.navigationDelegate = self
        // The title may arrive after didFinish or change during in-page navigation.
        view.publisher(for:\.title).replaceNil(with:"").removeDuplicates().assign(to:&$title)
        view.allowsBackForwardNavigationGestures = true
        view.allowsLinkPreview = false
        load(url)
    }

    func close() {
        view.navigationDelegate = nil
        view.stopLoading()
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
}

struct WebControls:View {
    @ObservedObject var session:WebSession
    var body:some View {
        Tool(icon:"arrow.left",label:"后退"){session.view.goBack()}.disabled(!session.view.canGoBack)
        Tool(icon:"arrow.right",label:"前进"){session.view.goForward()}.disabled(!session.view.canGoForward)
        if session.loading {ProgressView().controlSize(.small)}
        Text(session.address.host ?? "").lineLimit(1).truncationMode(.middle)
            .textSelection(.enabled).help(session.address.absoluteString)
        Tool(icon:"arrow.clockwise",label:"刷新网页"){session.load(session.address)}
    }
}

struct WebReader:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var session:WebSession
    var body:some View {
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
    }
}
