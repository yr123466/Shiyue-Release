import SwiftUI

private enum ReaderPanel: String, Identifiable {
    case index, style, clean
    var id: Self { self }
}

struct ReaderScreen: View {
    let entry: OpenBook
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var page = 0
    @State private var target = Place()
    @State private var layout: PageLayout?
    @State private var panel: ReaderPanel?
    @State private var controls = true
    @State private var toEnd = false
    @State private var explicitJump = false
    @State private var ready = false
    @State private var error = ""
    @State private var start: Date?
    @State private var remote: Place?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var id: String { entry.id }
    private var chapters: [Chapter] { entry.doc.chapters }
    private var style: Typography { store.shelf.typography }
    private var rules: Cleanup { store.shelf.rules[id] ?? Cleanup() }
    private var ink: Color { Color(uiColor:style.paper.colors(dark:scheme == .dark).1) }
    private var mark: Mark? {
        guard let layout else { return nil }
        return store.reading(id).visible.first { $0.place.chapter == layout.request.chapter && layout.index($0.place) == page }
    }
    private var progress: Double {
        guard let layout else { return 0 }
        let position = page == layout.count-1 && target.chapter == chapters.count-1 ? 1 : Double(page)/Double(layout.count)
        return (Double(target.chapter) + position) / Double(chapters.count)
    }
    var body: some View {
        VStack(spacing:0) {
            header
            if ready {
                GeometryReader { proxy in
                    let size = CGSize(width:floor(proxy.size.width),height:floor(proxy.size.height))
                    let request = PageRequest(chapter:target.chapter,size:size,style:style,cleanup:rules,dark:scheme == .dark,fontFiles:store.fontFiles.map(\.id))
                    ZStack {
                        if !error.isEmpty {
                            Text(error).multilineTextAlignment(.center)
                        } else if let layout, layout.request == request {
                            PaperView(layout:layout,page:page).id("\(target.chapter):\(page)")
                                .transition(.opacity)
                        } else { ProgressView() }
                    }.frame(width:size.width,height:size.height)
                        .contentShape(Rectangle())
                        .onTapGesture { pt in
                            if pt.x < size.width * 0.27 { turn(-1) }
                            else if pt.x > size.width * 0.73 { turn(1) }
                            else { withAnimation(reduceMotion ? nil : .easeInOut(duration:0.18)) { controls.toggle() } }
                        }
                        .gesture(DragGesture(minimumDistance:22).onEnded { value in
                            if abs(value.translation.width) > abs(value.translation.height) {
                                turn(value.translation.width > 0 ? -1 : 1)
                            }
                        })
                        .accessibilityAction(named:"上一页") { turn(-1) }
                        .accessibilityAction(named:"下一页") { turn(1) }
                        .task(id:request) { await paginate(request) }
                }.frame(maxWidth:720).padding(.horizontal,style.margin)
            } else { Spacer() }
            footer
        }
        .background(style.paper.colors(dark:scheme == .dark).0.ignoresSafeArea())
        .foregroundStyle(ink).tint(ink)
        .statusBarHidden(!controls)
        .preferredColorScheme(style.paper == .night ? .dark : (style.paper == .system ? nil : .light))
        .onAppear {
            target = entry.doc.clamp(store.reading(id).position?.place ?? Place())
            ready = true
            start = Date()
        }
        .onDisappear { recordTime(); store.persist() }
        .onChange(of:phase) { _, value in
            if value == .active { start = Date() } else { recordTime(); start = nil; store.persist() }
        }
        .onChange(of:panel) { _, value in
            if value != nil { recordTime(); start = nil } else { start = Date() }
        }
        .onChange(of:store.reading(id).position) { _, position in
            if let place = position?.place, place != target { remote = entry.doc.clamp(place); controls = true }
        }
        .sheet(item:$panel) { current in
            switch current {
            case .style: NavigationStack { StylePanel(presented:true) }.presentationDetents([.medium,.large])
            case .clean: CleanupPanel(bookID:id,chapter:chapters[target.chapter],config:rules)
            case .index:
                IndexPanel(entry:entry,selected:target.chapter) { place in jump(place) }
            }
        }
    }
    private var runningTitle:String {
        if page == 0, let layout,layout.request.chapter == target.chapter,layout.showsChapterHeading {
            return entry.book.title
        }
        return chapters[target.chapter].title
    }
    private var header:some View {
        HStack(spacing:8) {
            if controls {
                Button { dismiss() } label: {
                    Image(systemName:"chevron.down").font(.subheadline.bold()).frame(width:36,height:36)
                        .background(ink.opacity(0.065),in:Circle()).frame(width:44,height:44)
                }.accessibilityLabel("退出阅读")
            } else { Color.clear.frame(width:44,height:1) }
            VStack(spacing:2) {
                Text(runningTitle).font(.footnote.weight(.medium)).lineLimit(1)
                    .accessibilityIdentifier(chapters[target.chapter].title)
                    .foregroundStyle(ink.opacity(controls ? 0.8 : 0.5))
                if let remote {
                    Button("跳到同步位置") { jump(remote); self.remote = nil }.font(.caption)
                }
            }.frame(maxWidth:.infinity)
            if controls || mark != nil {
                Button {
                    if let layout { store.bookmark(id,mark?.place ?? layout.place(page)) }
                } label: {
                    Image(systemName:mark == nil ? "bookmark" : "bookmark.fill")
                        .font(.body.weight(.medium)).foregroundStyle(mark == nil ? ink : Color.readerAccent)
                        .frame(width:44,height:44)
                }.accessibilityLabel(mark == nil ? "添加书签" : "移除书签")
            } else { Color.clear.frame(width:44,height:1) }
        }.padding(.horizontal,12).frame(maxWidth:760).frame(height:54)
    }
    private var footer:some View {
        VStack(spacing:8) {
            HStack(spacing:12) {
                if let layout { Text("\(page+1) / \(layout.count)").accessibilityLabel("本节第 \(page+1) 页，共 \(layout.count) 页") }
                if controls {
                    ProgressView(value:min(1,max(0,progress))).tint(ink.opacity(0.64))
                } else { Spacer() }
                Text(progress.formatted(.percent.precision(.fractionLength(1))))
            }.font(.caption2.monospacedDigit()).foregroundStyle(ink.opacity(0.65)).padding(.horizontal,6)
            if controls {
                HStack(spacing:0) {
                    Button { turn(-1) } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }.accessibilityLabel("上一页")
                    Spacer(minLength:0)
                    Button { panel = .index } label: { Image(systemName:"list.bullet").frame(width:44,height:44) }.accessibilityLabel("目录、书签与搜索")
                    Spacer(minLength:0)
                    Button { panel = .style } label:{ Image(systemName:"textformat.size").frame(width:44,height:44) }.accessibilityLabel("排版")
                    Spacer(minLength:0)
                    Button { panel = .clean } label:{ Image(systemName:rules.active ? "wand.and.stars.inverse" : "wand.and.stars").frame(width:44,height:44) }.accessibilityLabel("净化")
                    Spacer(minLength:0)
                    Button { turn(1) } label:{ Image(systemName:"chevron.right").frame(width:44,height:44) }.accessibilityLabel("下一页")
                }.font(.body.weight(.medium)).padding(.horizontal,8)
                    .background(ink.opacity(0.065),in:Capsule()).frame(maxWidth:460)
            }
        }.padding(.horizontal,20).frame(maxWidth:760).frame(height:78)
    }
    private func paginate(_ request: PageRequest) async {
        guard request.size.width >= 80, request.size.height >= 55 else { return }
        let source = chapters[request.chapter]
        error = ""
        do {
            let next = try await Task.detached(priority:.userInitiated) { try PageLayout(request,source:source) }.value
            try Task.checkCancellation()
            layout = next
            page = toEnd ? next.count-1 : next.index(target)
            toEnd = false
            if explicitJump || store.reading(id).position == nil {
                target = next.place(page)
                store.moved(id,target,progress)
            }
            explicitJump = false
        } catch is CancellationError { }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
    private func jump(_ place:Place,end:Bool = false) {
        let p = entry.doc.clamp(place)
        if let layout, layout.request.chapter == p.chapter, target.chapter == p.chapter {
            select(end ? layout.count-1 : layout.index(p))
        } else {
            toEnd = end
            explicitJump = true
            target = p
        }
    }
    private func select(_ n:Int) {
        guard let layout, layout.starts.indices.contains(n) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration:0.12)) { page = n }
        target = layout.place(n)
        remote = nil
        recordTime()
        store.moved(id,target,progress)
    }
    private func turn(_ delta:Int) {
        guard let layout, layout.request.chapter == target.chapter else { return }
        if layout.starts.indices.contains(page+delta) { select(page+delta) }
        else if chapters.indices.contains(target.chapter+delta) { jump(Place(chapter:target.chapter+delta),end:delta<0) }
        else { controls = true }
    }
    private func recordTime() {
        guard let date = start else { return }
        let now = Date()
        let seconds = min(1800,Int(now.timeIntervalSince(date)))
        if seconds > 0 {
            store.shelf.seconds[Shelf.day(now),default:0] += seconds
            start = now
        }
    }
}
