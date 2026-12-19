import SwiftUI
import CoreText

extension Paper {
    func colors(dark: Bool) -> (Color, UIColor) {
        switch self {
        case .system: return dark ? Paper.night.colors(dark:true) : (.white,UIColor(white:0.13,alpha:1))
        case .ivory: return (Color(red:0.975,green:0.95,blue:0.885),UIColor(red:0.21,green:0.18,blue:0.13,alpha:1))
        case .leaf: return (Color(red:0.88,green:0.93,blue:0.875),UIColor(red:0.12,green:0.22,blue:0.16,alpha:1))
        case .night: return (Color(red:0.085,green:0.10,blue:0.11),UIColor(white:0.78,alpha:1))
        }
    }
}

struct PageRequest: Equatable {
    var chapter: Int
    var size: CGSize
    var style: Typography
    var cleanup: Cleanup
    var dark: Bool
    var fontFiles:[String] = []
}

enum ReadingFont {
    static let builtins = ["@system","@ping","@song","@rounded"]
    static func title(_ id:String) -> String {
        switch id {
        case "@system": return "SF Pro（系统）"
        case "@ping": return "苹方 · 简"
        case "@song": return "宋体"
        case "@rounded": return "圆体"
        default: return id
        }
    }
    static func resolve(_ id:String,size:CGFloat) -> UIFont? {
        switch id {
        case "@system": return UIFont.systemFont(ofSize:size)
        case "@ping": return UIFont(name:"PingFangSC-Regular",size:size)
        case "@song": return UIFont(name:"SongtiSC-Regular",size:size)
        case "@rounded":
            guard let desc = UIFont.systemFont(ofSize:size).fontDescriptor.withDesign(.rounded) else { return nil }
            return UIFont(descriptor:desc,size:size)
        default: return UIFont(name:id,size:size)
        }
    }
    static func font(_ style:Typography) -> CTFont {
        let size = CGFloat(style.size)
        let available = style.orderedFonts.compactMap { resolve($0,size:size) }
        let first = available.first ?? UIFont.systemFont(ofSize:size)
        return ReaderFonts.cascade(first as CTFont,others:available.dropFirst().map { $0 as CTFont })
    }
}

final class PageLayout: @unchecked Sendable {
    let request: PageRequest
    let rendered: RenderText
    let showsChapterHeading: Bool
    private let typesetter: CTFramesetter
    private let box: CGPath
    private(set) var starts = [Int]()
    var count: Int { starts.count }
    init(_ request: PageRequest, source: Chapter) throws {
        self.request = request
        rendered = try RenderText(source,request.cleanup)
        let style = request.style
        let size = CGFloat(style.size)
        let font = ReadingFont.font(style)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = CGFloat(style.line)
        p.paragraphSpacing = CGFloat(style.paragraph)
        p.firstLineHeadIndent = style.indent ? size * 2 : 0
        p.lineBreakMode = .byWordWrapping
        let ink = style.paper.colors(dark:request.dark).1
        let text = NSMutableAttributedString(string:rendered.body,attributes:[.font:font,.paragraphStyle:p,.foregroundColor:ink])
        // Style only a heading already in the text. Never shift offsets used by bookmarks or sync.
        let title = rendered.body.prefix(101).prefix { !$0.isNewline }
        showsChapterHeading = !title.isEmpty && title.count <= 100 &&
            title == source.title.trimmingCharacters(in:.whitespacesAndNewlines)
        if showsChapterHeading {
            let heading = NSMutableParagraphStyle()
            heading.alignment = .center
            heading.lineSpacing = 4
            heading.paragraphSpacing = max(20,CGFloat(style.paragraph) + 12)
            heading.paragraphSpacingBefore = 12
            let headingFont = CTFontCreateCopyWithAttributes(font, min(42,size * 1.26), nil, nil)
            text.addAttributes([.font:headingFont,.paragraphStyle:heading],range:NSRange(location:0,length:title.utf16.count))
        }
        typesetter = CTFramesetterCreateWithAttributedString(text)
        box = CGPath(rect:CGRect(origin:.zero,size:request.size),transform:nil)
        var i = 0
        while i < text.length {
            if Task.isCancelled { throw CancellationError() }
            let frame = CTFramesetterCreateFrame(typesetter, CFRangeMake(i,0),box,nil)
            let range = CTFrameGetVisibleStringRange(frame)
            guard range.length > 0 else { throw ReaderError("阅读区域太小，请旋转设备或缩小字号。") }
            starts.append(i)
            i += range.length
        }
    }
    func index(_ place: Place) -> Int {
        let pos = rendered.location(place)
        return starts.lastIndex(where: { $0 <= pos }) ?? 0
    }
    func place(_ index: Int) -> Place { rendered.place(chapter:request.chapter,at:starts[index]) }
    func frame(_ index: Int) -> CTFrame { CTFramesetterCreateFrame(typesetter,CFRangeMake(starts[index],0),box,nil) }
}

private final class TextPage: UIView {
    var frameToDraw: CTFrame? { didSet { setNeedsDisplay() } }
    override func draw(_ rect: CGRect) {
        guard let frame = frameToDraw, let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x:0,y:bounds.height)
        context.scaleBy(x:1,y:-1)
        CTFrameDraw(frame,context)
        context.restoreGState()
    }
}
struct PaperView: UIViewRepresentable {
    let layout: PageLayout
    let page: Int
    func makeUIView(context: Context) -> UIView {
        let view = TextPage()
        view.isOpaque = false
        view.backgroundColor = .clear
        view.isAccessibilityElement = true
        return view
    }
    func updateUIView(_ view: UIView,context: Context) {
        guard let v = view as? TextPage, layout.starts.indices.contains(page) else { return }
        let frame = layout.frame(page)
        v.frameToDraw = frame
        let r = CTFrameGetVisibleStringRange(frame)
        v.accessibilityLabel = (layout.rendered.body as NSString).substring(with:NSRange(location:r.location,length:r.length))
    }
}

struct FontSample:UIViewRepresentable {
    var style:Typography
    var color:UIColor
    func makeUIView(context:Context) -> UIView {
        let v = TextPage()
        v.isOpaque = false
        v.backgroundColor = .clear
        v.isAccessibilityElement = true
        return v
    }
    var width:CGFloat
    var height:CGFloat
    func updateUIView(_ uiView:UIView,context:Context) {
        guard let v = uiView as? TextPage, width > 1 else { return }
        let sample = "风过山林，月光落在书页。\nShiyue 2026 · Aa 123 🍃"
        let p = NSMutableParagraphStyle()
        p.lineSpacing = style.line
        let text = NSAttributedString(string:sample,attributes:[.font:ReadingFont.font(style),.foregroundColor:color,.paragraphStyle:p])
        let frames = CTFramesetterCreateWithAttributedString(text)
        let rect = CGRect(x:0,y:0,width:width,height:height)
        v.frameToDraw = CTFramesetterCreateFrame(frames,CFRangeMake(0,0),CGPath(rect:rect,transform:nil),nil)
        v.accessibilityLabel = sample
    }
}
