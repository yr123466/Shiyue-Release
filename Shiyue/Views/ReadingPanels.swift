import SwiftUI
import UniformTypeIdentifiers

struct StylePanel: View {
    var presented = false
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) private var scheme
    private var typeControls:some View {
        HStack(spacing:18) {
            Button { store.shelf.typography.size = max(14,store.shelf.typography.size-1) } label: {
                Text("A").font(.system(size:16,weight:.medium,design:.serif)).frame(width:42,height:40)
            }.accessibilityLabel("减小字号")
            Slider(value:$store.shelf.typography.size,in:14...34,step:1).accessibilityLabel("字号")
            Button { store.shelf.typography.size = min(34,store.shelf.typography.size+1) } label: {
                Text("A").font(.system(size:26,weight:.medium,design:.serif)).frame(width:42,height:40)
            }.accessibilityLabel("放大字号")
        }.buttonStyle(.borderless)
    }
    private var papers:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:4),spacing:12) {
            ForEach(Paper.allCases,id:\.self) { paper in
                let pair = paper.colors(dark:scheme == .dark)
                let current = store.shelf.typography.paper == paper
                Button {
                    store.shelf.typography.paper = paper
                } label: {
                    VStack(spacing:7) {
                        Text("文").font(.system(.title3,design:.serif,weight:.medium)).foregroundStyle(Color(uiColor:pair.1))
                            .frame(maxWidth:.infinity,minHeight:52).background(pair.0,in:RoundedRectangle(cornerRadius:12))
                            .overlay { RoundedRectangle(cornerRadius:12).strokeBorder(current ? Color.readerAccent : Color.primary.opacity(0.14),lineWidth:current ? 2 : 0.5) }
                        Text(paper.rawValue).font(.caption).foregroundStyle(current ? Color.readerAccent : .primary)
                    }
                }.buttonStyle(.plain).accessibilityLabel(paper.rawValue).accessibilityAddTraits(current ? .isSelected : [])
            }
        }.padding(.vertical,5)
    }
    var body: some View {
        Form {
            Section {
                typeControls
                NavigationLink {
                    FontSettings()
                } label: {
                    LabeledContent("字体与回退",value:ReadingFont.title(store.shelf.typography.orderedFonts[0]))
                }
                Picker("字重",selection:option(\.stroke,.normal)) {
                    ForEach(Stroke.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                papers
            }
            Section {
                Picker("翻阅方式",selection:option(\.mode,.automatic)) {
                    ForEach(ReadingMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Picker("轻点翻页",selection:option(\.taps,.edges)) {
                    ForEach(TapStyle.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                let edge = option(\.edgeWidth,0.27)
                HStack {
                    Text("侧边范围")
                    Slider(value:edge,in:0.15...0.40,step:0.01)
                    Text(edge.wrappedValue.formatted(.percent)).monospacedDigit()
                }
                Toggle("左右滑动翻页",isOn:option(\.swipe,true))
                if store.shelf.typography.swipe != false {
                    Toggle("反向滑动",isOn:option(\.reversedSwipe,false))
                }
            } header: { Text("翻阅与手势") } footer: {
                Text("自动模式在宽屏横向窗口并排显示两页。窗口太窄或展开笔记时回到单页。滚动模式可上下浏览整节，在首尾继续拖动切换章节。")
            }
            Section("间距") {
                control("行距",$store.shelf.typography.line,2...20)
                control("段距",$store.shelf.typography.paragraph,0...30)
                control("边距",$store.shelf.typography.margin,12...48)
                Toggle("首行缩进",isOn:$store.shelf.typography.indent)
                if store.shelf.typography.indent {
                    let units = option(\.indentUnits,2)
                    Stepper("缩进 \(units.wrappedValue) 字",value:units,in:1...4)
                }
                Button("恢复默认排版") { store.shelf.typography = Typography() }
            }
        }
        .navigationTitle("阅读排版").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if presented { ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
        }
        .onDisappear { store.persist() }
    }
    private func option<Value>(_ key:WritableKeyPath<Typography,Value?>,_ initial:Value) -> Binding<Value> {
        Binding(get:{ store.shelf.typography[keyPath:key] ?? initial },set:{ store.shelf.typography[keyPath:key] = $0 })
    }
    func control(_ name:String,_ number:Binding<Double>,_ range:ClosedRange<Double>) -> some View {
        HStack(spacing:14) {
            Text(name)
            Slider(value:number,in:range,step:1)
            Text("\(Int(number.wrappedValue))").monospacedDigit().foregroundStyle(.secondary).frame(width:29)
        }
    }
}

struct FontSettings:View {
    @EnvironmentObject private var store:Store
    @Environment(\.colorScheme) private var scheme
    @State private var picking = false
    @State private var message = ""
    @State private var remove:ReaderFontFile?
    private var style:Typography { store.shelf.typography }
    private var stack:[String] { style.orderedFonts }
    private func apply(_ values:[String]) {
        guard values.count <= 256 else { message = "已达到字体回退上限。"; return }
        store.shelf.typography.setFonts(values)
        store.persist()
    }
    private func first(_ key:String) { apply([key] + stack.filter { $0 != key }) }
    private func move(_ key:String,_ delta:Int) {
        guard let i = stack.firstIndex(of:key),stack.indices.contains(i+delta) else { return }
        var list = stack
        list.swapAt(i,i+delta)
        apply(list)
    }
    var body:some View {
        List {
            Section {
                let colors = style.paper.colors(dark:scheme == .dark)
                let height = CGFloat(style.size * 4.9 + style.line * 3)
                GeometryReader { proxy in
                    FontSample(style:style,color:colors.1,width:proxy.size.width,height:height)
                        .id(store.fontFiles.map(\.id))
                }.frame(height:height).listRowBackground(colors.0)
                Button("SF Pro + 苹方") { apply(["@system","@ping"]) }
            } header: { Text("混排预览") } footer: {
                Text("此组合优先用系统 SF Pro 显示英文和数字，中文使用苹方。")
            }
            Section {
                ForEach(stack,id:\.self) { key in stackRow(key) }
                    .onMove { from,to in
                        var list = stack
                        list.move(fromOffsets:from,toOffset:to)
                        apply(list)
                    }
                Label("iOS 系统补字",systemImage:"globe").font(.footnote).foregroundStyle(.secondary)
            } header: {
                HStack { Text("字体顺序"); Spacer(); EditButton() }
            } footer: {
                Text("首项是主字体。缺字时按顺序尝试下一款，最后由系统补齐。点右侧菜单调整顺序。")
            }
            Section("系统字体") {
                ForEach(ReadingFont.builtins,id:\.self) { key in option(key) }
            }
            Section {
                Button { picking = true } label: {
                    Label("批量导入字体",systemImage:"plus.circle")
                }.disabled(store.importingFonts)
                if store.importingFonts { ProgressView("正在注册字体…") }
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("本机字体") } footer: {
                Text("支持 TTF、OTF、TTC、OTC，可多选。字体只在拾阅中使用。备份保留字体顺序，不含字体文件，换机后请重新导入。")
            }
            ForEach(store.fontFiles) { file in
                Section {
                    ForEach(file.names,id:\.self) { key in option(key) }
                    Button("移除这份字体文件",role:.destructive) { remove = file }
                } header: { Text(file.names.first ?? "字体文件") }
            }
        }
        .navigationTitle("字体与回退").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented:$picking,allowedContentTypes:[.font,.data],allowsMultipleSelection:true) { result in
            switch result {
            case .success(let urls):
                Task { message = await store.addFonts(urls) }
            case .failure(let error): message = error.localizedDescription
            }
        }
        .alert("从拾阅移除字体？",isPresented:Binding(get:{ remove != nil },set:{ if !$0 {remove = nil} }),presenting:remove) { file in
            Button("取消",role:.cancel) {}
            Button("移除",role:.destructive) {
                do { try store.removeFont(file); message = "已移除，原文件保留。" }
                catch { message = error.localizedDescription }
            }
        } message: { file in Text("将从字体库和回退顺序移除这份文件中的 \(file.names.count) 款字体，不删除系统「文件」中的原件。") }
    }
    private func stackRow(_ key:String) -> some View {
        let i = stack.firstIndex(of:key) ?? 0
        let missing = ReadingFont.resolve(key,size:18) == nil
        return HStack {
            VStack(alignment:.leading,spacing:4) {
                Text(ReadingFont.title(key)).lineLimit(2)
                Text((i == 0 ? "主字体" : "回退 \(i)") + (missing ? " · 不可用，已跳过" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                if i > 0 {
                    Button("设为主字体") { first(key) }
                    Button("上移") { move(key,-1) }
                }
                if i+1 < stack.count { Button("下移") { move(key,1) } }
                if stack.count > 1 { Button("从顺序移除",role:.destructive) { apply(stack.filter { $0 != key }) } }
            } label: { Image(systemName:"ellipsis.circle").frame(width:40,height:40) }
                .buttonStyle(.borderless).accessibilityLabel("调整" + ReadingFont.title(key))
        }
    }
    private func option(_ key:String) -> some View {
        let available = ReadingFont.resolve(key,size:17)
        return HStack {
            VStack(alignment:.leading,spacing:3) {
                Text(ReadingFont.title(key)).lineLimit(2)
                if let available { Text("拾阅 Aa 123").font(Font(available)).foregroundStyle(.secondary) }
                else { Text("当前设备不可用").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if stack.first == key {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.pine)
            } else {
                Menu {
                    Button("设为主字体") { first(key) }
                    if !stack.contains(key) { Button("添加为回退") { apply(stack+[key]) } }
                } label: {
                    Image(systemName:stack.contains(key) ? "checkmark.circle" : "plus.circle").frame(width:40,height:40)
                }.buttonStyle(.borderless).disabled(available == nil).accessibilityLabel("使用" + ReadingFont.title(key))
            }
        }
    }
}

struct CleanupPanel: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let bookID: String
    let chapter: Chapter
    @State var config: Cleanup
    @State private var preview = ""
    @State private var problem = ""
    @State private var showingOriginal = false
    @State private var ready = false
    var body: some View {
        NavigationStack {
            Form {
                Section("只应用到这本书") {
                    Toggle("过滤常见广告行",isOn:$config.removeAds)
                    Toggle("去除相邻重复段落",isOn:$config.deduplicate)
                    Toggle("合并未完句的换行",isOn:$config.joinLines)
                }
                Section {
                    TextField("正则表达式",text:$config.pattern).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("替换为，留空则删除",text:$config.replacement)
                    Button("关闭所有规则") { config = Cleanup() }
                } header: { Text("自定义替换") } footer: { Text("逐行匹配，保留原文件。可用 $1 引用第一个捕获组。") }
                Section("本节预览") {
                    Picker("对照",selection:$showingOriginal) {
                        Text("原文").tag(true)
                        Text("净化后").tag(false)
                    }.pickerStyle(.segmented)
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                    Text(String((showingOriginal ? chapter.lines.joined(separator:"\n") : preview).prefix(1200)))
                        .font(.body).lineSpacing(6)
                }
            }
            .navigationTitle("文本净化").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("应用") {
                        store.shelf.rules[bookID] = config
                        store.persist()
                        dismiss()
                    }.disabled(!ready || !problem.isEmpty)
                }
            }
            .task(id:config) {
                ready = false
                problem = ""
                let rule = config, sample = chapter
                do {
                    try await Task.sleep(for:.milliseconds(200))
                    let result = try await Task.detached { try RenderText(sample,rule).body }.value
                    try Task.checkCancellation()
                    preview = result
                    ready = true
                } catch is CancellationError { }
                catch { if !Task.isCancelled { problem = error.localizedDescription } }
            }
        }
    }
}

struct IndexPanel: View {
    let entry: OpenBook
    let selected: Int
    let go: (Place) -> Void
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var mode = 0
    @State private var query = ""
    @State private var hits = [Place]()
    var chapters: [Chapter] { entry.doc.chapters }
    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                Picker("导航",selection:$mode) {
                    Text("目录").tag(0)
                    Text("书签").tag(1)
                    Text("搜索").tag(2)
                }.pickerStyle(.segmented).padding()
                switch mode {
                case 0:
                    ScrollViewReader { reader in
                        List(chapters.indices,id:\.self) { i in
                            Button { select(Place(chapter:i)) } label: {
                                HStack {
                                    Text(chapters[i].title).foregroundStyle(i == selected ? Color.pine : Color.primary)
                                    Spacer()
                                    if i == selected { Image(systemName:"book.fill") }
                                }
                            }.id(i)
                        }.onAppear { reader.scrollTo(selected,anchor:.center) }
                    }
                case 1:
                    let marks = store.reading(entry.id).visible
                    List(marks) { mark in
                        row(mark.place).swipeActions {
                            Button("删除",role:.destructive) { store.bookmark(entry.id,mark.place) }
                        }
                    }.overlay { if marks.isEmpty { ContentUnavailableView("还没有书签",systemImage:"bookmark") } }
                default:
                    List {
                        TextField("搜索原文",text:$query).autocorrectionDisabled()
                        if !query.isEmpty && hits.isEmpty { Text("未找到匹配文字").foregroundStyle(.secondary) }
                        ForEach(hits,id:\.key) { row($0) }
                        if hits.count == 150 { Text("仅显示前 150 段匹配文字").font(.footnote) }
                    }
                    .task(id:query) {
                        guard !query.trimmed.isEmpty else { hits = []; return }
                        do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
                        let target = query.trimmed, parts = chapters
                        let result = await Task.detached {
                            var found = [Place]()
                            for (i,chapter) in parts.enumerated() {
                                for (j,line) in chapter.lines.enumerated() {
                                    let range = (line as NSString).range(of:target,options:.caseInsensitive)
                                    if range.location != NSNotFound { found.append(Place(chapter:i,line:j,offset:range.location)) }
                                    if found.count >= 150 { return found }
                                }
                            }
                            return found
                        }.value
                        if !Task.isCancelled { hits = result }
                    }
                }
            }
            .navigationTitle(entry.book.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
    func select(_ place: Place) { go(place); dismiss() }
    func row(_ place: Place) -> some View {
        let p = entry.doc.clamp(place)
        let chapter = chapters[p.chapter]
        return Button { select(p) } label: {
            VStack(alignment:.leading,spacing:5) {
                Text(chapter.title).font(.caption).foregroundStyle(.secondary)
                Text(chapter.lines[p.line]).lineLimit(2).foregroundStyle(.primary)
            }
        }
    }
}
