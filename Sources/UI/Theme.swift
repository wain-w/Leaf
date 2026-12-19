import SwiftUI

enum LeafTheme:String, CaseIterable {
    case system, green, paper, blue, ink
    var name:String {
        switch self {
        case .system: return "跟随系统"
        case .green: return "新叶"
        case .paper: return "暖纸"
        case .blue: return "夜航"
        case .ink: return "石墨"
        }
    }
    func palette(_ scheme:ColorScheme) -> Palette {
        switch self {
        case .system: return scheme == .dark ? .ink : .green
        case .green: return .green
        case .paper: return .paper
        case .blue: return .blue
        case .ink: return .ink
        }
    }
}

struct Palette: Equatable {
    let dark:Bool
    let background:Int, sidebar:Int, bar:Int, text:Int, title:Int, accent:Int, line:Int, soft:Int, muted:Int
    static let green = Palette(dark:false,background:0xffffff,sidebar:0xf4f7f5,bar:0xf9fbfa,text:0x30433d,title:0x182e28,accent:0x106d53,line:0xdfe6e1,soft:0xf2f8f4,muted:0x61716b)
    static let paper = Palette(dark:false,background:0xfdf6e6,sidebar:0xf3ead7,bar:0xfaf1de,text:0x503e2e,title:0x472f20,accent:0x96461e,line:0xe5d7be,soft:0xf8ecd7,muted:0x75624e)
    static let blue = Palette(dark:true,background:0x162132,sidebar:0x111a29,bar:0x192638,text:0xd4dfef,title:0xebf3ff,accent:0x93bffd,line:0x304055,soft:0x1e2e44,muted:0xa2b4cc)
    static let ink = Palette(dark:true,background:0x202323,sidebar:0x191c1c,bar:0x242828,text:0xd9dfdc,title:0xf0f3f2,accent:0x89d9b9,line:0x393f3d,soft:0x29332f,muted:0xa4b2ac)

    func color(_ rgb:Int) -> NSColor {
        NSColor(srgbRed:CGFloat(rgb >> 16)/255,green:CGFloat(rgb >> 8 & 255)/255,blue:CGFloat(rgb & 255)/255,alpha:1)
    }
    var tint:Color {Color(nsColor:color(accent))}
    var page:Color {Color(nsColor:color(background))}
    var side:Color {Color(nsColor:color(sidebar))}
    var chrome:Color {Color(nsColor:color(bar))}
    var foreground:Color {Color(nsColor:color(text))}
    var cssRules:String {
        func hex(_ n:Int) -> String {String(format:"#%06x",n)}
        // Adapt neutral Mermaid SVGs in place, keeping diagram layout and scroll anchors.
        return """
        :root {color-scheme:\(dark ? "dark":"light");background:\(hex(background));
          --fg:\(hex(text));--title:\(hex(title));--green:\(hex(accent));--line:\(hex(line));
          --soft:\(hex(soft));--muted:\(hex(muted))}
        pre.leaf-diagram[data-rendered=ok]{background:var(--soft);color:var(--fg)}
        pre.leaf-diagram svg{filter:\(dark ? "invert(1) hue-rotate(180deg)":"none");mix-blend-mode:\(dark ? "screen":"multiply")}
        """
    }
}

private struct PaletteKey:EnvironmentKey {
    static let defaultValue = Palette.green
}
extension EnvironmentValues {
    var leafPalette:Palette {
        get {self[PaletteKey.self]}
        set {self[PaletteKey.self] = newValue}
    }
}

struct ThemePanel:View {
    @ObservedObject var lib:Library
    @Environment(\.leafPalette) private var colors
    private func check(_ theme:LeafTheme) -> some View {
        Image(systemName:"checkmark.circle.fill").foregroundStyle(colors.tint)
            .opacity(lib.theme == theme ? 1:0).accessibilityHidden(true)
    }
    private func card(_ theme:LeafTheme) -> some View {
        let p = theme.palette(.light)
        let selected = lib.theme == theme
        return Button {lib.theme = theme} label:{
            VStack(spacing:6) {
                ZStack(alignment:.topLeading) {
                    p.page
                    Canvas {context,size in
                        let w = size.width, h = size.height
                        context.fill(Path(ellipseIn:CGRect(x:w*0.69,y:h*0.33,width:13,height:13)),
                                     with:.color(p.dark ? Color.white.opacity(0.85):Color.orange.opacity(0.65)))
                        for i in 0..<3 {
                            let y = h * (0.55 + CGFloat(i)*0.14)
                            var ridge = Path()
                            ridge.move(to:CGPoint(x:0,y:h))
                            ridge.addLine(to:CGPoint(x:0,y:y))
                            ridge.addCurve(to:CGPoint(x:w,y:y-7),control1:CGPoint(x:w*0.34,y:y+(i == 1 ? -21:22)),
                                           control2:CGPoint(x:w*0.65,y:y+(i == 1 ? 29:-14)))
                            ridge.addLine(to:CGPoint(x:w,y:h))
                            ridge.closeSubpath()
                            context.fill(ridge,with:.color(p.tint.opacity(0.23+Double(i)*0.13)))
                        }
                    }
                    Text("Aa").font(.system(size:27,weight:.medium,design:.serif)).foregroundStyle(p.foreground)
                        .padding(.leading,12).padding(.top,5)
                }.frame(height:74).clipShape(RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(selected ? colors.tint : Color.secondary.opacity(0.22),lineWidth:selected ? 2:1))
                HStack {Text(theme.name);Spacer();check(theme)}.padding(.horizontal,3)
            }.contentShape(Rectangle())
        }.accessibilityLabel(theme.name).accessibilityAddTraits(selected ? .isSelected:[])
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("主题").font(.headline)
                Spacer()
                Button {lib.showThemes = false} label:{Image(systemName:"xmark").frame(width:20,height:20)}.accessibilityLabel("关闭主题")
            }
            Button {lib.theme = .system} label:{
                HStack(spacing:10) {
                    Image(systemName:"circle.lefthalf.filled").font(.title2).foregroundStyle(colors.tint)
                    VStack(alignment:.leading,spacing:3) {
                        Text("跟随系统").fontWeight(.medium)
                        Text("浅色用新叶，深色用石墨").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    check(.system)
                }.padding(10).background(colors.page,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(lib.theme == .system ? colors.tint:.clear,lineWidth:1.5))
            }.accessibilityAddTraits(lib.theme == .system ? .isSelected:[])
            Text("浅色").font(.caption).foregroundStyle(.secondary)
            HStack(spacing:14) {card(.green);card(.paper)}
            Text("深色").font(.caption).foregroundStyle(.secondary)
            HStack(spacing:14) {card(.blue);card(.ink)}
            Divider()
            Text("HTML 预览保留网页原有样式。").font(.caption).foregroundStyle(.secondary)
        }.buttonStyle(.plain).padding(18).frame(width:302).foregroundStyle(colors.foreground).background(colors.chrome)
    }
}
