import SwiftUI
import WebKit
import Combine

// Web content never shares the local preview's scheme handler or message bridges.
final class WebSession: NSObject, ObservableObject, WKNavigationDelegate {
    let id = UUID()
    let sourceID:UUID
    private let store = WKWebsiteDataStore.nonPersistent()
    private var instance:WKWebView?
    private var titleBinding:AnyCancellable?
    private var restorable = true
    private var scrollY:Double?
    private var checking = false
    private var sequence = 0
    @Published private(set) var sleeping = false
    var view:WKWebView {
        if let instance {return instance}
        return makeView()
    }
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
        super.init()
        load(url)
    }

    private func makeView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.userContentController.addUserScript(WKUserScript(source:
            "let leafEdited=false; addEventListener('input',()=>leafEdited=true,true);",
            injectionTime:.atDocumentStart,forMainFrameOnly:true,in:.defaultClient))
        let view = WKWebView(frame:.zero,configuration:config)
        instance = view
        view.navigationDelegate = self
        // The title may arrive after didFinish or change during in-page navigation.
        titleBinding = view.publisher(for:\.title).compactMap {$0}.removeDuplicates().sink { [weak self] in self?.title = $0 }
        view.allowsBackForwardNavigationGestures = true
        view.allowsLinkPreview = false
        return view
    }

    func close() {
        sequence += 1
        titleBinding = nil
        instance?.navigationDelegate = nil
        instance?.stopLoading()
    }

    func sleepIfSafe(stillInactive:@escaping ()->Bool) {
        guard let web = instance, !loading, !checking, restorable,
              !web.canGoBack, !web.canGoForward, let url = web.url, Self.allows(url) else {return}
        let version = sequence
        checking = true
        // Only restore simple GET pages. Never replay a form submission or
        // discard a frame whose inputs cannot be inspected from this origin.
        let check = """
        !leafEdited && !document.querySelector('input,textarea,select,form,[contenteditable],iframe,frame,audio,video,canvas')
            ? window.scrollY : null
        """
        web.evaluateJavaScript(check,in:nil,in:.defaultClient) { [weak self,weak web] result in
            guard let self else {return}
            self.checking = false
            guard case .success(let value) = result, let y = value as? Double,
                  self.sequence == version, let web, web === self.instance, web.url == url,
                  !web.isLoading, self.restorable, stillInactive() else {return}
            self.address = url
            self.scrollY = y
            self.close()
            self.instance = nil
            self.sleeping = true
        }
    }

    func resume() {
        sequence += 1
        guard sleeping else {return}
        sleeping = false
        load(address)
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
        if action.request.httpMethod != "GET" || action.navigationType == .formSubmitted {restorable = false}
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated {load(url)}
        } else {decisionHandler(.allow)}
    }
    func webView(_ web:WKWebView, didStartProvisionalNavigation navigation:WKNavigation!) {
        sequence += 1
        failure = nil
        loading = true
        if let url = web.url {address = url}
    }
    func webView(_ web:WKWebView, didCommit navigation:WKNavigation!) {
        if let url = web.url {address = url}
    }
    func webView(_ web:WKWebView, didFinish navigation:WKNavigation!) {
        loading = false
        if let y = scrollY {
            scrollY = nil
            web.callAsyncJavaScript("window.scrollTo(0,y)",arguments:["y":y],in:nil,in:.defaultClient,completionHandler:nil)
        }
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
