import QuickLookUI
import UniformTypeIdentifiers

// Parse in the extension sandbox without scripts, network requests or subprocesses.
func quickPage(_ source:String) -> String {
    var html = "<!doctype html><meta charset=utf-8><style>\(css)</style><article>"
    guard let text = try? AttributedString(markdown:source) else {
        return html + "<pre>\(escape(source))</pre></article>"
    }
    var stack:[(id:Int,tag:String)] = []
    for run in text.runs {
        let components = Array((run.presentationIntent?.components ?? []).reversed())
        let common = zip(stack,components).prefix { $0.id == $1.identity }.count
        while stack.count > common {html += "</\(stack.removeLast().tag)>"}
        for item in components.dropFirst(common) {
            let tag:String
            switch item.kind {
            case .header(let level):tag = "h\(level)"
            case .orderedList:tag = "ol"
            case .unorderedList:tag = "ul"
            case .listItem:tag = "li"
            case .blockQuote:tag = "blockquote"
            case .codeBlock:tag = "pre"
            case .table:tag = "table"
            case .tableRow,.tableHeaderRow:tag = "tr"
            case .tableCell:
                tag = components.contains(where:{$0.kind == .tableHeaderRow}) ? "th" : "td"
            default:tag = "p"
            }
            stack.append((item.identity,tag))
            html += "<\(tag)>"
        }
        var span = escape(String(text[run.range].characters))
        if let intent = run.inlinePresentationIntent {
            if intent.contains(.stronglyEmphasized) { span = "<strong>"+span+"</strong>" }
            if intent.contains(.emphasized) { span = "<em>"+span+"</em>" }
            if intent.contains(.code) { span = "<code>"+span+"</code>" }
            if intent.contains(.strikethrough) { span = "<del>"+span+"</del>" }
            if intent.contains(.lineBreak) { span = "<br>" }
        }
        html += span
    }
    while !stack.isEmpty {html += "</\(stack.removeLast().tag)>"}
    return html + "</article>"
}

final class Provider:QLPreviewProvider,QLPreviewingController {
    func providePreview(for request:QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        return QLPreviewReply(dataOfContentType:.html,contentSize:CGSize(width:820,height:750)) { reply in
            reply.stringEncoding = .utf8
            let source = try String(contentsOf:url,encoding:.utf8)
            return Data(quickPage(source).utf8)
        }
    }
}
