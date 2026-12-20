import SwiftUI
import UIKit
import Translation

extension Tint {
    var color: UIColor {
        switch self {
        case .yellow: return .systemYellow
        case .mint: return .systemGreen
        case .rose: return .systemPink
        case .lilac: return .systemPurple
        case .blue: return .systemBlue
        }
    }
}

enum SelectionAction {
    case capture(Marking,Tint), edit(Passage), note, lookup, translate, listen, share, expand
}

struct LookupSheet: UIViewControllerRepresentable {
    let text:String
    func makeUIViewController(context:Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term:text)
    }
    func updateUIViewController(_ view:UIReferenceLibraryViewController,context:Context) {}
}

extension View {
    @ViewBuilder func systemTranslation(_ showing:Binding<Bool>,text:String) -> some View {
        if #available(iOS 17.4, *) {
            self.translationPresentation(isPresented:showing,text:text)
        } else { self }
    }
}

private final class InkLayoutManager: NSLayoutManager {
    static let wave = NSAttributedString.Key("ShiyueWave")
    override func drawBackground(forGlyphRange glyphsToShow:NSRange,at origin:CGPoint) {
        super.drawBackground(forGlyphRange:glyphsToShow,at:origin)
        guard let storage = textStorage, let box = textContainers.first else { return }
        let chars = characterRange(forGlyphRange:glyphsToShow,actualGlyphRange:nil)
        storage.enumerateAttribute(Self.wave,in:chars) { value, range, _ in
            guard let ink = value as? UIColor else { return }
            let glyphs = self.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
            self.enumerateEnclosingRects(forGlyphRange:glyphs,withinSelectedGlyphRange:NSRange(location:NSNotFound,length:0),in:box) { rect,_ in
                let path = UIBezierPath()
                let baseline = rect.maxY + origin.y - 2
                var x = rect.minX + origin.x
                let end = rect.maxX + origin.x
                path.move(to:CGPoint(x:x,y:baseline))
                var direction:CGFloat = 1
                while x < end {
                    let next = min(end,x+3.5)
                    path.addQuadCurve(to:CGPoint(x:next,y:baseline),controlPoint:CGPoint(x:(x+next)/2,y:baseline+direction*2.8))
                    direction = -direction
                    x = next
                }
                ink.setStroke()
                path.lineWidth = 1.35
                path.stroke()
            }
        }
    }
}

// One native text view per page. Keep its content stable during selection and
// let UIKit handle grabbers, magnification, dictation menus and accessibility.
struct SelectablePage: UIViewRepresentable {
    let layout:PageLayout
    let page:Int
    let marks:[Passage]
    let focus:Place
    let jumpID:Int
    let speaking:NSRange?
    let tap:(CGFloat) -> Void
    let turn:(Int) -> Void
    let scroll:(Int,Bool) -> Void
    let action:(SelectionAction,NSRange) -> Void
    private var scrolling:Bool { layout.request.scrolling }
    private var source:NSRange {
        scrolling ? NSRange(location:0,length:layout.attributed.length) : layout.range(page)
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func sizeThatFits(_ proposal:ProposedViewSize,uiView:UITextView,context:Context) -> CGSize? {
        layout.request.size
    }
    static func readerView(size:CGSize) -> UITextView {
        let storage = NSTextStorage()
        let manager = InkLayoutManager()
        storage.addLayoutManager(manager)
        let box = NSTextContainer(size:CGSize(width:size.width,height:.greatestFiniteMagnitude))
        box.lineFragmentPadding = 0
        // An unscrollable UITextView advertises its unwrapped text as an intrinsic width.
        // Lock the TextKit column to exactly the same width used to measure page breaks.
        box.widthTracksTextView = false
        box.heightTracksTextView = false
        manager.addTextContainer(box)
        let view = UITextView(frame:CGRect(origin:.zero,size:size),textContainer:box)
        view.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        view.setContentCompressionResistancePriority(.defaultLow,for:.vertical)
        view.isScrollEnabled = true
        view.isEditable = false
        view.isSelectable = true
        view.textContainerInset = .zero
        view.contentInsetAdjustmentBehavior = .never
        view.backgroundColor = .clear
        view.tintColor = UIColor(Color.readerAccent)
        view.scrollsToTop = false
        view.showsHorizontalScrollIndicator = false
        return view
    }

    /// Return only text whose entire line box fits above the footer. TextKit
    /// can assign glyphs to a finite container even if the last line overflows.
    static func visibleLength(_ view:UITextView,height:CGFloat) -> Int {
        view.layoutIfNeeded()
        let manager = view.layoutManager
        manager.ensureLayout(for:view.textContainer)
        let glyphs = manager.glyphRange(for:view.textContainer)
        var visible = 0
        let limit = floor(height) - 3
        manager.enumerateLineFragments(forGlyphRange:glyphs) { rect,used,_,run,stop in
            let bounds = manager.boundingRect(forGlyphRange:run,in:view.textContainer)
            if ceil(max(rect.maxY,used.maxY,bounds.maxY)) > limit {
                stop.pointee = true
                return
            }
            visible = NSMaxRange(manager.characterRange(forGlyphRange:run,actualGlyphRange:nil))
        }
        return min(visible,view.textStorage.length)
    }
    func makeUIView(context:Context) -> UITextView {
        let view = Self.readerView(size:layout.request.size)
        view.delegate = context.coordinator
        context.coordinator.install(on:view)
        return view
    }
    func updateUIView(_ view:UITextView,context:Context) {
        let c = context.coordinator
        let changed = c.layout !== layout || c.displayed != source
        let refresh = changed || c.owner.marks != marks || c.owner.speaking != speaking
        let reposition = changed || c.owner.jumpID != jumpID
        c.owner = self
        c.layout = layout
        c.displayed = source
        view.accessibilityIdentifier = "reader.page.\(scrolling ? 0 : page)"
        if refresh {
            let size = CGSize(width:layout.request.size.width,height:CGFloat.greatestFiniteMagnitude)
            if view.textContainer.size != size { view.textContainer.size = size }
            let fragment = layout.fragment(source)
            c.links.removeAll()
            for mark in marks.reversed() where mark.marking != .plain {
                guard let full = mark.range(in:layout.rendered) else { continue }
                let intersection = NSIntersectionRange(full,source)
                guard intersection.length > 0 else { continue }
                let slice = NSRange(location:intersection.location-source.location,length:intersection.length)
                c.links.append((slice,mark))
                let ink = mark.tint.color
                switch mark.marking {
                case .highlight: fragment.addAttribute(.backgroundColor,value:ink.withAlphaComponent(0.34),range:slice)
                case .line: fragment.addAttributes([.underlineStyle:NSUnderlineStyle.single.rawValue,.underlineColor:ink],range:slice)
                case .wave: fragment.addAttribute(InkLayoutManager.wave,value:ink,range:slice)
                case .plain: break
                }
            }
            if let speaking {
                let part = NSIntersectionRange(speaking,source)
                if part.length > 0 {
                    fragment.addAttribute(.backgroundColor,value:UIColor.systemTeal.withAlphaComponent(0.2),
                                          range:NSRange(location:part.location-source.location,length:part.length))
                }
            }
            let previous = view.selectedRange
            let point = view.contentOffset
            view.attributedText = fragment
            view.alwaysBounceVertical = scrolling
            view.showsVerticalScrollIndicator = scrolling
            view.layoutManager.ensureLayout(for:view.textContainer)
            #if DEBUG
            if !scrolling && Self.visibleLength(view,height:layout.request.size.height) < fragment.length {
                view.accessibilityIdentifier = "reader.overflow"
            }
            #endif
            view.bounces = scrolling
            view.isDirectionalLockEnabled = true
            if !changed, previous.length > 0, NSMaxRange(previous) <= fragment.length { view.selectedRange = previous }
            else { view.selectedRange = NSRange(location:0,length:0) }
            view.setContentOffset(changed ? .zero : point,animated:false)
        }
        if scrolling && reposition {
            let index = min(layout.attributed.length-1,layout.rendered.location(focus))
            view.layoutIfNeeded()
            let glyph = view.layoutManager.glyphIndexForCharacter(at:index)
            let line = view.layoutManager.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil)
            let maxY = max(0,view.layoutManager.usedRect(for:view.textContainer).maxY - layout.request.size.height)
            view.setContentOffset(CGPoint(x:0,y:min(maxY,max(0,line.minY))),animated:false)
        }
    }
    final class Coordinator:NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var owner:SelectablePage
        weak var layout:PageLayout?
        var displayed = NSRange()
        var links:[(NSRange,Passage)] = []
        private weak var textView:UITextView?
        private var lastSelection = Date.distantPast
        private var tracking = false
        init(_ parent:SelectablePage) { owner = parent }
        func install(on view:UITextView) {
            textView = view
            let touch = UITapGestureRecognizer(target:self,action:#selector(tapped(_:)))
            touch.cancelsTouchesInView = false
            touch.delegate = self
            view.addGestureRecognizer(touch)
            for direction:UISwipeGestureRecognizer.Direction in [.left,.right] {
                let pan = UISwipeGestureRecognizer(target:self,action:#selector(swiped(_:)))
                pan.direction = direction
                pan.delegate = self
                view.addGestureRecognizer(pan)
            }
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer) -> Bool { true }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,shouldReceive touch:UITouch) -> Bool {
            // A tap that dismisses the system menu must not turn a page.
            guard free else { return false }
            return true
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer is UISwipeGestureRecognizer && owner.layout.request.style.swipe == false { return false }
            return free
        }
        private var free:Bool {
            textView?.selectedRange.length == 0 && Date().timeIntervalSince(lastSelection) > 0.32
        }
        func textViewDidChangeSelection(_ textView:UITextView) {
            if textView.selectedRange.length > 0 { lastSelection = Date() }
        }
        @objc func tapped(_ tap:UITapGestureRecognizer) {
            guard free,let view = textView else { return }
            let point = tap.location(in:view)
            let i = view.layoutManager.characterIndex(for:point,in:view.textContainer,fractionOfDistanceBetweenInsertionPoints:nil)
            if let (range,mark) = links.last(where:{ NSLocationInRange(i,$0.0) }) {
                let glyph = view.layoutManager.glyphRange(forCharacterRange:NSRange(location:i,length:1),actualCharacterRange:nil)
                if view.layoutManager.boundingRect(forGlyphRange:glyph,in:view.textContainer).insetBy(dx:-3,dy:-4).contains(point) {
                    owner.action(.edit(mark),NSRange(location:displayed.location+range.location,length:range.length))
                    return
                }
            }
            owner.tap(point.x)
        }
        @objc func swiped(_ swipe:UISwipeGestureRecognizer) {
            guard free else { return }
            let sign = owner.layout.request.style.reversedSwipe == true ? -1 : 1
            owner.turn((swipe.direction == .left ? 1 : -1) * sign)
        }
        func textView(_ textView:UITextView,editMenuForTextIn range:NSRange,suggestedActions:[UIMenuElement]) -> UIMenu? {
            guard range.length > 0, NSMaxRange(range) <= displayed.length else { return nil }
            let whole = NSRange(location:displayed.location+range.location,length:range.length)
            let send = owner.action
            func item(_ name:String,_ icon:String,_ command:SelectionAction) -> UIAction {
                UIAction(title:name,image:UIImage(systemName:icon)) { [weak textView] _ in
                    textView?.selectedRange = NSRange(location:range.location,length:0)
                    send(command,whole)
                }
            }
            let colors = Tint.allCases.map { shade in
                item(shade.rawValue + "色","highlighter",.capture(.highlight,shade))
            }
            let lines = UIMenu(title:"标记",image:UIImage(systemName:"highlighter"),children:
                colors + [item("下划线","underline",.capture(.line,.mint)),item("波浪线","waveform.path",.capture(.wave,.rose))])
            let copy = UIAction(title:"复制",image:UIImage(systemName:"doc.on.doc")) { [weak textView] _ in
                guard let textView else { return }
                UIPasteboard.general.string = (textView.text as NSString).substring(with:range)
                textView.selectedRange = NSRange(location:0,length:0)
            }
            var actions:[UIMenuElement] = [item("摘抄","bookmark",.capture(.highlight,.yellow)),item("笔记","square.and.pencil",.note)]
            if #available(iOS 17.4, *) { actions.append(item("翻译","translate",.translate)) }
            actions += [copy,lines]
            if !owner.scrolling && owner.layout.count > 1 { actions.append(item("跨页选文","book.pages",.expand)) }
            actions += [item("查询","character.book.closed",.lookup),item("从这里朗读","speaker.wave.2",.listen),
                        item("分享卡片","square.and.arrow.up",.share)]
            if #unavailable(iOS 17.4) { actions += suggestedActions }
            return UIMenu(children:actions)
        }
        func scrollViewWillBeginDragging(_ scrollView:UIScrollView) {
            tracking = owner.scrolling && free
        }
        func scrollViewDidEndDragging(_ scrollView:UIScrollView,willDecelerate decelerate:Bool) {
            guard tracking, free else { tracking = false; return }
            let top = scrollView.contentOffset.y
            let bottom = max(0,scrollView.contentSize.height-scrollView.bounds.height)
            if top < -55 || top > bottom+55 {
                tracking = false
                owner.turn(top < 0 ? -2 : 2)
            } else if !decelerate { reportScroll() }
        }
        func scrollViewDidEndDecelerating(_ scrollView:UIScrollView) { reportScroll() }
        private func reportScroll() {
            guard tracking, let view = textView, free else { return }
            tracking = false
            let y = max(0,view.contentOffset.y)
            let index = view.layoutManager.characterIndex(for:CGPoint(x:1,y:y+4),in:view.textContainer,fractionOfDistanceBetweenInsertionPoints:nil)
            owner.scroll(min(max(0,index),max(0,displayed.length-1)),y+view.bounds.height >= view.contentSize.height-3)
        }
    }
}

// A single selectable chapter lets either handle move beyond a page boundary.
struct ExtendedSelection: UIViewRepresentable {
    let layout:PageLayout
    @Binding var range:NSRange
    func makeCoordinator() -> Observer { Observer($range) }
    func makeUIView(context:Context) -> UITextView {
        let text = UITextView(usingTextLayoutManager:false)
        text.isEditable = false
        text.isSelectable = true
        text.textContainerInset = UIEdgeInsets(top:20,left:16,bottom:40,right:16)
        text.backgroundColor = UIColor(layout.request.style.paper.colors(dark:layout.request.dark).0)
        text.attributedText = layout.attributed
        text.selectedRange = range
        text.delegate = context.coordinator
        DispatchQueue.main.async { [weak text] in
            text?.becomeFirstResponder()
            if let text { text.scrollRangeToVisible(text.selectedRange) }
        }
        return text
    }
    func updateUIView(_ view:UITextView,context:Context) {
        if view.selectedRange != range {
            view.selectedRange = range
            view.scrollRangeToVisible(NSRange(location:max(0,NSMaxRange(range)-1),length:1))
        }
    }
    final class Observer:NSObject,UITextViewDelegate {
        var selected:Binding<NSRange>
        init(_ selection:Binding<NSRange>) { selected = selection }
        func textViewDidChangeSelection(_ textView:UITextView) {
            if selected.wrappedValue != textView.selectedRange { selected.wrappedValue = textView.selectedRange }
        }
    }
}
