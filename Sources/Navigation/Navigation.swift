import SwiftUI
import WebKit

struct Heading: Identifiable {
    let id:Int
    let line:Int
    let level:Int
    let title:String
}

struct DocumentIndex {
    let starts:[Int]
    var headings:[Heading] = []
    var code = IndexSet()
    var fences = IndexSet()
    private static let block = try! NSRegularExpression(pattern:#"^ {0,3}(?:(#{1,6})(?:[ \t]+(.*)|$)|(~{3,}|`{3,})(.*)$|(=+|-+)[ \t]*$)"#)
    private static let html = try! NSRegularExpression(pattern:#"(?is)<!--.*?-->|<(script|style)\b[^>]*>.*?</\1\s*>|<h([1-6])\b[^>]*>(.*?)</h\2\s*>"#)
    init(_ string:String, _ kind:Kind) {
        let source = string as NSString
        var offsets = [0]
        for (i,c) in string.utf16.enumerated() where c == 10 { offsets.append(i+1) }
        starts = offsets
        if kind == .html {
            for m in Self.html.matches(in:string,range:NSRange(location:0,length:source.length)) where m.range(at:2).location != NSNotFound {
                let title = source.substring(with:m.range(at:3)).replacingOccurrences(of:"<[^>]*>",with:"",options:.regularExpression)
                    .replacingOccurrences(of:"&amp;",with:"&").replacingOccurrences(of:"&nbsp;",with:" ")
                    .trimmingCharacters(in:.whitespacesAndNewlines)
                headings.append(Heading(id:headings.count,line:line(at:m.range.location),level:Int(source.substring(with:m.range(at:2)))!,title:title))
            }
        }
        guard kind == .md else {return}
        var fence = "", previous = ""
        for i in starts.indices {
            let range = lineRange(i,length:source.length)
            let s = source.substring(with:range)
            defer {previous = s}
            let match = Self.block.firstMatch(in:s,range:NSRange(location:0,length:range.length))
            if let m = match, m.range(at:3).location != NSNotFound {
                let marker = (s as NSString).substring(with:m.range(at:3))
                if fence.isEmpty {
                    fence = marker
                    fences.insert(i)
                } else if marker.hasPrefix(fence), (s as NSString).substring(with:m.range(at:4)).trimmingCharacters(in:.whitespaces).isEmpty {
                    fence = ""
                    fences.insert(i)
                }
                code.insert(i)
                continue
            }
            if !fence.isEmpty {code.insert(i); continue}
            guard let m = match else {continue}
            if m.range(at:1).location != NSNotFound {
                let title = m.range(at:2).location == NSNotFound ? "" : (s as NSString).substring(with:m.range(at:2))
                add(title,level:m.range(at:1).length,line:i)
            } else if i > 0, !code.contains(i-1), headings.last?.line != i-1, !previous.trimmingCharacters(in:.whitespaces).isEmpty {
                add(previous,level:s.contains("=") ? 1 : 2,line:i-1)
            }
        }
    }
    private mutating func add(_ s:String,level:Int,line:Int) {
        let title = s.replacingOccurrences(of:#"\[([^\]]+)\]\([^)]+\)"#,with:"$1",options:.regularExpression)
            .replacingOccurrences(of:#"\s+#+\s*$|\*{1,3}|~~|`"#,with:"",options:.regularExpression).trimmingCharacters(in:.whitespaces)
        headings.append(Heading(id:headings.count,line:line,level:level,title:title))
    }
    func lineRange(_ i:Int,length:Int) -> NSRange {
        NSRange(location:starts[i],length:(i+1 < starts.count ? starts[i+1]-1 : length)-starts[i])
    }
    func line(at position:Int) -> Int {
        var low = 0, high = starts.count
        while high-low > 1 {
            let mid = (low+high)/2
            if starts[mid] > position {high = mid} else {low = mid}
        }
        return low
    }
}

// Each tab owns its own endpoints. Scroll notifications never cross document boundaries.
final class Navigation:ObservableObject {
    @Published var active = 0
    weak var editor:Editor.Handler?
    weak var preview:LocalPage?
    var anchor:String?
    var searchSelection:NSRange?
    var linked = false
    var resumeEditor:Heading?
    var resumePreview:Heading?
    func jump(_ heading:Heading) {
        active = heading.id
        editor?.jump(heading)
        preview?.jump(heading)
    }
    func highlight(_ line:Int, in note:Note) {
        let id = note.index.headings.last(where:{$0.line <= line})?.id ?? 0
        if id != active {active = id}
    }
}

// Only Leaf's isolated WebKit world receives this bridge, even on interactive HTML pages.
let scrollScript = #"""
const LeafScroll = (() => {
    let points = [], titles = [], headings = [], offsets = [], ignoreY = -1;
    const top = el => el.getBoundingClientRect().top + scrollY;
    const limit = () => Math.max(0,document.documentElement.scrollHeight - innerHeight);
    function build() {
        headings = Array.from(document.querySelectorAll('h1,h2,h3,h4,h5,h6'));
        // Measure once per layout, never once per heading on every scroll event.
        offsets = headings.map(top);
        let anchors = [];
        if (document.querySelector('article[data-leaf]')) {
            for (const el of document.querySelectorAll('article[data-leaf] > [data-pos], article[data-leaf] li > div[data-pos]')) {
                const match = el.dataset.pos.match(/@(\d+):/);
                if (match) anchors.push([Number(match[1])-1,top(el)-20]);
            }
        }
        if (!anchors.length) offsets.forEach((y,i) => {
            if (i < titles.length) anchors.push([titles[i],y-20]);
        });
        points = [[0,0]];
        for (const [line,y] of anchors) {
            const last = points[points.length-1];
            if (line > last[0] && y > last[1]) points.push([line,y]);
        }
        if (points.length>1 && lines>points.at(-1)[0])
            points.push([lines,document.documentElement.scrollHeight-20]);
    }
    function map(value,axis) {
        if (points.length < 2) return -1;
        let lo=0, hi=points.length-1;
        while (hi-lo>1) {
            const mid=(lo+hi)>>1;
            if (points[mid][axis]<value) lo=mid; else hi=mid;
        }
        const a=points[lo], b=points[hi];
        return a[1-axis]+(value-a[axis])*(b[1-axis]-a[1-axis])/Math.max(1,b[axis]-a[axis]);
    }
    function move(y, restoring=false) {
        window.scrollTo({top:Math.max(0,y),behavior:'instant'});
        ignoreY = window.scrollY;
        // Keep the original bookmark: page zoom can round a restored position down.
        if (!restoring) window.webkit.messageHandlers.position.postMessage([ignoreY]);
    }
    function follow(line,progress) {
        const y = map(line,0);
        move(y<0 || progress<=0 || progress>=0.9999 ? limit()*progress : y);
    }
    function active() {
        const limit = scrollY+28;
        return Math.max(0,offsets.findLastIndex(y=>y<=limit));
    }
    function report() {
        if (Math.abs(scrollY-ignoreY)<0.75) return;
        ignoreY = -1;
        const y=Math.max(0,scrollY);
        const progress = limit() ? Math.min(1,y/limit()) : 0;
        window.webkit.messageHandlers.position.postMessage([map(y,1),progress,active(),y]);
    }
    let lines=0;
    return {
        bookmark() {
            const heading = headings[active()];
            if (!heading || scrollY < 1 || top(heading) > scrollY + 28) return {};
            return {title:heading.textContent,delta:scrollY-top(heading)};
        },
        start(sourceLines,count,offset,mark) {
            titles=sourceLines; lines=count; build();
            if (mark?.title) {
                const matches = headings.filter(h=>h.textContent===mark.title);
                if (matches.length===1) offset = Math.max(0,top(matches[0])+mark.delta);
            }
            move(offset,true);
            if (offset>0) window.webkit.messageHandlers.position.postMessage([offset,active()]);
            addEventListener('scroll',()=>report(),{passive:true});
            new ResizeObserver(build).observe(document.body);
            addEventListener('resize',build);
        },
        update(sourceLines,count) {titles=sourceLines;lines=count;build()},
        jump(id,line) {
            build();
            const el=headings[id];
            move(el ? top(el)-20 : Math.max(0,map(line,0)));
        },
        follow, report
    };
})();
"""#

extension LocalPage:WKScriptMessageHandler {
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage) {
        guard note.navigation.preview === self, message.webView === web else {return}
        let source = message.frameInfo.request.url
        guard accepts(message.frameInfo) else {return}
        if message.name == "previewIssue", let form = message.body as? [String:Any],
           let id = form["frame"] as? String, let active = form["active"] as? Bool {
            if active {activeForms.insert(id)} else {activeForms.remove(id)}
            if let library = note.library {
                if activeForms.isEmpty {
                    library.liveForms.remove(note.id)
                    if library.current === note {library.refresh.formCleared(note)}
                    // Form state belongs to Library, not the note observed by Preview.
                    if note.mode != .edit,let web {render(web)}
                } else {library.liveForms.insert(note.id)}
            }
            return
        }
        if message.name == "previewIssue", let kind = message.body as? String {
            switch kind {
            case "click":
                if note.library?.current === note {
                    click = (source,message.frameInfo.isMainFrame,ProcessInfo.processInfo.systemUptime)
                }
            case "clickEnd":
                if click?.url == source && click?.main == message.frameInfo.isMainFrame {click = nil}
            case "resource": issue("部分资源无法加载")
            case "policy": issue("页面安全策略限制了资源")
            case "script": issue("页面脚本运行出错")
            default: break
            }
            return
        }
        if message.name == "documentLink", let raw = message.body as? String {
            click = nil
            followLink(raw,source:message.frameInfo.isMainFrame ? web?.url ?? source : source)
            return
        }
        guard message.frameInfo.isMainFrame, ready else {return}
        guard let values = message.body as? [Double],values.allSatisfy(\.isFinite) else {return}
        // Programmatic scrolling must update the bookmark without echoing into the editor.
        if values.count == 1 || values.count == 2 {
            note.readOffset = values[0]
            if values.count == 2 && !note.navigation.linked {note.navigation.active = Int(values[1])}
            return
        }
        guard values.count == 4 else {return}
        note.readOffset = values[3]
        let active = Int(values[2])
        if active != note.navigation.active {note.navigation.active = active}
        if note.navigation.linked {
            note.navigation.editor?.follow(line:values[0],progress:values[1])
        }
    }
    func run(_ command:String) {
        guard ready else {return}
        web?.evaluateJavaScript(command,in:nil,in:.defaultClient,completionHandler:nil)
    }
    func jump(_ heading:Heading) {
        if ready {run("LeafScroll.jump(\(heading.id),\(heading.line))")}
        else {pending = heading}
    }
    func follow(line:Double,progress:Double) {
        run("LeafScroll.follow(\(line),\(progress))")
    }
}
