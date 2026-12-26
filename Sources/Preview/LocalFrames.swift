import WebKit

extension LocalPage {
    // A page can add its own CSP on top of Leaf's. Translate an explicit file:
    // frame permission to the preview scheme without changing any other directive.
    private static let framePolicy = try! NSRegularExpression(
        pattern:#"(?i)(<meta\s+(?=[^>]*\bhttp-equiv\s*=\s*["']?content-security-policy\b)[^>]*?\bcontent\s*=\s*["'](?:[^>]*?;)?\s*(?:frame|child)-src(?:\s+[^;\s>]+)*?\s+)file:(?=[\s;"'])"#)
    static func previewHTML(_ source:String) -> String {
        guard source.range(of:"content-security-policy",options:.caseInsensitive) != nil else {return source}
        return framePolicy.stringByReplacingMatches(in:source,range:NSRange(location:0,length:source.utf16.count),withTemplate:"$1leaf-local:")
    }

    // Attaching a shadow root to an existing host creates no childList mutation.
    // Only signal the host from the page world. Keep path mapping in the isolated world.
    static let shadowRootScript = WKUserScript(source: """
        (() => {
            const attach = Element.prototype.attachShadow;
            Element.prototype.attachShadow = function attachShadow(options) {
                const root = attach.call(this, options);
                if (root.mode === 'open' && this.isConnected)
                    this.dispatchEvent(new Event('leaf-shadow-attached', {composed:true}));
                return root;
            };
        })();
        """, injectionTime:.atDocumentStart, forMainFrameOnly:false, in:.page)

    // WebKit cannot load file: from a custom origin. Keep the same iframe/window
    // for postMessage, and let the native scheme handler check the resolved file.
    var frameScript:WKUserScript {
        let root = note.url.deletingLastPathComponent().absoluteString
        let script = #"""
        (() => {
            const base = "\#(origin.absoluteString)";
            const folder = decodeURIComponent(new URL("\#(root)").pathname).normalize();
            const failure = base + '.leaf-frame-error';
            function map(frame) {
                const raw = frame.getAttribute('src')?.trim();
                if (!raw || frame.hasAttribute('srcdoc') || raw === 'about:blank' || raw === failure) return;
                let target = failure;
                try {
                    const url = new URL(raw, document.baseURI);
                    if (url.protocol === 'file:' && !url.host) {
                        const path = decodeURIComponent(url.pathname).normalize();
                        if (path.startsWith(folder) && /\.html?$/i.test(path)) {
                            const relative = path.slice(folder.length).split('/').map(encodeURIComponent).join('/');
                            target = base + relative + url.search + url.hash;
                        }
                    } else if (url.href.startsWith(base) && /\.html?$/i.test(url.pathname)) {
                        return;
                    }
                } catch {}
                frame.src = target;
            }
            // Mutations inside a shadow tree do not bubble to the document.
            const options = {subtree:true, childList:true, attributeFilter:['src','srcdoc']};
            function inspect(node) {
                if (node.localName === 'iframe') map(node);
                if (node.shadowRoot) {
                    observer.observe(node.shadowRoot,options);
                    node.shadowRoot.querySelectorAll('*').forEach(inspect);
                }
            }
            const observer = new MutationObserver(records => {
                const added = new Set();
                for (const record of records) {
                    if (record.type === 'attributes' && record.target.localName === 'iframe') map(record.target);
                    for (const node of record.addedNodes) if (node.nodeType === 1) added.add(node);
                }
                for (const node of added) {
                    if (!node.isConnected || added.has(node.parentNode)) continue;
                    inspect(node);
                    if (node.childElementCount) node.querySelectorAll('*').forEach(inspect);
                }
            });
            observer.observe(document,options);
            document.addEventListener('leaf-shadow-attached', event => {
                const root = event.composedPath()[0]?.shadowRoot;
                if (root) observer.observe(root,options);
            },true);
        })();
        """#
        return WKUserScript(source:script,injectionTime:.atDocumentStart,forMainFrameOnly:false,in:.defaultClient)
    }
}
