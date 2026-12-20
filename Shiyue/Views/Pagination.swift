import SwiftUI
import CoreText

extension Paper {
    func colors(dark: Bool) -> (Color, UIColor) {
        switch self {
        case .system: return dark ? Paper.night.colors(dark:true) : (.white,UIColor(white:0.13,alpha:1))
        case .ivory: return (Color(red:0.975,green:0.95,blue:0.885),UIColor(red:0.21,green:0.18,blue:0.13,alpha:1))
        case .leaf: return (Color(red:0.88,green:0.93,blue:0.875),UIColor(red:0.12,green:0.22,blue:0.16,alpha:1))
        case .paper: return (Color(red:0.967,green:0.964,blue:0.947),UIColor(white:0.16,alpha:1))
        case .parchment: return (Color(red:0.92,green:0.85,blue:0.70),UIColor(red:0.24,green:0.16,blue:0.10,alpha:1))
        case .forest: return (Color(red:0.055,green:0.15,blue:0.13),UIColor(red:0.78,green:0.86,blue:0.78,alpha:1))
        case .black: return (.black,UIColor(white:0.78,alpha:1))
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
    var columns = 1
    var scrolling: Bool { style.mode == .scroll }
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
    let attributed: NSAttributedString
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
        p.firstLineHeadIndent = style.indent ? size * CGFloat(style.indentUnits ?? 2) : 0
        p.lineBreakMode = .byWordWrapping
        let ink = style.paper.colors(dark:request.dark).1
        let text = NSMutableAttributedString(string:rendered.body,attributes:[.font:font,.paragraphStyle:p,.foregroundColor:ink])
        switch style.stroke ?? .normal {
        case .normal: break
        case .medium: text.addAttribute(.strokeWidth,value:-1.15,range:NSRange(location:0,length:text.length))
        case .bold: text.addAttribute(.strokeWidth,value:-2.4,range:NSRange(location:0,length:text.length))
        }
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
        attributed = NSAttributedString(attributedString:text)

    }

    // Measure in the actual selectable view. A small look-ahead keeps the cost
    // linear in chapter length. The buffer limit is never used as a page break.
    @MainActor func paginate() async throws {
        let probe = SelectablePage.readerView(size:request.size)
        let string = attributed.string as NSString
        var cursor = 0
        var buffer = 1800
        var pages = [Int]()
        while cursor < string.length {
            try Task.checkCancellation()
            let end = min(string.length,cursor+buffer)
            let upper = NSMaxRange(string.rangeOfComposedCharacterSequence(at:end-1))
            let chunk = NSRange(location:cursor,length:upper-cursor)
            probe.attributedText = fragment(chunk)
            var shown = SelectablePage.visibleLength(probe,height:request.size.height)
            if shown == chunk.length && upper < string.length {
                buffer *= 2
                continue
            }
            // Recheck the final slice. Removing the following text can change
            // line breaking, punctuation placement and paragraph shaping.
            while shown > 0 && shown < chunk.length {
                probe.attributedText = fragment(NSRange(location:cursor,length:shown))
                let fit = SelectablePage.visibleLength(probe,height:request.size.height)
                if fit >= shown { break }
                shown = fit
            }
            guard shown > 0 else { throw ReaderError("阅读区域太小，请放大窗口或缩小字号。") }
            pages.append(cursor)
            cursor += shown
            buffer = max(200,shown+max(96,shown/3))
            if pages.count.isMultiple(of:4) { await Task.yield() }
        }
        starts = pages
    }
    func index(_ place: Place) -> Int { page(at:rendered.location(place)) }
    func page(at location:Int) -> Int { starts.lastIndex(where:{ $0 <= location }) ?? 0 }
    func place(_ index:Int) -> Place { rendered.place(chapter:request.chapter,at:starts[index]) }
    func range(_ page:Int) -> NSRange {
        let end = page+1 < count ? starts[page+1] : attributed.length
        return NSRange(location:starts[page],length:end-starts[page])
    }
    func fragment(_ range:NSRange) -> NSMutableAttributedString {
        let piece = NSMutableAttributedString(attributedString:attributed.attributedSubstring(from:range))
        if range.location > 0, (rendered.body as NSString).character(at:range.location-1) != 10,
           let style = piece.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle,
           let continuation = style.mutableCopy() as? NSMutableParagraphStyle {
            continuation.firstLineHeadIndent = 0
            continuation.paragraphSpacingBefore = 0
            let paragraph = (piece.string as NSString).paragraphRange(for:NSRange(location:0,length:0))
            piece.addAttribute(.paragraphStyle,value:continuation,range:paragraph)
        }
        return piece
    }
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

// Cache one tiny, low-contrast fibre tile. No effects or work on every turn.
struct PaperBackground:View {
    let theme:Paper
    let base:Color
    private static let grain:UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size:CGSize(width:96,height:96),format:format).image { context in
            let cg = context.cgContext
            for _ in 0..<5200 {
                let x = CGFloat.random(in:0..<96)
                let y = CGFloat.random(in:0..<96)
                cg.setFillColor(UIColor(white:Bool.random() ? 0 : 1,alpha:CGFloat.random(in:0.018...0.075)).cgColor)
                cg.fill(CGRect(x:x,y:y,width:CGFloat.random(in:0.3...1.55),height:0.5))
            }
        }
    }()
    var body:some View {
        base.overlay {
            if theme == .paper || theme == .parchment {
                Image(uiImage:Self.grain).resizable(resizingMode:.tile)
                    .opacity(theme == .paper ? 0.6 : 0.95).accessibilityHidden(true)
            }
        }.allowsHitTesting(false)
    }
}
