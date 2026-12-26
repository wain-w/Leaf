import Foundation

enum CodePreview {
    // Token decoration never changes the editor buffer. Limit WebKit node count
    // for generated sources, minified files and logs.
    static let style = """
    .source{font:14px/1.7 ui-monospace,Menlo,monospace;white-space:pre-wrap;counter-reset:line}
    .source .row{display:block;min-height:1.7em;padding-left:5em;position:relative}
    .source .row:before{position:absolute;left:0;width:3.7em;text-align:right;color:var(--muted);opacity:.7;counter-increment:line;content:counter(line);user-select:none}
    .source b{color:var(--green)}.source i{color:var(--muted)}.source span{color:var(--title)}
    .source details{padding-left:1.4em}.source summary{margin-left:-1.4em;cursor:pointer;color:var(--green)}
    .source details:not([open])>summary:after{content:" …"}
    """
    private static let tokens = try! NSRegularExpression(pattern:#""(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|//.*|#.*|-- .*|\b(?:let|var|const|if|else|case|switch|return|func|function|def|class|import|from|public|private|static|void|for|while|in|try|except|throw|new|true|false|null|select|where|join|order|group|by|and|or|insert|update|delete|\d+)\b"#,options:.caseInsensitive)
    private static let json = try! NSRegularExpression(pattern:#""(?:[^"\\]|\\.)*"|[{}\[\],:]|[^\s{}\[\],:"]+"#)
    static func html(_ text:String,ext:String)->String? {
        guard text.utf8.count <= 512*1024 else {return nil}
        if ext == "json",let tree = tree(text) {return tree}
        let lines = text.components(separatedBy:"\n")
        guard lines.count <= 10000 else {return nil}
        var body = "<div class='source'>",budget = 20000
        for line in lines {
            guard line.utf8.count < 16384 else {return nil}
            body += "<div class='row'>"
            let s = line as NSString
            var start = 0
            for match in tokens.matches(in:line,range:NSRange(location:0,length:s.length)) {
                budget -= 1
                guard budget >= 0 else {return nil}
                let lexeme = s.substring(with:match.range)
                let tag = lexeme.hasPrefix("/") || lexeme.hasPrefix("#") || lexeme.hasPrefix("--") ? "i" :
                    (lexeme.first == "\"" || lexeme.first == "'" ? "span":"b")
                body += escape(s.substring(with:NSRange(location:start,length:match.range.location-start)))
                body += "<\(tag)>\(escape(lexeme))</\(tag)>"
                start = NSMaxRange(match.range)
            }
            body += escape(s.substring(from:start)) + "</div>"
        }
        return body + "</div>"
    }

    // Use the original tokens so big integers, duplicate keys and field order
    // survive even though Foundation is used to validate the syntax.
    private static func tree(_ text:String)->String? {
        guard text.utf8.count <= 128*1024,(try? JSONSerialization.jsonObject(with:Data(text.utf8))) != nil else {return nil}
        let s = text as NSString
        var body = "<div class='source'>",line = "",depth = 0
        let parts = json.matches(in:text,range:NSRange(location:0,length:s.length))
        guard parts.count <= 24000 else {return nil}
        for part in parts {
            let lexeme = s.substring(with:part.range)
            switch lexeme {
            case "{","[":
                depth += 1
                guard depth <= 64 else {return nil}
                body += "<details open><summary>\(line)\(lexeme)</summary>"
                line = ""
            case "]","}":
                if !line.isEmpty {body += "<div>\(line)</div>"}
                depth -= 1
                body += "</details>"
                line = lexeme
            case ",":
                body += "<div>\(line),</div>"
                line = ""
            case ":":line = "<b>\(line)</b>: "
            default:line += escape(lexeme)
            }
        }
        return body + line + "</div>"
    }
}
