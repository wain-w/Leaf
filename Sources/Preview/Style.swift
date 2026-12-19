import Foundation

func escape(_ s:String) -> String {
    s.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
}
let css = """
:root {color-scheme:light dark;--fg:#253334;--title:#122e2a;--green:#15735f;--line:#dfe7e5;--soft:#f3f7f6;--muted:#536961}
@media(prefers-color-scheme:dark){:root{--fg:#dadedd;--title:#f6f7f7;--green:#7ed6b4;--line:#3c4643;--soft:#282e2d;--muted:#b1c4be}}
body{margin:0;color:var(--fg);font:16.5px/1.88 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;overflow-wrap:anywhere}
article{max-width:735px;margin:auto;padding:40px clamp(24px,6vw,78px) 100px}
h1,h2,h3,h4,h5{line-height:1.38;color:var(--title);margin:1.55em 0 .65em;font-weight:660}
h1{font-size:2em;letter-spacing:-.02em}h2{font-size:1.38em;letter-spacing:.01em;border-bottom:1px solid var(--line);padding-bottom:.36em}h3{font-size:1.15em}
article>:first-child,article>section:first-child>h1:first-child{margin-top:0}p{margin:.9em 0}a{color:var(--green);text-underline-offset:3px}
blockquote{margin:1.3em 0;padding:3px 19px;border-left:3px solid var(--green);background:var(--soft);color:var(--muted);border-radius:0 7px 7px 0}
blockquote p{margin:.55em 0}img,video{max-width:100%;height:auto}hr{border:none;border-top:1px solid var(--line);margin:2em 0}
table{display:block;overflow:auto;border-collapse:collapse;font-size:.94em;margin:1.2em 0}
th,td{border-bottom:1px solid var(--line);padding:8px 18px;text-align:left}th{background:var(--soft);white-space:nowrap}td{min-width:2em;overflow-wrap:break-word}
@media(max-width:560px){th,td{padding:6px 10px}table{font-size:.9em}}
code,pre{font: .91em/1.7 ui-monospace,Menlo,monospace;background:var(--soft);border-radius:5px}
code{padding:.16em .32em;color:var(--green)}pre{overflow:auto;padding:16px 20px;border:1px solid var(--line);border-radius:10px}
pre code{padding:0;font:inherit;color:inherit}.plain{white-space:pre-wrap;tab-size:4}
pre.leaf-diagram[data-rendered=ok]{background:white;color:#152f27;text-align:center;white-space:normal;padding:18px 12px}
pre.leaf-diagram svg{max-width:100%;height:auto}pre.leaf-diagram[data-rendered=error] div{color:#b45309;font:14px -apple-system;margin-top:10px}
ul,ol{padding-left:1.6em}li{margin:.28em 0}li::marker{color:var(--green)}ul.task-list{list-style:none;padding-left:0}input[type=checkbox]{margin:0 .6em 0 .12em;accent-color:var(--green)}
"""
