import SwiftUI

private enum ReaderPanel: String, Identifiable {
    case index, style, clean, notes, edit, lookup, share, expand, narration
    var id: Self { self }
}

struct ReaderScreen: View {
    let entry: OpenBook
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var speaker = Narration()
    @State private var page = 0
    @State private var target = Place()
    @State private var layout: PageLayout?
    @State private var panel: ReaderPanel?
    @State private var controls = true
    @State private var sidebar = false
    @State private var toEnd = false
    @State private var explicitJump = false
    @State private var ready = false
    @State private var error = ""
    @State private var start: Date?
    @State private var remote: Place?
    @State private var history = [Place]()
    @State private var jumpID = 0
    @State private var scrollEnd = false
    @State private var selected:Passage?
    @State private var extended = NSRange()
    @State private var expanding:PageLayout?
    @State private var translate = false
    @State private var translationText = ""
    @State private var toast = ""
    @State private var pendingFocus:Passage?
    @State private var lengths:[Int] = []
    @State private var total = 0

    private var id: String { entry.id }
    private var chapters: [Chapter] { entry.doc.chapters }
    private var style: Typography { store.shelf.typography }
    private var rules: Cleanup { store.shelf.rules[id] ?? Cleanup() }
    private var ink: Color { Color(uiColor:style.paper.colors(dark:scheme == .dark).1) }
    private var mark: Mark? {
        guard let layout,layout.request.chapter == target.chapter else { return nil }
        return store.reading(id).visible.first {
            $0.place.chapter == target.chapter && layout.index($0.place) == page
        }
    }
    private var lastVisible:Int {
        guard let layout else { return 0 }
        return min(layout.count-1,page+layout.request.columns-1)
    }
    private var progress:Double {
        guard let layout, layout.request.chapter == target.chapter else { return store.reading(id).position?.fraction ?? 0 }
        let done = layout.request.scrolling ? (scrollEnd || layout.count == 1) : lastVisible == layout.count-1
        let ratio = done ? 1 : Double(layout.rendered.location(target))/Double(max(1,layout.attributed.length))
        return (Double(target.chapter) + ratio) / Double(max(1,chapters.count))
    }
    private var estimate:String {
        guard let layout, lengths.indices.contains(target.chapter) else { return "" }
        let this = max(0,layout.attributed.length - layout.rendered.location(target))
        let rest = max(0,total - lengths[target.chapter] + this)
        let minutes = max(1,(rest+399)/400)
        return minutes < 60 ? "约 \(minutes) 分钟" : "约 \(minutes/60) 小时 \(minutes%60) 分"
    }
    private var paper:Color { style.paper.colors(dark:scheme == .dark).0 }
    private var darkPaper:Bool { [.night,.black,.forest].contains(style.paper) }
    private var counting:Bool { ready && phase == .active && panel == nil && !translate }

    var body: some View {
        GeometryReader { bounds in
            let wide = bounds.size.width >= 900 && bounds.size.width > bounds.size.height
            let split = sidebar && wide && controls
            HStack(spacing:0) {
                VStack(spacing:0) {
                    if controls { header(wide:wide,split:split) }
                    if ready {
                        pages(window:bounds.size,split:split)
                    } else { Spacer() }
                    if controls { footer }
                }.foregroundStyle(ink).tint(ink)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                if split {
                    Divider()
                    NavigationStack {
                        NotebookView(bookID:id,go:openPassage)
                            .toolbar {
                                ToolbarItem(placement:.topBarLeading) {
                                    Button { sidebar = false } label: { Image(systemName:"xmark") }.accessibilityLabel("收起摘抄")
                                }
                            }
                    }.frame(width:min(380,max(308,bounds.size.width*0.32)))
                }
            }.frame(width:bounds.size.width,height:bounds.size.height)
        }
        .background { PaperBackground(theme:style.paper,base:paper).ignoresSafeArea() }
        .overlay(alignment:.bottom) { notification }
        .statusBarHidden(!controls)
        .persistentSystemOverlays(controls ? .automatic : .hidden)
        .preferredColorScheme(darkPaper ? .dark : (style.paper == .system ? nil : .light))
        .onAppear {
            guard !ready else { return }
            let saved = entry.doc.clamp(store.reading(id).position?.place ?? Place())
            if let focus = entry.focus {
                history = [saved]
                pendingFocus = focus
                explicitJump = true
                target = entry.doc.clamp(focus.start)
            } else { target = saved }
            ready = true
        }
        .task { await measureBook() }
        .onDisappear { recordTime(); start = nil; speaker.stop(); store.persist() }
        .onChange(of:counting,initial:true) { _, active in
            if active { start = Date() }
            else { recordTime(); start = nil; store.persist() }
        }
        .onChange(of:phase) { _, value in if value != .active { store.persist() } }
        .onChange(of:store.reading(id).position) { _, position in
            if let place = position?.place, place != target { remote = entry.doc.clamp(place); controls = true }
        }
        .onChange(of:speaker.cue) { _, cue in follow(cue) }
        .onChange(of:rules) { _,_ in speaker.stop() }
        .sheet(item:$panel,onDismiss:{ expanding = nil }) { current in sheet(current) }
        .systemTranslation($translate,text:translationText)
        .alert("朗读提示",isPresented:Binding(get:{speaker.failure != nil},set:{ if !$0 { speaker.failure = nil } })) {
            Button("好") {}
        } message: { Text(speaker.failure ?? "") }
    }

    @ViewBuilder private var notification:some View {
        if !toast.isEmpty {
            Text(toast).font(.callout.weight(.medium)).multilineTextAlignment(.center)
                .padding(.horizontal,18).padding(.vertical,12).background(.regularMaterial,in:Capsule())
                .padding(.horizontal).padding(.bottom,controls ? 90 : 20).allowsHitTesting(false)
                .task(id:toast) {
                    do { try await Task.sleep(for:.seconds(2)) } catch { return }
                    toast = ""
                }
        }
    }

    @ViewBuilder private func sheet(_ current:ReaderPanel) -> some View {
        switch current {
        case .style: NavigationStack { StylePanel(presented:true) }.presentationDetents([.medium,.large])
        case .clean: CleanupPanel(bookID:id,chapter:chapters[target.chapter],config:rules)
        case .index: IndexPanel(entry:entry,selected:target.chapter) { visit($0) }
        case .notes:
            NavigationStack {
                NotebookView(bookID:id) { item in panel = nil; openPassage(item) }
                    .toolbar { ToolbarItem(placement:.topBarLeading) { Button("完成") { panel = nil } } }
            }
        case .edit: if let selected { PassageEditor(draft:selected) }
        case .lookup: if let selected { LookupSheet(text:selected.quote) }
        case .share: if let selected { QuoteShare(passage:selected) }
        case .narration:
            NarrationSettings(speaker:speaker) { listen(from:target) }.presentationDetents([.medium,.large])
        case .expand:
            if let expanding {
                ExpandedPassage(book:entry.book, title:chapters[expanding.request.chapter].title,
                                layout:expanding, range:extended) { toast = "已存入摘抄本" }
            }
        }
    }

    private func pages(window:CGSize,split:Bool) -> some View {
        GeometryReader { proxy in
            let columns = (style.mode ?? .automatic).columns(width:window.width,height:window.height,sidebar:split)
            let gutter:CGFloat = columns == 2 ? max(36,style.margin*1.7) : 0
            let available = max(1,proxy.size.width - 2*style.margin - gutter)
            let width = min(824,floor(available/CGFloat(columns)))
            let size = CGSize(width:width,height:max(1,floor(proxy.size.height)-10))
            let request = PageRequest(chapter:target.chapter,size:size,style:style,cleanup:rules,dark:scheme == .dark,
                                      fontFiles:store.fontFiles.map(\.id),columns:columns)
            ZStack {
                // Margins and the gutter remain usable without intercepting UITextView touches.
                Color.clear.contentShape(Rectangle()).onTapGesture { point in
                    handleTap(point.x / max(1,proxy.size.width))
                }
                if !error.isEmpty {
                    Text(error).multilineTextAlignment(.center).padding()
                } else if let layout,layout.request == request,layout.starts.indices.contains(page) {
                    let notes = store.shelf.notebook.list(bookID:id,chapter:request.chapter)
                    let pair = columns == 2 && layout.count > 1
                    HStack(spacing:pair ? gutter : 0) {
                        column(layout,index:page,notes:notes,side:0,gutter:gutter,pair:pair)
                        if pair {
                            if page+1 < layout.count {
                                column(layout,index:page+1,notes:notes,side:1,gutter:gutter,pair:true)
                            } else {
                                Color.clear.frame(width:width,height:size.height).allowsHitTesting(false)
                            }
                        }
                    }.overlay {
                        if pair {
                            Rectangle().fill(ink.opacity(0.1)).frame(width:0.5).padding(.vertical,10).allowsHitTesting(false)
                        }
                    }
                } else { ProgressView() }
            }.frame(width:proxy.size.width,height:proxy.size.height)
                .accessibilityAction(named:"上一页") { turn(-1) }
                .accessibilityAction(named:"下一页") { turn(1) }
                .task(id:request) { await paginate(request) }
        }
    }
    private func column(_ layout:PageLayout,index:Int,notes:[Passage],side:Int,gutter:CGFloat,pair:Bool) -> some View {
        let size = layout.request.size
        let voice = speaker.cue
        let active = voice?.chapter == layout.request.chapter ? voice?.range : nil
        return SelectablePage(layout:layout,page:index,marks:notes,focus:target,jumpID:jumpID,speaking:active,
            tap:{ x in
                let point = x + CGFloat(side)*(size.width+gutter)
                let fraction = point / (pair ? size.width*2+gutter : size.width)
                handleTap(fraction)
            },turn:turn,scroll:{ index, end in
                guard layout === self.layout else { return }
                scrollEnd = end
                page = layout.page(at:index)
                target = layout.rendered.place(chapter:layout.request.chapter,at:index)
                savePosition()
            },action:{ command, range in handle(command,range:range,in:layout) })
            .frame(width:size.width,height:size.height)
    }

    private func handleTap(_ fraction:Double) {
        let amount = (style.taps ?? .edges).turn(fraction:fraction,edge:style.edgeWidth ?? 0.27)
        if amount != 0 { turn(amount) }
        else { withAnimation(reduceMotion ? nil : .easeInOut(duration:0.16)) { controls.toggle() } }
    }
    private var runningTitle:String {
        let headingOnPage = page == 0 && layout?.request.chapter == target.chapter && layout?.showsChapterHeading == true
        let raw = headingOnPage ? entry.book.title : chapters[target.chapter].title
        return raw.split(whereSeparator:\.isWhitespace).joined(separator:" ").nonempty(entry.book.title)
    }
    private func header(wide:Bool,split:Bool) -> some View {
        HStack(spacing:1) {
            Button { dismiss() } label: {
                Image(systemName:"chevron.down").frame(width:36,height:36)
                    .background(ink.opacity(0.065),in:Circle()).frame(width:44,height:44)
            }.accessibilityLabel("退出阅读")
            if !history.isEmpty {
                Button {
                    if let previous = history.popLast() { speaker.stop(); jump(previous) }
                } label: { Image(systemName:"arrow.uturn.backward").frame(width:40,height:44) }
                    .accessibilityLabel("返回跳转前位置")
            }
            VStack(spacing:1) {
                Text(runningTitle).font(.footnote.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier(chapters[target.chapter].title).foregroundStyle(ink.opacity(0.8))
                if let remote {
                    Button("跳到同步位置") { visit(remote); self.remote = nil }.font(.caption)
                }
            }.frame(maxWidth:.infinity)
            if speaker.playing {
                Button { speaker.toggle() } label: {
                    Image(systemName:speaker.paused ? "play.fill" : "pause.fill").frame(width:40,height:44)
                }.accessibilityLabel(speaker.paused ? "继续朗读" : "暂停朗读")
            }
            Button { if wide { sidebar.toggle() } else { panel = .notes } } label: {
                Image(systemName:wide ? "sidebar.right" : "highlighter").frame(width:44,height:44)
                    .foregroundStyle(split ? Color.readerAccent : ink)
            }.accessibilityLabel("本书摘抄")
            Button {
                if let layout,layout.request.chapter == target.chapter {
                    store.bookmark(id,mark?.place ?? (layout.request.scrolling ? target : layout.place(page)))
                }
            } label: {
                Image(systemName:mark == nil ? "bookmark" : "bookmark.fill")
                    .foregroundStyle(mark == nil ? ink : Color.readerAccent).frame(width:44,height:44)
            }.accessibilityLabel(mark == nil ? "添加书签" : "移除书签")
        }.font(.body.weight(.medium)).padding(.horizontal,12).frame(height:52)
    }
    private var footer:some View {
        VStack(spacing:6) {
            HStack(spacing:10) {
                if let layout {
                    let numbers = lastVisible == page ? "\(page+1)" : "\(page+1)–\(lastVisible+1)"
                    Text(numbers + " / \(layout.count)").accessibilityLabel("本节第 \(numbers) 页，共 \(layout.count) 页")
                }
                ProgressView(value:min(1,max(0,progress))).tint(ink.opacity(0.54))
                if !estimate.isEmpty { Text(estimate).fixedSize(horizontal:true,vertical:false) }
                Text(progress.formatted(.percent.precision(.fractionLength(1))))
            }.font(.caption2.monospacedDigit()).lineLimit(1).foregroundStyle(ink.opacity(0.67))
            HStack(spacing:0) {
                Button { turn(-1) } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }.accessibilityLabel("上一页")
                Spacer(minLength:0)
                Button { panel = .index } label: { Image(systemName:"list.bullet").frame(width:44,height:44) }.accessibilityLabel("目录、书签与搜索")
                Spacer(minLength:0)
                Button { panel = .style } label:{ Image(systemName:"textformat.size").frame(width:44,height:44) }.accessibilityLabel("排版")
                Spacer(minLength:0)
                Button { panel = .narration } label: {
                    Image(systemName:speaker.playing ? "waveform" : "speaker.wave.2").frame(width:44,height:44)
                }.accessibilityLabel("语音朗读")
                Spacer(minLength:0)
                Button { panel = .clean } label:{ Image(systemName:rules.active ? "wand.and.stars.inverse" : "wand.and.stars").frame(width:44,height:44) }.accessibilityLabel("净化")
                Spacer(minLength:0)
                Button { turn(1) } label:{ Image(systemName:"chevron.right").frame(width:44,height:44) }.accessibilityLabel("下一页")
            }.font(.body.weight(.medium)).padding(.horizontal,6)
                .background(ink.opacity(0.065),in:Capsule()).frame(maxWidth:480)
        }.padding(.horizontal,16).frame(maxWidth:1060).frame(minHeight:76)
    }

    private func paginate(_ request:PageRequest) async {
        guard request.size.width >= 80, request.size.height >= 55 else {
            error = "请放大阅读窗口或减小字号。"
            return
        }
        let source = chapters[request.chapter]
        error = ""
        do {
            let worker = Task.detached(priority:.userInitiated) { try PageLayout(request,source:source) }
            let next = try await withTaskCancellationHandler(operation:{ try await worker.value },onCancel:{ worker.cancel() })
            try Task.checkCancellation()
            try await next.paginate()
            try Task.checkCancellation()
            guard request.chapter == target.chapter else { return }
            layout = next
            if let pendingFocus {
                target = resolve(pendingFocus,in:next)
                self.pendingFocus = nil
            }
            if toEnd { target = next.place(next.count-1) }
            page = ReadingMode.firstPage(next.index(target),columns:request.columns)
            scrollEnd = toEnd
            toEnd = false
            if explicitJump || store.reading(id).position == nil { savePosition() }
            explicitJump = false
        } catch is CancellationError {}
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
    private func resolve(_ entry:Passage,in next:PageLayout) -> Place {
        guard let r = entry.range(in:next.rendered) else {
            toast = "当前净化规则下找不到完整选文，已定位到附近段落。"
            return self.entry.doc.clamp(entry.start)
        }
        return next.rendered.place(chapter:next.request.chapter,at:r.location)
    }
    private func openPassage(_ item:Passage) {
        if let layout, layout.request.chapter == item.start.chapter {
            visit(resolve(item,in:layout))
        } else { pendingFocus = item; visit(item.start) }
    }
    private func visit(_ p:Place) {
        speaker.stop()
        if p != target {
            history.append(target)
            if history.count > 32 { history.removeFirst() }
        }
        jump(p)
    }
    private func jump(_ place:Place,end:Bool = false) {
        let p = entry.doc.clamp(place)
        jumpID += 1
        scrollEnd = end
        if let layout,layout.request.chapter == p.chapter,target.chapter == p.chapter {
            target = end ? layout.place(layout.count-1) : p
            page = ReadingMode.firstPage(layout.index(target),columns:layout.request.columns)
            savePosition()
        } else {
            toEnd = end
            explicitJump = true
            target = p
        }
    }
    private func savePosition() {
        remote = nil
        recordTime()
        store.moved(id,target,progress)
    }
    private func turn(_ delta:Int) {
        guard let layout,layout.request.chapter == target.chapter else { return }
        if speaker.playing { speaker.stop() }
        let step = delta < 0 ? -1 : 1
        let n = page + step*layout.request.columns
        if abs(delta) == 1 && layout.starts.indices.contains(n) && !(step > 0 && scrollEnd && layout.request.scrolling) {
            jump(layout.place(n))
        } else if chapters.indices.contains(target.chapter+step) {
            jump(Place(chapter:target.chapter+step),end:step<0)
        } else {
            controls = true
            toast = step < 0 ? "已经是第一页" : "已经读到末尾"
        }
    }
    private func handle(_ command:SelectionAction,range:NSRange,in source:PageLayout) {
        guard let draft = Passage(book:entry.book,chapter:source.request.chapter,title:chapters[source.request.chapter].title,
                                  text:source.rendered,range:range) else { toast = "请选择正文中的文字"; return }
        selected = draft
        switch command {
        case .edit(let item): selected = item; panel = .edit
        case .note: panel = .edit
        case .lookup: panel = .lookup
        case .share: panel = .share
        case .listen: listen(from:draft.start)
        case .translate:
            if #available(iOS 17.4, *) {
                translationText = draft.quote
                translate = true
            } else { toast = "请使用系统选文菜单的翻译，或升级至 iOS 17.4。" }
        case .capture(let marking,let tint):
            var item = draft
            item.marking = marking
            item.tint = tint
            do {
                try store.editNotebook { try $0.save(item) }
                toast = "已存入摘抄本"
            } catch { toast = error.localizedDescription }
        case .expand:
            extended = range
            expanding = source
            panel = .expand
        }
    }
    private func listen(from place:Place) {
        controls = true
        speaker.start(document:entry.doc,at:place,cleanup:rules,minutes:UserDefaults.standard.integer(forKey:"speechSleep"))
    }
    private func follow(_ cue:Narration.Cue?) {
        guard let cue else { return }
        if let layout,layout.request.chapter == cue.chapter, target.chapter == cue.chapter {
            let i = layout.page(at:cue.range.location)
            if !layout.request.scrolling && i >= page && i <= lastVisible { return }
        }
        jump(cue.place)
    }
    private func recordTime() {
        guard let start else { return }
        let now = Date()
        let elapsed = max(0,Int(now.timeIntervalSince(start)))
        guard elapsed > 0 else { return }
        store.shelf.record(id,from:start,to:now)
        self.start = start.addingTimeInterval(Double(elapsed))
    }
    private func measureBook() async {
        let source = chapters
        let result = await Task.detached(priority:.utility) {
            var sum = 0
            return source.map { chapter in
                sum += chapter.lines.reduce(0) { $0 + $1.utf16.count + 1 }
                return sum
            }
        }.value
        guard !Task.isCancelled else { return }
        lengths = result
        total = result.last ?? 0
    }
}

// Own the range for the lifetime of this sheet. Persist it before dismissing,
// so a change of first responder or a reflow cannot invalidate the selection.
private struct ExpandedPassage:View {
    let book:Book
    let title:String
    let layout:PageLayout
    @State var range:NSRange
    let didSave:()->Void
    @EnvironmentObject private var store:Store
    @Environment(\.dismiss) private var dismiss
    @State private var editor:Passage?
    @State private var translating = false
    @State private var translationText = ""
    @State private var problem = ""

    private var valid:Bool {
        range.location >= 0 && range.location < layout.attributed.length &&
            range.length > 0 && range.length <= layout.attributed.length - range.location
    }
    private func withSelection(_ perform:(Passage)->Void) {
        guard valid, let item = Passage(book:book,chapter:layout.request.chapter,title:title,
                                        text:layout.rendered,range:range) else {
            problem = "请选择正文中的文字。"
            return
        }
        perform(item)
    }
    private func advance() {
        guard valid else { return }
        let page = layout.page(at:NSMaxRange(range)-1)
        let end = NSMaxRange(layout.range(min(page+1,layout.count-1)))
        guard end > range.location else { return }
        range = NSRange(location:range.location,length:end-range.location)
    }
    private func capture() {
        withSelection { item in
            do {
                try store.editNotebook { try $0.save(item) }
                didSave()
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
    var body:some View {
        if let editor {
            PassageEditor(draft:editor)
        } else {
            NavigationStack {
                VStack(spacing:0) {
                    ExtendedSelection(layout:layout,range:$range)
                    Divider()
                    HStack(spacing:14) {
                        Button("延至下页",action:advance)
                            .disabled(!valid || NSMaxRange(range) >= layout.attributed.length)
                        Spacer(minLength:0)
                        Button("笔记") { withSelection { editor = $0 } }
                        if #available(iOS 17.4, *) {
                            Button("翻译") { withSelection { translationText = $0.quote; translating = true } }
                        }
                        Button("摘抄",action:capture)
                            .accessibilityIdentifier("reader.saveExpanded")
                            .buttonStyle(.borderedProminent)
                    }.padding().disabled(!valid)
                }
                .navigationTitle("跨页选文").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } } }
                .alert("无法处理选文",isPresented:Binding(get:{ !problem.isEmpty },set:{ if !$0 { problem = "" } })) {
                    Button("好") {}
                } message: { Text(problem) }
                .systemTranslation($translating,text:translationText)
            }.presentationDetents([.large])
        }
    }
}
