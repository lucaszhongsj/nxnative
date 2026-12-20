// SPDX-License-Identifier: GPL-3.0-or-later
// Apple renderer for Eden Duo's original, data-driven ACNH companion interface.
// The manifest is vendored with its provenance; images and fonts come from the user's RomFS.
import SwiftUI
import Combine
import QuartzCore

indirect enum EdenExpression {
    case number(Double), key(String), unary(String, EdenExpression)
    case binary(String, EdenExpression, EdenExpression), choose(EdenExpression, EdenExpression, EdenExpression)
    case call(String, [EdenExpression])
    func evaluate(_ get: (String) -> Double) -> Double {
        switch self {
        case .number(let n): return n
        case .key(let k): return get(k)
        case .unary(let op, let a): let x=a.evaluate(get);return op=="!" ? (x==0 ? 1:0) : op=="-" ? -x:x
        case .choose(let c,let a,let b):return (c.evaluate(get) != 0 ? a:b).evaluate(get)
        case .binary(let op,let a,let b):
            let x=a.evaluate(get)
            if op=="&&" && x==0{return 0};if op=="||" && x != 0{return 1}
            let y=b.evaluate(get)
            switch op {
            case "+":return x+y;case "-":return x-y;case "*":return x*y
            case "/":return y==0 ? 0:x/y;case "%":return y==0 ? 0:x.truncatingRemainder(dividingBy:y)
            case "==":return x==y ? 1:0;case "!=":return x != y ? 1:0
            case "<":return x<y ? 1:0;case ">":return x>y ? 1:0;case "<=":return x<=y ? 1:0;case ">=":return x>=y ? 1:0
            case "&&":return y != 0 ? 1:0;case "||":return y != 0 ? 1:0;default:return 0
            }
        case .call(let name,let args):
            let a=args.map{$0.evaluate(get)}
            switch name {case "min":return a.min() ?? 0;case "max":return a.max() ?? 0;case "abs":return abs(a.first ?? 0)
            case "floor":return floor(a.first ?? 0);case "round":return (a.first ?? 0).rounded()
            case "clamp":return a.count==3 ? min(max(a[0],a[1]),a[2]):0;default:return 0}
        }
    }
    static func parse(_ text: String) -> EdenExpression { var p=EdenParser(text);return p.expression() }
}
private struct EdenParser {
    var tokens:[String]=[],index=0
    init(_ source:String) {
        let a=Array(source);var i=0
        while i<a.count {
            let c=a[i];if c.isWhitespace{i+=1;continue}
            if c=="'" || c=="\"" {let q=c;i+=1;let start=i;while i<a.count && a[i] != q{i+=1};tokens.append("'"+String(a[start..<i]));if i<a.count{i+=1};continue}
            if c.isNumber || (c=="." && i+1<a.count && a[i+1].isNumber) {
                let start=i;i+=1;while i<a.count && (a[i].isNumber || a[i]=="."){i+=1};tokens.append(String(a[start..<i]));continue
            }
            if c.isLetter || c=="_" || c=="@" {
                let start=i;i+=1;while i<a.count && (a[i].isLetter || a[i].isNumber || a[i]=="_" || a[i]=="."){i+=1};tokens.append(String(a[start..<i]));continue
            }
            if i+1<a.count {let op=String(a[i...i+1]);if ["&&","||","==","!=","<=",">="].contains(op){tokens.append(op);i+=2;continue}}
            tokens.append(String(c));i+=1
        }
    }
    var peek:String {index<tokens.count ? tokens[index]:""}
    mutating func take()->String {let t=peek;if index<tokens.count{index+=1};return t}
    func priority(_ op:String)->Int {switch op {case "||":return 1;case "&&":return 2;case "==","!=":return 3;case "<",">","<=",">=":return 4;case "+","-":return 5;case "*","/","%":return 6;default:return -1}}
    mutating func expression(_ minimum:Int=0)->EdenExpression {
        let t=take();var a:EdenExpression
        if ["!","-","+"].contains(t){a = .unary(t,expression(7))}
        else if t=="(" {a=expression();if peek==")"{_ = take()}}
        else if let n=Double(t){a = .number(n)}
        else if peek=="(" { _ = take();var args:[EdenExpression]=[];while !peek.isEmpty && peek != ")" {args.append(expression());if peek != ","{break};_ = take()};if peek==")"{_ = take()};a = .call(t,args)}
        else {a = .key(t.hasPrefix("'") ? String(t.dropFirst()):t)}
        while !peek.isEmpty && priority(peek)>=minimum {let op=take(),p=priority(op);a = .binary(op,a,expression(p+1))}
        if minimum==0 && peek=="?" {_ = take();let yes=expression();if peek==":"{_ = take()};a = .choose(a,yes,expression())}
        return a
    }
}
struct EdenWidgetTemplate {
    let index:Int, limit:Int, repeatBinding:String?, instances:[[String:Any]]
    init(_ index:Int,_ raw:[String:Any]) {
        self.index=index
        limit=min(200,max(1,(raw["repeat"] as? NSNumber)?.intValue ?? 1))
        repeatBinding=raw["repeat_bind"] as? String
        instances=(0..<limit).map{EdenFrame.expand(raw,$0) as! [String:Any]}
    }
}
private let edenDockArtworkPrefix="module:acnh/ui/dock?"

final class EdenManifest {
    static let shared=EdenManifest()
    let root:[String:Any]
    let canvasWidth:Double, canvasHeight:Double
    let wideCanvas:(w:Double,h:Double)?
    let pages:[String:[String:Any]]
    let derived:[String:[String:Any]]
    let expressions:[String:EdenExpression]
    let widgets:[String:[EdenWidgetTemplate]]
    let dockWidgets:[String:ClosedRange<Int>]
    let actions:[String:[String:Any]]
    let pageBinds:[[String:Any]]
    let enforce:[[String:Any]]
    let enforceGate:[String:Any]?
    let haptics:[String:Any]
    init() {
        // The companion's files ship in the game's framework (build_ipa.sh writes Gen/dm into it); a build without one keeps them in the app bundle.
        var bytes:Data?, source="not found"
        for b in [Bundle(for:EdenManifest.self),Bundle.main] {
            guard let u=b.url(forResource:"companion-ui",withExtension:"json",subdirectory:"dm"),let d=try? Data(contentsOf:u) else { continue }
            bytes=d; source=u.path; break
        }
        root=(bytes.flatMap{try? JSONSerialization.jsonObject(with:$0)} as? [String:Any]) ?? [:]
        let cw=(root["canvas_w"] as? NSNumber)?.doubleValue ?? 1240, ch=(root["canvas_h"] as? NSNumber)?.doubleValue ?? 1080
        canvasWidth=cw>0 ? cw : 1240; canvasHeight=ch>0 ? ch : 1080
        if let wide=root["canvas_wide"] as? [String:Any], let ww=(wide["w"] as? NSNumber)?.doubleValue,
           let wh=(wide["h"] as? NSNumber)?.doubleValue, ww>0, wh>0 { wideCanvas=(ww,wh) } else { wideCanvas=nil }
        pages=Dictionary(uniqueKeysWithValues:((root["pages"] as? [[String:Any]]) ?? []).compactMap{d in (d["id"] as? String).map{($0,d)}})
        // One line: which bundle the interface came from, so an empty panel names its cause in the log
        let where_ = bytes == nil ? "not found" : "\(bytes!.count) bytes from \(source)"
        FileHandle.standardError.write(Data("companion: interface \(where_), \(pages.count) pages\n".utf8))
        // The dock and its tabs are authored together. Some DIY detail widgets
        // also have large y coordinates and must never enter this layer.
        let dockWidgets=pages.compactMapValues { page -> ClosedRange<Int>? in
            let items=(page["widgets"] as? [[String:Any]]) ?? []
            guard let first=items.firstIndex(where:{($0["src"] as? String)?.hasPrefix(edenDockArtworkPrefix)==true}),
                  let last=items.lastIndex(where:{($0["on_tap"] as? String)?.hasPrefix("tab.")==true}),
                  first<=last else { return nil }
            return first...last
        }
        // Only immutable manifest templates are expanded here. Live visibility,
        // geometry, counts and input authorization are still evaluated per frame.
        self.dockWidgets=dockWidgets
        widgets=pages.mapValues { page in
            let pageID=page["id"] as? String ?? ""
            let dock=dockWidgets[pageID]
            return ((page["widgets"] as? [[String:Any]]) ?? []).enumerated().compactMap { index,raw in
                let rect=EdenFrame.rectangle(raw["rect"])
                // Upstream's one-pixel waiting art prewarm is intentionally omitted.
                guard rect.width != 1 || rect.height != 1 else { return nil }
                var widget=raw
                if dock?.contains(index)==true {
                    // Use the authored shadow tint instead of painting a second icon.
                    if let source=raw["src"] as? String,source.hasPrefix("module:acnh/ui/tabicon/"),
                       raw["color"] as? String == "#4004554F" {
                        widget["src"]=source+(source.contains("?") ? "&" : "?")+"sc=04554f40"
                    }
                    // The selected tab keeps the authored colour and marks itself by weight alone.
                    if raw["type"] as? String == "label",raw["color"] as? String == "#FFFFF1C3" {
                        widget["text_weight"]="bold"
                    }
                }
                return EdenWidgetTemplate(index,widget)
            }
        }
        actions=(root["actions"] as? [String:[String:Any]]) ?? [:]
        pageBinds=(root["page_binds"] as? [[String:Any]]) ?? []
        enforce=(root["enforce"] as? [[String:Any]]) ?? []
        enforceGate=root["enforce_gate"] as? [String:Any]
        haptics=(root["haptics"] as? [String:Any]) ?? [:]
        let entries=(root["derived"] as? [[String:Any]]) ?? []
        derived=Dictionary(uniqueKeysWithValues:entries.compactMap{d in (d["name"] as? String).map{($0,d)}})
        expressions=Dictionary(uniqueKeysWithValues:entries.compactMap{d in guard let n=d["name"] as? String,let e=d["expr"] as? String else{return nil};return(n,EdenExpression.parse(e))})
    }
    // The wide alternate canvas (`canvas_wide`) is chosen by the pane's aspect, not its point size:
    // see dm_companion_canvas_pick. A manifest without a usable wider alternate keeps the default canvas.
    func canvas(for size:CGSize)->(width:Double,height:Double,alternate:Bool) {
        guard let wide=wideCanvas else{return(canvasWidth,canvasHeight,false)}
        var width=canvasWidth
        let alternate=dm_companion_canvas_pick(Double(size.width),Double(size.height),canvasWidth,canvasHeight,wide.w,wide.h,&width)
        return alternate != 0 ? (width,wide.h,true) : (canvasWidth,canvasHeight,false)
    }
}
final class EdenBindings {
    let values:[String:Any], manifest:EdenManifest
    var local:[String:Double],cache:[String:Double]=[:],visiting=Set<String>()
    init(_ values:[String:Any],_ local:[String:Double],_ manifest:EdenManifest) {self.values=values;self.local=local;self.manifest=manifest}
    func value(_ any:Any?) -> Double {if let n=any as? NSNumber{return n.doubleValue};if let s=any as? String{return Double(s) ?? number(s)};return 0}
    func number(_ key:String)->Double {
        if key.hasPrefix("!"){return number(String(key.dropFirst()))==0 ? 1:0}
        if let v=local[key]{return v};if let v=cache[key]{return v}
        if let v=values[key] as? NSNumber{return v.doubleValue}
        guard let d=manifest.derived[key],!visiting.contains(key) else {return key.hasPrefix("@sel:") || key.hasPrefix("@map_sel:") ? -1:0}
        visiting.insert(key);defer{visiting.remove(key)};var n=0.0
        if let e=manifest.expressions[key]{n=e.evaluate(number)}
        else if let a=d["all_nonzero"] as? [String]{n=a.allSatisfy{number($0) != 0} ? 1:0}
        else if let a=d["any_nonzero"] as? [String]{n=a.contains{number($0) != 0} ? 1:0}
        else if let op=d["cmp"] as? String {
            let a=value(d["a"]),b=value(d["b"])
            switch op {case "eq":n=a==b ? 1:0;case "ne":n=a != b ? 1:0;case "lt":n=a<b ? 1:0;case "le":n=a<=b ? 1:0;case "gt":n=a>b ? 1:0;case "ge":n=a>=b ? 1:0;default:break}
        } else if let k=d["select"] as? String {n=value(d[number(k) != 0 ? "then":"else"])}
        else if let terms=d["terms"] as? [Any] {n=value(d["add"]);for term in terms {if let t=term as? [Any],t.count==2 {n+=value(t[0])*value(t[1])}else{n+=value(term)}};if d["floor"] as? Bool==true{n=floor(n)};if d["round"] as? Bool==true{n=n.rounded()}}
        if !n.isFinite{n=0};cache[key]=n;return n
    }
    func text(_ key:String)->String {values[key] as? String ?? ""}
    func shown(_ d:[String:Any])->Bool {
        if let a=d["anim"] as? [String:Any],let k=a["bind"] as? String,number(k)==0{return false}
        if let k=d["need_bind"] as? String,number(k)==0{return false}
        if let k=d["hide_bind"] as? String {
            let n=number(k)
            if let eq=d["hide_eq"],n==value(eq){return false}
            if let lo=d["keep_min"],n<value(lo){return false};if let hi=d["keep_max"],n>value(hi){return false}
        }
        return true
    }
}
struct EdenNode:Identifiable {
    let id:Int, data:[String:Any], rect:CGRect, clip:CGRect?
    var kind:String {data["type"] as? String ?? "rect"}
    var action:String {data["on_tap"] as? String ?? ""}
    var payload:Int {Int((data["payload"] as? String).flatMap(Double.init) ?? (data["payload"] as? NSNumber)?.doubleValue ?? 0)}
    var draggable:Bool {data["draggable"] as? Bool==true}
    var isDockArtwork:Bool {kind=="image" && (data["src"] as? String)?.hasPrefix(edenDockArtworkPrefix)==true}
    var coversBody:Bool {
        kind=="rect" && data["input_block"] as? Bool==true && clip==nil &&
            rect.minX==0 && rect.minY==0 && rect.width>=1240 && rect.height>=960 && rect.height<=968
    }
    func contains(_ p:CGPoint)->Bool {rect.contains(p) && (clip?.contains(p) ?? true)}
}
struct EdenFrame {
    let bindings:EdenBindings,page:String,nodes:[EdenNode],scrolls:[[String:Any]]
    let wallpaperNode:EdenNode?
    let canvasWidth: Double, canvasHeight: Double
    let alternate: Bool
    static func substitution(_ s:String,_ i:Int)->String {
        var r=s.replacingOccurrences(of:"{i}",with:String(i))
        while let a=r.range(of:"{i+"),let z=r[a.upperBound...].firstIndex(of:"}"),let n=Int(r[a.upperBound..<z]) {r.replaceSubrange(a.lowerBound...z,with:String(i+n))}
        return r
    }
    static func expand(_ value:Any,_ i:Int)->Any {
        if let s=value as? String{return substitution(s,i)}
        if let a=value as? [Any]{return a.map{expand($0,i)}}
        if let d=value as? [String:Any]{return d.mapValues{expand($0,i)}};return value
    }
    static func rectangle(_ any:Any?)->CGRect {guard let a=any as? [NSNumber],a.count==4 else{return .zero};return CGRect(x:a[0].doubleValue,y:a[1].doubleValue,width:a[2].doubleValue,height:a[3].doubleValue)}
    @MainActor init(model:CompanionModel,manifest:EdenManifest,local:[String:Double],canvasWidth:Double=1240,canvasHeight:Double=1080,alternate:Bool=false) {
        var bindingsLocal=local;bindingsLocal["ui.page"]=Double(model.page.rawValue)
        let b=EdenBindings(model.values,bindingsLocal.merging(["module_ready":Double(model.number("module_ready")),"acnh.font":1]){a,_ in a},manifest);bindings=b
        // The manifest's page_binds decide the page (CompanionModel.applyPageBinds keeps model.pageId on them);
        // the special pages (waiting, version, error, title) are the binds' own targets, not local overrides.
        page = model.pageId
        let p=manifest.pages[page] ?? [:]
        self.canvasWidth=canvasWidth; self.canvasHeight=canvasHeight; self.alternate=alternate
        let authoredScrolls = p["scrolls"] as? [[String:Any]] ?? []
        let activeScrolls = authoredScrolls.filter { spec in
            b.shown(spec) && ((spec["show_bind"] as? String).map { b.number($0) != 0 } ?? true)
        }
        scrolls = activeScrolls
        let offsets = Dictionary(activeScrolls.compactMap { spec -> (String,Double)? in
            guard let id = spec["id"] as? String else { return nil }
            let limit = Self.scrollLimit(spec,b)
            return (id, min(limit, max(0, local["@scroll:"+id] ?? 0)))
        }, uniquingKeysWith: { first,_ in first })
        var result:[EdenNode]=[]
        for template in manifest.widgets[page] ?? [] {
            let index=template.index,limit=template.limit
            let count=template.repeatBinding.map{min(limit,max(0,Int(b.number($0))))} ?? limit
            for i in 0..<count {
                let d=template.instances[i];if !b.shown(d){continue}
                let authoredRect: Any = (alternate ? d["rect_alt"] : nil) ?? d["rect"] as Any
                var rect=Self.rectangle(authoredRect),clip:CGRect?
                let cols = max(1, (d["repeat_cols"] as? NSNumber)?.intValue ?? limit)
                let step = b.value(d["repeat_dx"])
                rect.origin.x+=Double(i%cols)*step;rect.origin.y+=Double(i/cols)*b.value(d["repeat_row_dy"])
                if let k=d["x_bind"] as? String{rect.origin.x+=b.number(k)*((d["x_scale"] as? NSNumber)?.doubleValue ?? 1)}
                if let k=d["y_bind"] as? String{rect.origin.y+=b.number(k)*((d["y_scale"] as? NSNumber)?.doubleValue ?? 1)}
                if let s=d["scroll"] as? String {
                    guard let scroll=scrolls.first(where:{$0["id"] as? String==s}) else{continue}
                    if let k=scroll["show_bind"] as? String,b.number(k)==0{continue}
                    clip=Self.rectangle(scroll["rect"])
                    rect.origin.y-=offsets[s] ?? 0
                    if let clip,rect.height>0 && !clip.intersects(rect){continue}
                }
                result.append(EdenNode(id:index*256+i,data:d,rect:rect,clip:clip))
            }
        }
        // Scroll adornments belong directly after their list, before later cards
        // and modal blockers. A separate final paint pass leaked them over sheets.
        let widgets=p["widgets"] as? [[String:Any]] ?? []
        for spec in scrolls {
            guard let id=spec["id"] as? String,
                  let last=widgets.lastIndex(where: { $0["scroll"] as? String == id }) else { continue }
            let r=Self.rectangle(spec["rect"])
            let cols=max(1,b.value(spec["cols"]))
            let total=ceil(b.number(spec["count_bind"] as? String ?? "")/cols)*b.value(spec["row_h"])
            let width=min(r.width,max(0,b.value(spec["bar_w"])))
            guard r.height>0,width>0,total>r.height,total.isFinite else { continue }
            let height=min(r.height,max(30,r.height*r.height/total))
            let fraction=(offsets[id] ?? 0)/(total-r.height)
            let track=CGRect(x:r.maxX-width,y:r.minY,width:width,height:r.height)
            let thumb=CGRect(x:track.minX,y:r.minY+fraction*(r.height-height),width:width,height:height)
            for (offset,rect,color) in [(254,track,spec["bar_track"]),(255,thumb,spec["bar"])] {
                result.append(EdenNode(id:last*256+offset,data:["type":"rect","bg":color ?? "#00000000","pill":true,"apple_scrollbar":id],rect:rect,clip:r))
            }
        }
        let sorted=result.sorted { $0.id < $1.id }
        wallpaperNode=sorted.first { $0.kind=="image" && $0.rect == CGRect(x:0,y:0,width:CGFloat(canvasWidth),height:CGFloat(canvasHeight)) }
        nodes=sorted
    }
    static func scrollLimit(_ spec:[String:Any], _ bindings:EdenBindings) -> Double {
        let cols = max(1,bindings.value(spec["cols"]))
        let height = ceil(bindings.number(spec["count_bind"] as? String ?? "") / cols) * bindings.value(spec["row_h"])
        return max(0,height - rectangle(spec["rect"]).height)
    }
    func scrollRect(_ spec:[String:Any]) -> CGRect {
        return Self.rectangle(spec["rect"])
    }
    func sections(_ nodes:[EdenNode]) -> (body:[EdenNode], footer:[EdenNode]) {
        let dock=bindings.manifest.dockWidgets[page]
        var body:[EdenNode]=[],footer:[EdenNode]=[]
        for n in nodes {
            if dock?.contains(n.id/256) ?? (n.rect.minY>=960) {footer.append(n)}
            else if n.rect.minY<960 {body.append(n)}
        }
        return (body,footer)
    }
    func source(_ node:EdenNode)->String {
        let d=node.data
        if let key=d["src_bind"] as? String{return bindings.text(key)}
        if let names=d["src_names"] as? [String],let bind=d["bind"] as? String,!names.isEmpty{return names[min(names.count-1,max(0,Int(bindings.number(bind))))]}
        return d["src"] as? String ?? ""
    }
    // The panel is Chinese only. The module's own texts fall back to its English words when its text catalog is not read; these
    // overrides keep the interface Chinese regardless (the date's English month and weekday words are translated below).
    func text(_ node:EdenNode)->String {
        let d=node.data
        var out:String
        if node.kind=="value" {var s=String(Int(bindings.number(d["bind"] as? String ?? "")));if let max=d["max_bind"] as? String{s+=(d["max_sep"] as? String ?? "/")+String(Int(bindings.number(max)))};out=(d["text"] as? String ?? "")+s;out=out.replacingOccurrences(of:"\\{/?c(?::[^}]+)?\\}",with:"",options:.regularExpression)}
        else if let k=d["bind_text"] as? String {out=bindings.text(k)}
        else if let map=d["text_map"] as? [String:String],let k=d["text_bind"] as? String {out=flavor(map[String(Int(bindings.number(k)))] ?? "")}
        else {out=flavor(d["text_src"] as? String ?? d["text"] as? String ?? "")}
        return out
    }
    func flavor(_ s:String)->String {
        guard s.hasPrefix("msbt:") else{return s}
        let key=String(s.split(separator:"#").last ?? "")
        let language=bindings.text("acnh.lang")
        let folders=bindings.manifest.root["apple_flavor"] as? [String:[String:String]] ?? [:]
        // The panel is for Chinese play: the game's own language first, the official
        // simplified-Chinese flavor when the game's language has not come through yet.
        return folders[language]?[key] ?? folders["CNzh"]?[key] ?? folders["USen"]?[key] ?? key
    }
}

// Body and navigation have independent transforms so navigation always stays at the bottom.
struct EdenSurfaceLayout {
    let body:CGRect,footer:CGRect,navArt:CGRect,navControls:CGRect,content:CGRect
    let bodyScale:Double,navScale:Double
    let bodyOffset:CGPoint,navOffset:CGPoint
    let bottomInset:Double
    init(_ size:CGSize, controls:Bool=false, dockInsets:EdgeInsets=EdgeInsets(), canvasWidth:Double=1240, alternate:Bool=false) {
        let insets=dm_companion_dock_insets(left:dockInsets.leading,right:dockInsets.trailing,bottom:dockInsets.bottom)
        let shared=dm_companion_surface_make_safe(size,controls ? 1:0,insets,CGFloat(canvasWidth))
        body=shared.body;footer=shared.footer;navArt=shared.nav_art;navControls=shared.nav_controls
        content=shared.content
        bodyScale=shared.body_scale;bottomInset=dockInsets.bottom
        bodyOffset=CGPoint(x:shared.body_offset.x,y:shared.body_offset.y)
        navScale=shared.nav_scale;navOffset=shared.nav_offset
    }
    func bodyArtwork(_ nodes:[EdenNode], _ f:EdenFrame) -> (background:EdenNode?, content:[EdenNode]) {
        let background=f.wallpaperNode
        // The wallpaper is painted once. Alternate themes supply their outer
        // panel and its shadow separately from the widgets within the page.
        let content=nodes.filter { node in
            guard node.id != background?.id else { return false }
            guard node.kind=="image",let source=node.data["src"] as? String else { return true }
            let rect=node.rect
            guard rect.minX==12 && rect.width==CGFloat(f.canvasWidth)-24 && rect.height==948 else { return true }
            return !(rect.minY==12 && source.hasPrefix("module:acnh/ui/panel/") ||
                     rect.minY==18 && source.hasPrefix("module:acnh/ui/card?"))
        }
        return (background,content)
    }
    func point(_ p:CGPoint)->CGPoint {
        let nav=navControls.contains(p),o=nav ? navOffset:bodyOffset
        let scale=nav ? navScale:bodyScale
        return CGPoint(x:(p.x-o.x)/scale,y:(p.y-o.y)/scale)
    }
    func bodyDistance(_ translation:CGSize) -> Double {
        hypot(translation.width,translation.height)/bodyScale
    }
    var touchShape:Path {
        Path { path in path.addRect(body);path.addRect(navControls) }
    }
    var dockShape:Path {
        // Only the exposed top corners are rounded. The window clips the
        // flush bottom edge to the actual display or scene corner shape.
        let radius=min(18,max(0,navControls.height-bottomInset)*0.28)
        return UnevenRoundedRectangle(topLeadingRadius:radius,topTrailingRadius:radius,style:.continuous).path(in:footer)
    }
    var bodyCoverRect:CGRect {
        CGRect(x:(body.minX-bodyOffset.x)/bodyScale,y:(body.minY-bodyOffset.y)/bodyScale,
               width:body.width/bodyScale,height:body.height/bodyScale)
    }
    func tapPoint(_ p:CGPoint)->CGPoint {
        var logical=point(p)
        // The authored navigation art is letterboxed inside the physical bar.
        // Its entire height selects the same row, including the compact-width
        // top/bottom padding. Body coordinates and drag transforms stay exact.
        if navControls.contains(p){logical.y=968+112/2}
        return logical
    }
}

@MainActor private final class EdenImages:ObservableObject {
    @Published var epoch=0
    private let cache=NSCache<NSString,CGImage>()
    private var visible:[String:CGImage]=[:],visibleBytes=0
    private var pending=Set<String>(),failed:[String:Date]=[:]
    private var attempts:[String:Int]=[:],requested=Set<String>()
    private var queue:[String]=[],nextImage=0
    private let requestLimit=2
    private var retry:Task<Void,Never>?
    private var retryAt:Date?
    init(){cache.totalCostLimit=96*1024*1024;cache.countLimit=1024}
    deinit { retry?.cancel() }
    func get(_ key:String)->CGImage? {visible[key] ?? cache.object(forKey:key as NSString)}
    private func updateBudget() {
        let remaining=96*1024*1024-visibleBytes
        // A zero NSCache cost limit means unlimited. Visible images are the working
        // set; only the remaining budget belongs to discardable warm-page images.
        cache.totalCostLimit=max(1,remaining)
        if remaining<=0{cache.removeAllObjects()}
    }
    private func pin(_ image:CGImage,_ key:String) {
        if let old=visible[key]{visibleBytes-=old.bytesPerRow*old.height}
        cache.removeObject(forKey:key as NSString)
        visible[key]=image;visibleBytes+=image.bytesPerRow*image.height;updateBudget()
    }
    private func cancelRetry() {retry?.cancel();retry=nil;retryAt=nil}
    func suspend() {
        requested=[];queue=[];nextImage=0;cancelRetry()
        let parked=visible;visible=[:];visibleBytes=0;updateBudget()
        for (key,image) in parked{cache.setObject(image,forKey:key as NSString,cost:image.bytesPerRow*image.height)}
        failed.removeAll();attempts.removeAll()
    }
    func trim() { requested=[];queue=[];nextImage=0;cancelRetry();visible.removeAll();visibleBytes=0;cache.removeAllObjects();updateBudget();failed.removeAll();attempts.removeAll();epoch+=1 }
    // A missing asset retries with a backoff (2^n seconds, capped at 30): one task per state change
    // is enough, because request/suspend/trim always cancel it first and the task re-enters
    // loadAvailable, which re-arms through this same path.
    private func retryMissing(_ model:CompanionModel) {
        let deadlines=failed.compactMap { key,time -> Date? in
            guard !pending.contains(key) else{return nil}
            return time.addingTimeInterval(min(30,pow(2,Double(attempts[key] ?? 1))))
        }
        guard model.presented,pending.count<requestLimit,let deadline=deadlines.min() else{cancelRetry();return}
        if let scheduled=retryAt,scheduled<=deadline{return}
        cancelRetry();retryAt=deadline
        let delay=max(0.05,deadline.timeIntervalSinceNow)
        retry=Task { @MainActor [weak self,weak model] in
            do { try await Task.sleep(for:.seconds(delay)) } catch {return}
            guard !Task.isCancelled,let self,let model else{return}
            self.retry=nil;self.retryAt=nil
            if model.presented {self.nextImage=0;self.loadAvailable(model)}
        }
    }
    func request(_ keys:[String],_ model:CompanionModel) {
        guard model.presented else{suspend();return}
        queue=keys;nextImage=0;requested=Set(keys)
        // NSCache may discard objects at any time. Keep the current frame's images
        // alive independently; release those pins as soon as their keys leave view.
        let previous=visible;visible=visible.filter{requested.contains($0.key)}
        visibleBytes=visible.values.reduce(0){$0+$1.bytesPerRow*$1.height};updateBudget()
        for (key,image) in previous where !requested.contains(key){cache.setObject(image,forKey:key as NSString,cost:image.bytesPerRow*image.height)}
        for key in keys where visible[key]==nil{if let image=cache.object(forKey:key as NSString){pin(image,key)}}
        failed=failed.filter{requested.contains($0.key)};attempts=attempts.filter{requested.contains($0.key)}
        loadAvailable(model)
    }
    private func loadAvailable(_ model:CompanionModel) {
        guard model.presented else { return }
        // The native decoder is serial. Leave at most one extra job queued so
        // obsolete page requests cannot occupy the worker after a tab change.
        while pending.count<requestLimit && nextImage<queue.count {
            let key=queue[nextImage];nextImage+=1
            guard key.hasPrefix("module:"),get(key)==nil,!pending.contains(key) else { continue }
            if let time=failed[key],Date().timeIntervalSince(time)<min(30,pow(2,Double(attempts[key] ?? 1))){continue}
            pending.insert(key)
            model.load(key){[weak self] data,w,h in
                var image:CGImage?
                if let data,w>0,h>0,w<=4096,h<=4096,data.count==w*h*4,let provider=CGDataProvider(data:data as CFData) {
                    // The module emits sRGB RGBA bytes. DeviceRGB has no stable
                    // gamut and can reinterpret app-icon colours on P3 displays.
                    image=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGBitmapInfo.byteOrder32Big.rawValue|CGImageAlphaInfo.last.rawValue),provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
                }
                let result=image
                Task{@MainActor in
                    guard let self else{return};self.pending.remove(key)
                    if model.presented,self.requested.contains(key) {
                        if let result{self.pin(result,key);self.failed.removeValue(forKey:key);self.attempts.removeValue(forKey:key);self.epoch+=1}
                        else{self.failed[key]=Date();self.attempts[key]=min(6,(self.attempts[key] ?? 0)+1)}
                    }
                    self.loadAvailable(model)
                }
            }
        }
        retryMissing(model)
    }
}
private func edenColor(_ value:Any?,_ fallback:String="#00000000")->Color {
    let s=(value as? String ?? fallback).replacingOccurrences(of:"#",with:"")
    let n=UInt64(s,radix:16) ?? 0
    return Color(.sRGB,red:Double((n>>16)&255)/255,green:Double((n>>8)&255)/255,blue:Double(n&255)/255,opacity:s.count==8 ? Double((n>>24)&255)/255:1)
}
private func edenLabelKey(_ text:String,_ scale:Double,_ color:Any?,_ weight:String?=nil)->String {
    let safe=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-_.~"))
    let encoded=text.addingPercentEncoding(withAllowedCharacters:safe) ?? ""
    let c=(color as? String ?? "#FF746144").replacingOccurrences(of:"#",with:"")
    let rgba=c.count==8 ? String(c.dropFirst(2))+String(c.prefix(2)):c+"ff"
    let bold=weight=="bold" ? "&w=bold" : ""
    return "module:acnh/ui/label?t=\(encoded)&px=\(Int(scale*5))&c=\(rgba)\(bold)"
}

@MainActor struct EdenCompanionView:View {
    @ObservedObject var model:CompanionModel
    @StateObject private var images=EdenImages()
    @State private var local:[String:Double]=["@sel:res":-1,"@map_sel:hit":-1,"@flag:theme":Double(UserDefaults.standard.integer(forKey:"DmCompanionTheme"))]
    @State private var dragging:EdenNode?
    @State private var dragPoint=CGPoint.zero
    @State private var startScroll:Double=0
    @State private var mapZoom:Double=1
    @State private var pinchStart:Double=1
    @State private var mapPan=CGSize.zero
    @State private var startPan=CGSize.zero
    @GestureState private var dragTouch=false
    @GestureState private var pinchTouch=false
    @State private var gestureActive=false
    @State private var gestureController:Bool?
    @State private var dragStarted=false
    @State private var dragSequence=0
    @State private var scrollResets:[String:Double]=[:]
    // The manifest's swipe: armed under a finger on a widget with an on_swipe action, direction
    // locked at the 12-point tap slop, fired at the lift inside the 600 ms window.
    @State private var swipeArmed=false
    @State private var swipeTime=Date()
    @State private var swipeAxis=0
    @State private var swipeWidget:EdenNode?
    // The manifest's hold: fires once after hold_ms without leaving the tap slop; it cancels that touch's drag and tap.
    @State private var holdTask:Task<Void,Never>?
    @State private var holdFired=false
    @State private var actionTimes:[String:Double]=[:]
    private let manifest:EdenManifest
    init(model:CompanionModel) {
        _model = ObservedObject(wrappedValue:model)
        manifest = .shared
    }
    // The manifest's haptics table: an impact of the named strength, or a notification pattern for the
    // confirm/refuse pair. respect_system is iOS's own: these generators follow the system's silent switch.
    private func haptic(_ name:String?) {
        #if os(iOS)
        guard !(manifest.haptics["enabled"] as? Bool == false) else { return }
        switch name ?? "tap" {
        case "confirm": UINotificationFeedbackGenerator().notificationOccurred(.success)
        case "reject": UINotificationFeedbackGenerator().notificationOccurred(.error)
        case "click": UIImpactFeedbackGenerator(style:.medium).impactOccurred()
        case "heavy": UIImpactFeedbackGenerator(style:.heavy).impactOccurred()
        case "light": UIImpactFeedbackGenerator(style:.light).impactOccurred()
        default: UIImpactFeedbackGenerator(style:.light).impactOccurred()
        }
        #endif
    }
    private func labelLines(_ text:String,_ node:EdenNode)->[String] {
        guard let width=node.data["wrap_width"] as? NSNumber,width.doubleValue>0 else{return text.components(separatedBy:"\n")}
        let cap=((node.data["text_scale"] as? NSNumber)?.doubleValue ?? 4)*5
        let chars=max(1,Int(width.doubleValue/cap)),maxLines=(node.data["max_lines"] as? NSNumber)?.intValue ?? 3
        var lines:[String]=[],line="",size=0.0
        for c in text {let advance=c.unicodeScalars.contains{$0.value>=0x2E80} ? 1.0:0.6;if c=="\n" || size+advance>Double(chars){lines.append(line);line="";size=0};if c != "\n"{line.append(c);size+=advance}}
        if !line.isEmpty{lines.append(line)};return Array(lines.prefix(maxLines))
    }
    private func mapNodes(_ n:EdenNode,_ f:EdenFrame)->[EdenNode] {
        let b=f.bindings,area=(manifest.root["map"] as? [String:Any])?["areas"] as? [String:Any]
        guard let spec=area?[n.data["area"] as? String ?? "island"] as? [String:Any] else{return []}
        let minXY=spec["min"] as? [Double] ?? [60,-1175],maxXY=spec["max"] as? [Double] ?? [1300,-106]
        let x0=b.number("ui.mapv.rx0.0"),y0=b.number("ui.mapv.ry0.0"),x1=b.number("ui.mapv.rx1.0"),y1=b.number("ui.mapv.ry1.0")
        let vx=x1>x0 ? x0:minXY[0],vy=y1>y0 ? y0:minXY[1],vw=x1>x0 ? x1-x0:maxXY[0]-minXY[0],vh=y1>y0 ? y1-y0:maxXY[1]-minXY[1]
        let sx=n.rect.width/vw*mapZoom,sy=n.rect.height/vh*mapZoom
        func point(_ x:Double,_ y:Double)->CGPoint {CGPoint(x:n.rect.midX+(x-vx-vw/2)*sx+mapPan.width,y:n.rect.midY-(y-vy-vh/2)*sy+mapPan.height)}
        let p=point(minXY[0],maxXY[1]);var nodes=[EdenNode(id:-1,data:["type":"image","src":b.text(n.data["image_bind"] as? String ?? "map.base.key")],rect:CGRect(x:p.x,y:p.y,width:(maxXY[0]-minXY[0])*sx,height:(maxXY[1]-minXY[1])*sy),clip:n.rect)]
        let groups=n.data["groups"] as? [String:[String:Any]] ?? [:]
        for (index,m) in ((spec["dynamic_markers"] as? [[String:Any]]) ?? []).enumerated() {
            let group=m["group"] as? String ?? ""
            if let g=groups[group] {if let show=g["show_bind"] as? String,b.number(show)==0{continue};if mapZoom<b.value(g["min_zoom"]){continue}}
            let scale=m["scale"] as? [Double] ?? [1,1],anchor=m["anchor"] as? [Double] ?? [0.5,0.5]
            for i in 0..<min(100,(m["count"] as? NSNumber)?.intValue ?? 0) {
                let d=EdenFrame.expand(m,i) as! [String:Any]
                if let k=d["kind"] as? String,let hide=d["hide_when_kind"],b.number(k)==b.value(hide){continue}
                let key=b.text(d["icon_src_bind"] as? String ?? "");if key.isEmpty{continue}
                let p=point(b.number(d["x"] as? String ?? "")*scale[0],b.number(d["y"] as? String ?? "")*scale[1])
                let world=b.value(d["size_world"]),size=b.value(d["size"])
                let w=world>0 ? world*sx:size,h=world>0 ? world*sy:size
                let rect=CGRect(x:p.x-w*anchor[0],y:p.y-h*anchor[1],width:w,height:h)
                if !n.rect.intersects(rect){continue}
                var data:[String:Any]=["type":"image","src":key]
                if group=="hit" {data["on_tap"]="fac_pick";data["payload"]=String(i)}
                nodes.append(EdenNode(id:-100-index*100-i,data:data,rect:rect,clip:n.rect))
            }
        }
        return nodes
    }
    private func clampedPan(_ proposed:CGSize,_ f:EdenFrame)->CGSize {
        guard let map=f.nodes.first(where:{$0.kind=="map"}),
              let areas=(manifest.root["map"] as? [String:Any])?["areas"] as? [String:[String:Any]],
              let area=areas[map.data["area"] as? String ?? ""],let lo=area["min"] as? [Double],let hi=area["max"] as? [Double],lo.count==2,hi.count==2 else{return .zero}
        let b=f.bindings,x0=b.number("ui.mapv.rx0.0"),x1=b.number("ui.mapv.rx1.0"),y0=b.number("ui.mapv.ry0.0"),y1=b.number("ui.mapv.ry1.0")
        guard x1>x0,y1>y0 else{return .zero}
        let sx=map.rect.width/(x1-x0)*mapZoom,sy=map.rect.height/(y1-y0)*mapZoom
        let left=map.rect.width/2+(lo[0]-(x0+x1)/2)*sx,right=map.rect.width/2+(hi[0]-(x0+x1)/2)*sx
        let top=map.rect.height/2-(hi[1]-(y0+y1)/2)*sy,bottom=map.rect.height/2-(lo[1]-(y0+y1)/2)*sy
        return CGSize(width:min(-left,max(map.rect.width-right,proposed.width)),height:min(-top,max(map.rect.height-bottom,proposed.height)))
    }
    // One local pocket shortcut beside the official bag UI (the module implements the command;
    // the official manifest leaves it out): "Sort pockets", shown while writes are allowed, the
    // module is not busy and no modal (card, ring picker) covers the page, in the right column
    // clear of the official pocket's bin disc. While a sort runs the same spot shows its progress
    // and cancels it (tapping sends bag_cancel, which unwinds the applied swaps).
    private func extraNodes(_ f:EdenFrame)->[EdenNode] {
        guard f.page=="bag" else{return []}
        func capsule(_ text:String,_ action:String,_ maxWidth:Double)->[EdenNode] {
            let units=text.reduce(0.0){$0 + (($1.unicodeScalars.first?.value ?? 0) > 0x2E80 ? 1.0 : 0.55)}
            let width=min(maxWidth,max(140,units*20+56))
            let r=CGRect(x:1120+max(0,f.canvasWidth-1240)-width/2,y:875,width:width,height:64)
            return [
                EdenNode(id:901020,data:["type":"image","src":"module:acnh/ui/capsule?w=\(Int(r.width))&h=\(Int(r.height))&c=fff1c3","on_tap":action],rect:r,clip:nil),
                EdenNode(id:901021,data:["type":"label","text":text,"text_scale":4,"color":"#FF746144","align":"center"],rect:CGRect(x:r.midX,y:r.midY-10,width:0,height:0),clip:nil)
            ]
        }
        guard model.number("bag.card") == 0,model.number("ring.open") == 0 else{return []}
        if model.number("bag.sorting") != 0 {
            let total=max(1,model.number("bag.sort.total")),done=min(total,max(0,model.number("bag.sort.done")))
            return capsule(String(format:companionText("Cancel sort %ld/%ld"),done,total),"apple.cancel",200)
        }
        guard model.number("bag.can_write") != 0,model.number("bag.busy") == 0 else{return []}
        return capsule(companionText("Sort pockets"),"apple.sort",160)
    }
    private func renderNodes(_ f:EdenFrame)->[EdenNode] {var a:[EdenNode]=[];for n in f.nodes {if n.kind=="map"{a.append(contentsOf:mapNodes(n,f))};a.append(n)};a+=extraNodes(f);return a}
    private func assetKeys(_ nodes:[EdenNode],_ f:EdenFrame,wallpaper:String?)->[String] {
        var keys=wallpaper.map { [$0] } ?? []
        var labels:[String]=[]
        for n in nodes {
            if n.kind=="image" { keys.append(f.source(n)) }
            if n.kind=="label" || n.kind=="value" {
                let scale=(n.data["text_scale"] as? NSNumber)?.doubleValue ?? 4
                for line in labelLines(f.text(n),n) where !line.isEmpty {
                    labels.append(edenLabelKey(line,scale,n.data["color"],n.data["text_weight"] as? String))
                }
            }
        }
        var seen=Set<String>()
        return (keys+labels).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    private func draw(_ nodes:[EdenNode],_ f:EdenFrame,_ context:inout GraphicsContext,bodyCover:(GraphicsContext,CGRect)?=nil) {
        for n in nodes {
            var c=context;var r=n.rect
            if n.coversBody,let cover=bodyCover {c=cover.0;r=cover.1}
            if let clip=n.clip{c.clip(to:Path(clip))};let d=n.data
            switch n.kind {
            case "image":if let im=images.get(f.source(n)){c.draw(Image(decorative:im,scale:1),in:r)}
            case "label","value":
                let scale=(d["text_scale"] as? NSNumber)?.doubleValue ?? 4,cap=scale*5,align=d["align"] as? String ?? "left"
                // valign center: the rect's y is the text's vertical centre, so the margin above and below
                // follows from the drawn glyphs instead of an estimated cap height.
                let centred=(d["valign"] as? String)=="center"
                for (i,line) in labelLines(f.text(n),n).enumerated() where !line.isEmpty {
                    let y0=r.minY+Double(i)*(cap+((d["line_gap"] as? NSNumber)?.doubleValue ?? 4))
                    if let im=images.get(edenLabelKey(line,scale,d["color"],d["text_weight"] as? String)) {
                        let w=Double(im.width),h=Double(im.height),x=r.minX-(align=="center" ? w/2:align=="right" ? w:0)
                        let y=centred ? y0-h/2 : y0
                        if let outline=d["outline"] {c.addFilter(.shadow(color:edenColor(outline),radius:(d["outline_px"] as? NSNumber)?.doubleValue ?? 1))}
                        c.draw(Image(decorative:im,scale:1),in:CGRect(x:x,y:y,width:w,height:h))
                    } else {
                        let text=Text(line).font(.system(size:cap*1.34,weight:.bold,design:.rounded)).foregroundColor(edenColor(d["color"],"#FF746144"))
                        let y=centred ? y0-cap*1.34/2 : y0
                        c.draw(text,at:CGPoint(x:r.minX,y:y),anchor:align=="center" ? .top:align=="right" ? .topTrailing:.topLeading)
                    }
                }
            case "rect","button","bar":
                let radius=d["pill"] as? Bool==true ? min(r.width,r.height)/2:0,path=Path(roundedRect:r,cornerRadius:radius)
                c.fill(path,with:.color(edenColor(d["bg"])))
                if n.kind=="bar" {let total=f.bindings.number(d["max_bind"] as? String ?? ""),amount=f.bindings.number(d["bind"] as? String ?? "");var fill=r;fill.size.width*=total>0 ? min(1,max(0,amount/total)):0;c.fill(Path(fill),with:.color(edenColor(d["color"])))}
                else {let border=(d["border"] as? NSNumber)?.doubleValue ?? (d["frame"] as? NSNumber)?.doubleValue ?? 0;if border>0{c.stroke(path,with:.color(edenColor(d["color"])),lineWidth:border)}}
            default:break
            }
        }
        if bodyCover != nil,let dragging,dragging.draggable,dragPoint != .zero,let im=images.get(f.source(dragging)) {
            var c=context;c.opacity=0.87;c.draw(Image(decorative:im,scale:1),in:CGRect(x:dragPoint.x-dragging.rect.width*0.6,y:dragPoint.y-dragging.rect.height*0.6,width:dragging.rect.width*1.2,height:dragging.rect.height*1.2))
        }
    }
    // A widget's payload is a number or a binding reference ($bag.sel, $ring.0.slot, $equip.slot).
    private func resolvedPayload(_ n:EdenNode,_ f:EdenFrame)->Int {
        if let s=n.data["payload"] as? String,s.hasPrefix("$"){return Int(f.bindings.number(String(s.dropFirst())))}
        return n.payload
    }
    private func action(_ n:EdenNode,_ f:EdenFrame) {
        if n.data["input_block"] as? Bool==true && n.action.isEmpty{return}
        let name=n.action,payload=resolvedPayload(n,f)
        if name=="fac_pick"{local["@map_sel:hit"]=Double(payload);mapZoom=1;pinchStart=1;mapPan = .zero}
        if let group=n.data["select_group"] as? String {local["@sel:"+group]=Double(payload)}
        if name=="apple.sort" { haptic("confirm");model.action("bag_sort",0);return }
        if name=="apple.cancel" { haptic("tap");model.action("bag_cancel",0);return }
        guard let d=manifest.actions[name] else{return}
        if let enabled=d["enabled_bind"] as? String,f.bindings.number(enabled)==0{return}
        // enforce_gate: a point's value above its max refuses every action (the write drive's one-press-at-a-time gate).
        if let gate=manifest.enforceGate,let point=gate["point"] as? String,
           let max=(gate["max"] as? NSNumber)?.doubleValue {
            if f.bindings.number(point) > max { haptic("refused");return }
        }
        if let every=(d["every_ms"] as? NSNumber)?.doubleValue,let now=actionTimes[name] {
            if now + every/1000 > CACurrentMediaTime() { return }
        }
        actionTimes[name]=CACurrentMediaTime()
        let argument=(d["argument"] as? String)=="$payload" ? payload:Int(f.bindings.value(d["argument"]))
        switch d["kind"] as? String {
        case "module":
            let a=d["action"] as? String ?? ""
            if a=="ui_open",let page=CompanionPage(rawValue:argument){model.select(page);local["ui.page"]=Double(argument)}
            else {model.action(a,argument)}
        case "flag":let flag=d["flag"] as? String ?? "";let v=(d["value"] as? String)=="$payload" ? Double(payload):f.bindings.value(d["value"]);local["@flag:"+flag]=v;if flag=="theme"{UserDefaults.standard.set(Int(v),forKey:"DmCompanionTheme")}
        case "map_select":local["@map_sel:"+(d["group"] as? String ?? "hit")]=f.bindings.value(d["value"]);mapZoom=1;pinchStart=1;mapPan = .zero
        case "view_reset":mapZoom=1;pinchStart=1;mapPan = .zero;local["@sel:res"] = -1;local["@map_sel:hit"] = -1
        case "button":model.action("host.press."+(d["button"] as? String ?? "a").lowercased(),120)
        default:break
        }
        haptic(d["haptic"] as? String ?? "tap")
    }
    private func tap(_ p:CGPoint,_ nodes:[EdenNode],_ f:EdenFrame) {
        // Marker targets are composited inside the map, above its terrain gesture surface.
        if let n=nodes.reversed().first(where:{$0.contains(p) && (!$0.action.isEmpty || $0.data["input_block"] as? Bool==true)}) {action(n,f)}
    }
    // The topmost swipe widget under the point, chosen independently of on_tap (a card-sized
    // swipe area may sit under small buttons). Blocked above by an input_block, a map or a
    // pan_zoom; a swipe never arms on a draggable widget.
    private func swipeHit(_ start:CGPoint,_ nodes:[EdenNode])->EdenNode? {
        let blocked=nodes.contains{$0.contains(start) && ($0.data["input_block"] as? Bool==true || $0.kind=="map")}
        guard !blocked else { return nil }
        return nodes.last {
            $0.contains(start) && !$0.draggable &&
            (($0.data["on_swipe_left"] as? String)?.isEmpty == false ||
             ($0.data["on_swipe_right"] as? String)?.isEmpty == false)
        }
    }
    private func armSwipe(_ start:CGPoint,_ nodes:[EdenNode]) {
        swipeWidget=swipeHit(start,nodes)
        swipeArmed=swipeWidget != nil
        swipeTime=Date()
        swipeAxis=0
    }
    // 0 = not locked, 1 = horizontal, 2 = vertical.
    private func lockAxis(_ translation:CGSize)->Int {
        let dx=abs(translation.width),dy=abs(translation.height)
        if dx>2*dy { return 1 } else if dy>2*dx { return 2 }
        return 0
    }
    private func disarmSwipe(_ translation:CGSize,_ layout:EdenSurfaceLayout) {
        guard swipeArmed,let w=swipeWidget else { return }
        let axis=lockAxis(translation)
        let hasHorizontal=((w.data["on_swipe_left"] as? String)?.isEmpty == false) || ((w.data["on_swipe_right"] as? String)?.isEmpty == false)
        let hasVertical=((w.data["on_swipe_up"] as? String)?.isEmpty == false) || ((w.data["on_swipe_down"] as? String)?.isEmpty == false)
        if axis==1 && hasHorizontal { swipeAxis=1 }
        else if axis==2 && hasVertical { swipeAxis=2 }
        else { swipeArmed=false;swipeWidget=nil }
    }
    // A vertical swipe never fires over a scroll region that can scroll: the drag owns the gesture there.
    private func fireSwipe(_ g:DragGesture.Value,_ layout:EdenSurfaceLayout,_ f:EdenFrame)->Bool {
        guard swipeArmed,let w=swipeWidget,swipeAxis != 0 else { return false }
        let px=(w.data["swipe_px"] as? NSNumber)?.doubleValue ?? 60
        let canvasDistance=abs(swipeAxis==1 ? g.translation.width:g.translation.height)/layout.bodyScale
        guard canvasDistance>=px,Date().timeIntervalSince(swipeTime)<0.6 else { return false }
        let dx=g.translation.width,dy=g.translation.height
        let name:String?
        if swipeAxis==1 { name = dx<0 ? (w.data["on_swipe_left"] as? String):(w.data["on_swipe_right"] as? String) }
        else { name = dy<0 ? (w.data["on_swipe_up"] as? String):(w.data["on_swipe_down"] as? String) }
        swipeArmed=false;swipeWidget=nil
        guard let name,!name.isEmpty else { return false }
        haptic(manifest.haptics["swipe"] as? String ?? "light")
        action(EdenNode(id:-2,data:["on_tap":name,"payload":w.data["payload"] ?? String(w.payload)],rect:w.rect,clip:nil),f)
        return true
    }
    // A hold arms on the widget's own on_hold, or an on_hold widget drawn above a draggable one.
    // Leaving the 12-point slop before hold_ms cancels it and the drag starts; a fired hold takes
    // the touch (no drag, no tap).
    private func armHold(_ hit:EdenNode?,_ f:EdenFrame) {
        guard let n=hit,!n.draggable || n.data["on_hold"] != nil else { return }
        let name=(n.data["on_hold"] as? String) ?? (f.nodes.last{$0.contains(n.rect.origin) && ($0.data["on_hold"] as? String) != nil}?.data["on_hold"] as? String) ?? ""
        guard !name.isEmpty else { return }
        let ms=(n.data["hold_ms"] as? NSNumber)?.doubleValue ?? 600
        holdTask=Task { @MainActor in
            do { try await Task.sleep(for:.milliseconds(Int(ms))) } catch { return }
            guard !Task.isCancelled else { return }
            guard self.dragStarted,abs(self.dragPoint.x)<1,abs(self.dragPoint.y)<1 else { return }
            self.holdFired=true
            self.haptic(self.manifest.haptics["hold"] as? String ?? "heavy")
            self.action(EdenNode(id:-3,data:["on_tap":name],rect:n.rect,clip:nil),f)
        }
    }
    private func cancelHold() {
        holdTask?.cancel();holdTask=nil
    }
    private func gestureHit(_ point:CGPoint,_ nodes:[EdenNode],_ f:EdenFrame)->EdenNode? {
        let top=nodes.reversed().first(where:{$0.contains(point) && (!$0.action.isEmpty || $0.draggable || $0.kind=="map" || $0.data["input_block"] as? Bool==true)})
        // A drag takes the topmost draggable widget under the finger even when an action target is drawn above it.
        if top?.data["input_block"] as? Bool != true,let drag=nodes.reversed().first(where:{$0.contains(point) && $0.draggable}){return drag}
        if top?.action=="fac_pick",let map=f.nodes.first(where:{$0.kind=="map" && $0.contains(point)}){return map}
        return top
    }
    private func accessibleNodes(_ nodes:[EdenNode])->[EdenNode] {
        var seen=Set<String>(),result:[EdenNode]=[]
        for n in nodes.reversed() where !n.action.isEmpty {
            let id=n.data["id"] as? String ?? "\(n.action).\(n.payload).\(n.id)"
            if seen.insert(id).inserted{result.append(n)}
        }
        return result.reversed()
    }
    private func beginInteraction() {
        if !gestureActive {
            gestureController = model.externalController
            gestureActive=true
        }
    }
    private func endInteraction() {
        if gestureActive {
            gestureController = nil
            gestureActive=false
        }
    }
    var body:some View {
        GeometryReader{geometry in
            let canvas=manifest.canvas(for:geometry.size)
            #if os(iOS)
            let controller = gestureController ?? model.externalController
            let layout=EdenSurfaceLayout(geometry.size,controls:!controller,dockInsets:model.dockInsets,canvasWidth:canvas.width,alternate:canvas.alternate)
            #else
            let layout=EdenSurfaceLayout(geometry.size,canvasWidth:canvas.width,alternate:canvas.alternate)
            #endif
            let f=EdenFrame(model:model,manifest:manifest,local:local,canvasWidth:canvas.width,canvasHeight:canvas.height,alternate:canvas.alternate)
            let (bodyNodes,footerNodes)=f.sections(renderNodes(f))
            let hasDock = footerNodes.contains(where: { $0.isDockArtwork })
            let navNodes=footerNodes.filter { !$0.isDockArtwork }
            let artwork=layout.bodyArtwork(bodyNodes,f)
            let wallpaper=(f.wallpaperNode ?? artwork.background).map(f.source)
            let nodes=artwork.content+navNodes
            let keys=assetKeys(navNodes+artwork.content,f,wallpaper:wallpaper)
            Canvas{context,_ in
                // The same wallpaper fills the body, the side rails and the footer.
                if let wallpaper,let image=images.get(wallpaper) {
                    var backdrop=context;backdrop.clip(to:Path(CGRect(origin:.zero,size:geometry.size)))
                    backdrop.draw(Image(decorative:image,scale:1),in:CGRect(origin:.zero,size:geometry.size))
                }
                // Occupancy/menu scrims cover the complete physical body, under
                // the separately hosted controls. Foreground cards keep their
                // fitted centre transform and navigation remains accessible.
                var cover=context;cover.clip(to:Path(layout.body));cover.translateBy(x:layout.bodyOffset.x,y:layout.bodyOffset.y);cover.scaleBy(x:layout.bodyScale,y:layout.bodyScale)
                var body=context;body.clip(to:Path(layout.content));body.translateBy(x:layout.bodyOffset.x,y:layout.bodyOffset.y);body.scaleBy(x:layout.bodyScale,y:layout.bodyScale);draw(artwork.content,f,&body,bodyCover:(cover,layout.bodyCoverRect))
                if hasDock {context.fill(layout.dockShape,with:.color(edenColor("#FFFFFBE8")))}
                var nav=context;nav.clip(to:Path(layout.navArt));nav.translateBy(x:layout.navOffset.x,y:layout.navOffset.y);nav.scaleBy(x:layout.navScale,y:layout.navScale);draw(navNodes,f,&nav)

            }
            .background(edenColor(manifest.root["background"],"#FF000000"))
            .contentShape(layout.touchShape)
            .gesture(DragGesture(minimumDistance:0).updating($dragTouch){_,active,_ in active=true}.onChanged{g in
                let inNav=layout.navControls.contains(g.startLocation)
                let inBody = !inNav && layout.body.contains(g.startLocation)
                guard inBody || inNav else { return }
                beginInteraction()
                guard inBody && layout.body.contains(g.location) else { return }
                let p=layout.point(g.location),start=layout.point(g.startLocation)
                if !dragStarted {
                    dragStarted = true
                    dragSequence &+= 1
                    dragging=gestureHit(start,bodyNodes,f)
                    startPan=mapPan
                    holdFired=false
                    if let scroll=f.scrolls.first(where:{f.scrollRect($0).contains(start)}),
                       let id=scroll["id"] as? String {
                        startScroll=min(EdenFrame.scrollLimit(scroll,f.bindings),
                                        max(0,local["@scroll:"+id] ?? 0))
                    }
                    armSwipe(start,bodyNodes)
                    armHold(dragging,f)
                }
                let distance=layout.bodyDistance(g.translation)
                if distance>12 { cancelHold() }
                // The swipe's direction lock: past the 12-point slop a horizontal move
                // (twice the vertical) locks left/right, the reverse locks up/down;
                // anything else disarms, so list drags keep scrolling.
                if distance>12 { disarmSwipe(g.translation,layout) }
                if distance>12,let dragging,dragging.draggable{dragPoint=p}
                else if distance>12,let scroll=f.scrolls.first(where:{f.scrollRect($0).contains(start)}),
                        let id=scroll["id"] as? String {
                    let delta = g.translation.height / layout.bodyScale
                    let offset = min(EdenFrame.scrollLimit(scroll,f.bindings),max(0,startScroll-delta))
                    local["@scroll:"+id] = offset
                } else if distance>12,dragging?.kind=="map"{mapPan=clampedPan(CGSize(width:startPan.width+p.x-start.x,height:startPan.height+p.y-start.y),f)}
            }.onEnded{g in
                defer {
                    clearDrag()
                    if !pinchTouch { endInteraction() }
                }
                cancelHold()
                let p=layout.point(g.location),distance=layout.bodyDistance(g.translation)
                let inFooter=layout.navControls.contains(g.location)
                let inBody = !inFooter && layout.body.contains(g.location)
                // A fired hold takes the gesture: its lift is no tap and no drop.
                if holdFired { return }
                if fireSwipe(g,layout,f) { return }
                if distance>12,let source=dragging,source.draggable {
                    if inBody,let target=bodyNodes.reversed().first(where:{$0.contains(p) && $0.data["drop_action"] != nil}),
                       let drop=target.data["drop_action"] as? String {
                        var data=target.data;data["on_tap"]=drop;data["payload"]=String(resolvedPayload(source,f))
                        action(EdenNode(id:target.id,data:data,rect:target.rect,clip:target.clip),f)
                    }
                } else if distance<=12 {
                    if inFooter && layout.navControls.contains(g.startLocation){tap(layout.tapPoint(g.location),navNodes,f)}
                    else if inBody && layout.body.contains(g.startLocation){tap(p,bodyNodes,f)}
                }
            })
            .simultaneousGesture(MagnificationGesture().updating($pinchTouch){_,active,_ in active=true}.onChanged{v in beginInteraction();if f.page=="map" {mapZoom=min(3,max(1,pinchStart*v));mapPan=clampedPan(mapPan,f)}}.onEnded{_ in pinchStart=mapZoom})
            .accessibilityRepresentation {
                ForEach(accessibleNodes(nodes)){n in
                    Button(accessibilityLabel(n,f)){action(n,f)}.accessibilityIdentifier("duo."+(n.data["id"] as? String ?? n.action)+".\(n.payload)")
                }
            }
            .task(id:keys){images.request(keys,model)}
            .onChange(of:model.presented){visible in
                if visible { images.request(keys,model) }
                else { images.suspend(); clearDrag(); endInteraction() }
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)){
                _ in images.trim(); images.request(keys,model)
            }
            #endif
        }
        .onChange(of:scrollResetSignature){_ in applyScrollResets()}
        .onAppear{applyScrollResets()}
        .onChange(of:dragTouch){active in
            guard !active else { return }
            let sequence = dragSequence
            // Gesture state can reset before SwiftUI delivers the final drop.
            DispatchQueue.main.async {
                if dragSequence == sequence { clearDrag() }
            }
        }
        .onChange(of:dragTouch || pinchTouch){active in if !active{endInteraction()}}
        .onChange(of:model.page){_ in clearDrag()}
        .onDisappear{clearDrag();endInteraction()}
    }
    // The manifest's scroll regions declare reset_bind: a bound value whose change returns the
    // list to its top. Evaluated on every poll change; the first value only seeds the record.
    private var scrollResetSignature:String {
        var parts:[String]=[]
        for page in manifest.pages.values {
            for spec in (page["scrolls"] as? [[String:Any]] ?? []) {
                guard let id=spec["id"] as? String,let bind=spec["reset_bind"] as? String else { continue }
                parts.append("\(id)=\((model.values[bind] as? NSNumber)?.doubleValue ?? 0)")
            }
        }
        return parts.joined(separator:";")
    }
    private func applyScrollResets() {
        for page in manifest.pages.values {
            for spec in (page["scrolls"] as? [[String:Any]] ?? []) {
                guard let id=spec["id"] as? String,let bind=spec["reset_bind"] as? String else { continue }
                let v=(model.values[bind] as? NSNumber)?.doubleValue ?? 0
                if let seen=scrollResets[id],seen != v { local["@scroll:"+id]=0 }
                scrollResets[id]=v
            }
        }
    }
    private func clearDrag() {
        dragStarted = false
        dragging = nil
        dragPoint = .zero
    }
    private func accessibilityLabel(_ n:EdenNode,_ f:EdenFrame)->String {
        if n.action.hasPrefix("tab."),let p=["tab.map":CompanionPage.map,"tab.bag":.bag,"tab.critters":.critters,"tab.diy":.diy,"tab.today":.today,"tab.phone":.phone][n.action]{return p.title}
        if n.action=="res_sel"{return model.text("res.\(n.payload).name",String(format:companionText("Resident %ld"),n.payload+1))}
        if n.action=="apple.sort"{return companionText("Sort pockets")}
        if n.action=="apple.cancel"{return companionText("Cancel sort")}
        return n.action
    }
}
