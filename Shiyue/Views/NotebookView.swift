import SwiftUI
import UniformTypeIdentifiers

private struct MarkdownFile:FileDocument {
    static let format = UTType(filenameExtension:"md") ?? .plainText
    static var readableContentTypes:[UTType] { [format] }
    var value:String
    init(_ value:String) { self.value = value }
    init(configuration:ReadConfiguration) throws {
        value = String(decoding:configuration.file.regularFileContents ?? Data(),as:UTF8.self)
    }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:Data(value.utf8))
    }
}

struct NotebookView:View {
    var bookID:String? = nil
    var go:((Passage)->Void)? = nil
    @EnvironmentObject private var store:Store
    @State private var query = ""
    @State private var tint:Tint?
    @State private var filterBook:String?
    @State private var section:Int?
    @State private var day:String?
    @State private var notesOnly = false
    @State private var sourceOrder = false
    @State private var editing:Passage?
    @State private var deleting:Passage?
    @State private var sharing:Passage?
    @State private var exporting = false
    @State private var exportFile:MarkdownFile?
    @State private var problem = ""
    private var all:[Passage] { store.shelf.notebook.list(bookID:bookID) }
    private var visible:[Passage] {
        let search = query.trimmed
        let filtered = all.filter { item in
            (filterBook == nil || filterBook == item.bookID) && (section == nil || section == item.start.chapter)
            && (tint == nil || tint == item.tint) && (!notesOnly || !item.note.isEmpty)
            && (day == nil || day == Shelf.day(item.created))
            && (search.isEmpty || [item.quote,item.attribution,item.note].contains(where:{ $0.localizedCaseInsensitiveContains(search) }))
        }
        return sourceOrder ? filtered.sorted { ($0.bookTitle,$0.start) < ($1.bookTitle,$1.start) } : filtered
    }
    private var filtered:Bool { filterBook != nil || section != nil || tint != nil || day != nil || notesOnly }
    private func open(_ item:Passage) {
        if let go { go(item); return }
        guard let book = store.shelf.books.first(where:{ $0.id == item.bookID }) else {
            problem = "请先在书库重新导入《\(item.bookTitle)》的同一份原件。"
            return
        }
        Task { await store.open(book,focus:item) }
    }
    var body:some View {
        let results = visible
        List {
            if !all.isEmpty {
                HStack {
                    Text("\(results.count) 条 · \(results.filter { !$0.note.isEmpty }.count) 篇笔记")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    if filtered {
                        Button("重置筛选") { filterBook = nil; section = nil; tint = nil; day = nil; notesOnly = false }
                            .font(.footnote).buttonStyle(.borderless)
                    }
                }.listRowSeparator(.hidden)
            }
            ForEach(results) { item in
                row(item)
                    .swipeActions {
                        Button("删除",role:.destructive) { deleting = item }
                        Button("编辑") { editing = item }.tint(.indigo)
                    }
                    .contextMenu { actions(item) }
            }
        }
        .listStyle(.plain)
        .overlay {
            if all.isEmpty {
                ContentUnavailableView("还没有摘抄",systemImage:"highlighter",description:Text("在正文中长按，拖动选中喜欢的句子，轻点「摘抄」或「笔记」。"))
            } else if results.isEmpty { ContentUnavailableView.search(text:query) }
        }
        .navigationTitle(bookID == nil ? "摘抄" : "本书摘抄")
        .navigationBarTitleDisplayMode(bookID == nil ? .large : .inline)
        .searchable(text:$query,prompt:"原文、书名或笔记")
        .toolbar {
            ToolbarItemGroup(placement:.topBarTrailing) {
                Menu { filters } label: {
                    Image(systemName:filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }.accessibilityLabel("筛选摘抄").disabled(all.isEmpty)
                Button {
                    exportFile = MarkdownFile(results.map(\.markdown).joined(separator:"\n---\n\n"))
                    exporting = true
                } label: { Image(systemName:"square.and.arrow.up") }
                    .accessibilityLabel("导出 Markdown").disabled(results.isEmpty)
            }
        }
        .sheet(item:$editing) { item in PassageEditor(draft:item) }
        .sheet(item:$sharing) { item in QuoteShare(passage:item) }
        .fileExporter(isPresented:$exporting,document:exportFile,
                      contentType:MarkdownFile.format,defaultFilename:"拾阅摘抄.md") { result in
            exportFile = nil
            if case .failure(let error) = result { problem = error.localizedDescription }
        }
        .confirmationDialog("删除这条摘抄及笔记？",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting = nil}}),
                            titleVisibility:.visible,presenting:deleting) { item in
            Button("删除",role:.destructive) {
                do { try store.editNotebook { $0.delete(item.id) } } catch { problem = error.localizedDescription }
            }
        }
        .alert("摘抄本",isPresented:Binding(get:{!problem.isEmpty},set:{if !$0 {problem = ""}})) {
            Button("好") {}
        } message: { Text(problem) }
    }
    @ViewBuilder private var filters:some View {
        let entries = all
        if bookID == nil {
            Menu("书籍") {
                Button("全部书籍") { filterBook = nil; section = nil }
                let books = Dictionary(grouping:entries,by:\.bookID)
                ForEach(books.keys.sorted(),id:\.self) { id in
                    if let item = books[id]?.first {
                        Button { filterBook = id; section = nil } label: {
                            Label(item.bookTitle,systemImage:filterBook == id ? "checkmark" : "book")
                        }
                    }
                }
            }
        }
        if let active = bookID ?? filterBook {
            Menu("章节") {
                Button("全部章节") { section = nil }
                let sections = Dictionary(grouping:entries.filter { $0.bookID == active },by:{ $0.start.chapter })
                ForEach(sections.keys.sorted(),id:\.self) { i in
                    Button(sections[i]?.first?.chapterTitle ?? "\(i+1)") { section = i }
                }
            }
        }
        Menu("日期") {
            Button("全部日期") { day = nil }
            ForEach(Set(entries.map { Shelf.day($0.created) }).sorted(by:>),id:\.self) { d in
                Button(d) { day = d }
            }
        }
        Menu("颜色") {
            Button("全部颜色") { tint = nil }
            ForEach(Tint.allCases,id:\.self) { c in Button(c.rawValue + "色") { tint = c } }
        }
        Toggle("只看有笔记的摘抄",isOn:$notesOnly)
        Toggle("按原文顺序",isOn:$sourceOrder)
    }
    @ViewBuilder private func actions(_ item:Passage) -> some View {
        Button("回到原文",systemImage:"book") { open(item) }
        Button("编辑笔记和标记",systemImage:"square.and.pencil") { editing = item }
        Button("复制原文",systemImage:"doc.on.doc") { UIPasteboard.general.string = item.quote }
        Button("分享卡片",systemImage:"square.and.arrow.up") { sharing = item }
        Button("删除",systemImage:"trash",role:.destructive) { deleting = item }
    }
    private func row(_ item:Passage) -> some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:6) {
                Circle().fill(Color(uiColor:item.tint.color)).frame(width:9,height:9)
                Text(bookID == nil ? item.bookTitle : item.chapterTitle).font(.subheadline.weight(.medium)).lineLimit(1)
                Spacer(minLength:2)
                Menu { actions(item) } label: { Image(systemName:"ellipsis").frame(width:36,height:32) }
                    .accessibilityLabel("摘抄操作").menuStyle(.button).buttonStyle(.borderless)
            }
            Button { open(item) } label: {
                VStack(alignment:.leading,spacing:9) {
                    Text(item.quote).font(.body).lineSpacing(4).lineLimit(6)
                    if !item.note.isEmpty {
                        Text(item.note).font(.callout).foregroundStyle(.secondary).lineLimit(4)
                            .padding(.leading,12).overlay(alignment:.leading) { Capsule().fill(Color(uiColor:item.tint.color)).frame(width:3) }
                    }
                    HStack {
                        if bookID == nil { Text(item.chapterTitle).lineLimit(1) }
                        Spacer(minLength:2)
                        Text(item.created,format:.dateTime.year().month().day())
                    }.font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("跳回原文")
        }.padding(.bottom,10)
    }
}

struct PassageEditor: View {
    @State var draft:Passage
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var problem = ""
    @State private var confirm = false
    @FocusState private var typing:Bool
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    Text(draft.quote).lineSpacing(5).textSelection(.enabled)
                } footer: { Text(draft.attribution) }
                Section("笔记") {
                    TextField("写下此刻的想法",text:$draft.note,axis:.vertical)
                        .lineLimit(3...14).focused($typing)
                }
                Section("标记") {
                    Picker("样式",selection:$draft.marking) {
                        ForEach(Marking.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    HStack {
                        ForEach(Tint.allCases,id:\.self) { value in
                            Button { draft.tint = value } label: {
                                Circle().fill(Color(uiColor:value.color)).frame(width:32,height:32)
                                    .overlay { if value == draft.tint { Image(systemName:"checkmark").bold().foregroundStyle(.black) } }
                                    .frame(maxWidth:.infinity,minHeight:44)
                            }.buttonStyle(.plain).accessibilityLabel(value.rawValue + "色")
                        }
                    }
                }
                if store.shelf.notebook.items[draft.id] != nil {
                    Button("删除摘抄",role:.destructive) { confirm = true }
                }
            }
            .navigationTitle("摘抄与笔记").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("保存") {
                        do { try store.editNotebook { try $0.save(draft) }; dismiss() }
                        catch { problem = error.localizedDescription }
                    }
                }
            }
            .onAppear { if store.shelf.notebook.items[draft.id] == nil { typing = true } }
            .confirmationDialog("同时移除此处标记和笔记？",isPresented:$confirm,titleVisibility:.visible) {
                Button("删除",role:.destructive) {
                    do { try store.editNotebook { $0.delete(draft.id) }; dismiss() }
                    catch { problem = error.localizedDescription }
                }
            }
            .alert("无法保存",isPresented:Binding(get:{!problem.isEmpty},set:{if !$0 {problem = ""}})) {
                Button("好") {}
            } message: { Text(problem) }
        }
    }
}

struct QuoteShare:View {
    let passage:Passage
    @Environment(\.dismiss) private var dismiss
    @State private var includeNote = false
    @State private var image:UIImage?
    private var card:some View {
        VStack(alignment:.leading,spacing:22) {
            HStack {
                Image(systemName:"quote.opening").font(.largeTitle)
                Spacer()
                Text(passage.created,format:.dateTime.year().month().day()).font(.caption.monospacedDigit())
            }.foregroundStyle(Color(red:0.24,green:0.40,blue:0.34))
            Text(String(passage.quote.prefix(700)) + (passage.quote.count > 700 ? "…" : ""))
                .font(.system(size:21,design:.serif)).lineSpacing(9).fixedSize(horizontal:false,vertical:true)
            if includeNote {
                Text(String(passage.note.prefix(240)) + (passage.note.count > 240 ? "…" : ""))
                    .font(.system(size:15)).lineSpacing(5).fixedSize(horizontal:false,vertical:true)
                    .padding(.leading,12).overlay(alignment:.leading) { Capsule().fill(Color(uiColor:passage.tint.color)).frame(width:3) }
            }
            Divider()
            Text(String(passage.attribution.prefix(160))).font(.system(size:14)).fixedSize(horizontal:false,vertical:true)
            Label("拾阅",systemImage:"book.pages").font(.system(size:13,weight:.medium))
        }
        .foregroundStyle(Color(red:0.18,green:0.17,blue:0.14)).padding(30).frame(width:340,alignment:.leading)
        .background(Color(red:0.974,green:0.957,blue:0.909))
        .environment(\.colorScheme,.light).dynamicTypeSize(.medium)
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:16) {
                    if let image {
                        Image(uiImage:image).resizable().scaledToFit().frame(maxWidth:390)
                            .clipShape(RoundedRectangle(cornerRadius:10))
                        ShareLink(item:Image(uiImage:image),preview:SharePreview("拾阅摘抄",image:Image(uiImage:image))) {
                            Label("分享图片",systemImage:"square.and.arrow.up")
                        }.buttonStyle(.borderedProminent)
                    }
                    if !passage.note.isEmpty { Toggle("附上我的笔记",isOn:$includeNote).frame(maxWidth:390) }
                    if passage.quote.count > 700 || (includeNote && passage.note.count > 240) {
                        Text("卡片最多显示 700 字原文和 240 字笔记，长文可分享全文。").font(.footnote).foregroundStyle(.secondary)
                    }
                    ShareLink("分享全文",item:passage.quote + "\n\n" + passage.attribution + (includeNote ? "\n\n"+passage.note : ""))
                }.padding()
            }.background(Color.canvas)
                .navigationTitle("分享摘抄").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
                .task(id:includeNote) {
                    let renderer = ImageRenderer(content:card)
                    renderer.scale = 3
                    image = renderer.uiImage
                }
        }
    }
}
