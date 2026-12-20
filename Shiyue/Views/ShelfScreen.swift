import PhotosUI
import ImageIO
import SwiftUI

private struct JacketArt:View {
    let title:String
    let author:String
    let ink:Color
    let variation:Int
    private func arches(_ c:inout GraphicsContext, _ size:CGSize) {
        let w = size.width, h = size.height
        let warm = Color(red:1,green:0.9,blue:0.7)
        for i in 0...9 {
            let radius = w * (0.49 - CGFloat(i) * 0.034)
            let box = CGRect(x:w * 0.61 - radius,y:h * 0.83 - radius,width:radius*2,height:h)
            let arch = Path(roundedRect:box,cornerRadius:radius)
            if i == 9 { c.fill(arch,with:.color(warm.opacity(0.9))) }
            else { c.stroke(arch,with:.color(warm.opacity(0.56)),lineWidth:max(0.55,w*0.005)) }
        }
        let orb = CGRect(x:w*0.55,y:h*0.78,width:w*0.12,height:w*0.12)
        c.fill(Path(ellipseIn:orb),with:.color(ink))
    }
    private func peaks(_ c:inout GraphicsContext, _ size:CGSize) {
        let w = size.width, h = size.height
        let moon = CGRect(x:w*0.27,y:h*0.5,width:w*0.21,height:w*0.21)
        c.fill(Path(ellipseIn:moon),with:.color(Color(white:0.98).opacity(0.92)))
        for i in 0...3 {
            let d = CGFloat(i), ridge = h * (0.56 + 0.09*d)
            var layer = Path()
            layer.move(to:CGPoint(x:0,y:ridge + h*0.13))
            layer.addLine(to:CGPoint(x:w*0.34,y:ridge + h*0.02))
            layer.addLine(to:CGPoint(x:w*0.42,y:ridge + h*0.05))
            layer.addLine(to:CGPoint(x:w*0.71,y:ridge - h*0.04))
            layer.addLine(to:CGPoint(x:w,y:ridge + h*0.08))
            layer.addLine(to:CGPoint(x:w,y:h))
            layer.addLine(to:CGPoint(x:0,y:h))
            layer.closeSubpath()
            if !i.isMultiple(of:2) {
                layer = layer.applying(CGAffineTransform(translationX:w,y:0).scaledBy(x:-1,y:1))
            }
            c.fill(layer,with:.color(i == 0 ? .white.opacity(0.27) : .black.opacity(0.2)))
        }
    }
    var body:some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment:.topLeading) {
                LinearGradient(colors:[ink,ink.opacity(0.72)],startPoint:.topLeading,endPoint:.bottomTrailing)
                    .background(Color(white:0.07))
                Canvas { c,s in
                    if variation % 3 == 1 { arches(&c,s); return }
                    if variation % 3 == 2 { peaks(&c,s); return }
                    let x = s.width, y = s.height
                    let v = CGFloat(variation / 3)
                    let sun = CGRect(x:(0.64 - 0.15 * v) * x,y:0.52*y,width:0.19*x,height:0.19*x)
                    c.fill(Path(ellipseIn:sun),with:.color(Color(red:1,green:0.875,blue:0.65)))
                    for i in 0..<4 {
                        let d = CGFloat(i)
                        var path = Path()
                        path.move(to:CGPoint(x:0,y:(0.61 + d*0.09)*y))
                        path.addCurve(to:CGPoint(x:x,y:(0.68 + d*0.047)*y),
                                      control1:CGPoint(x:x*0.3,y:y*(0.53+0.15*d)),
                                      control2:CGPoint(x:x*0.62,y:y*(0.91-d*0.085)))
                        path.addLine(to:CGPoint(x:x,y:y))
                        path.addLine(to:CGPoint(x:0,y:y))
                        path.closeSubpath()
                        c.fill(path,with:.color(i == 0 ? .white.opacity(0.2) : .black.opacity(0.12)))
                    }
                    for i in 0..<6 {
                        let d = CGFloat(i)
                        var line = Path()
                        let start = CGPoint(x:x*(0.23 + d*0.035),y:y*(0.825 + d*0.018))
                        line.move(to:start)
                        line.addLine(to:CGPoint(x:x*(0.82 - d*0.045),y:start.y))
                        c.stroke(line,with:.color(.white.opacity(0.43)),lineWidth:max(0.5,x*0.004))
                    }
                }
                VStack(alignment:.leading,spacing:w*0.05) {
                    Text(String(title.prefix(22))).font(.system(size:w * (title.count > 9 ? 0.125 : 0.166),weight:.medium,design:.serif))
                        .lineSpacing(2).lineLimit(3).minimumScaleFactor(0.54).foregroundStyle(.white)
                    if !author.isEmpty {
                        Text(author).font(.system(size:w*0.067,weight:.medium)).tracking(w*0.013)
                            .lineLimit(1).foregroundStyle(.white.opacity(0.84))
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                    .frame(height:h*0.39,alignment:.topLeading)
                    .padding(.leading,w*0.135).padding(.trailing,w*0.075).padding(.top,h*0.11)
            }
        }
    }
}

struct Cover: View {
    @EnvironmentObject var store: Store
    @State private var artwork:UIImage?
    let book:Book
    static let inks = [Color(red:0.11,green:0.36,blue:0.34),Color(red:0.66,green:0.29,blue:0.17),
                       Color(red:0.19,green:0.33,blue:0.48),Color(red:0.45,green:0.28,blue:0.44),
                       Color(red:0.58,green:0.39,blue:0.16),Color(red:0.22,green:0.26,blue:0.3)]
    var body:some View {
        Color.clear.aspectRatio(0.71,contentMode:.fit).overlay {
            if let artwork { Image(uiImage:artwork).resizable().scaledToFill() }
            else { JacketArt(title:book.title,author:book.author,ink:Self.inks[book.color % Self.inks.count],variation:book.color) }
        }.overlay(alignment:.leading) {
            LinearGradient(colors:[.black.opacity(0.27),.white.opacity(0.11),.black.opacity(0.13),.clear],startPoint:.leading,endPoint:.trailing)
                .frame(width:8)
        }.clipShape(RoundedRectangle(cornerRadius:5,style:.continuous))
            .overlay { RoundedRectangle(cornerRadius:5).strokeBorder(.black.opacity(0.085),lineWidth:0.7) }
            .shadow(color:.black.opacity(0.11),radius:2,y:1)
            .shadow(color:.black.opacity(0.12),radius:6,y:5)
            .accessibilityHidden(true)
            .task(id:book.id) { await load() }
            .onChange(of:book.artwork) { _,_ in Task { await load() } }
    }
    private func load() async {
        artwork = nil
        if let custom = book.artwork, let image = UIImage(data:custom) { artwork = image }
        else if let bytes = await store.cover(book), !Task.isCancelled { artwork = UIImage(data:bytes) }
    }
}

private enum ShelfFilter:String,CaseIterable {
    case all = "全部", reading = "在读", unread = "未读", done = "已读完"
}

struct ShelfScreen: View {
    @EnvironmentObject var store: Store
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme
    @Binding var tab:Int
    let library:Bool
    @State private var query = ""
    @State private var group = ""
    @State private var filter = ShelfFilter.all
    @State private var adding = false
    @State private var previousCount = 0
    @State private var editing: Book?
    @State private var removing: Book?
    @AppStorage("sortTitle") private var sortByTitle = false
    @AppStorage("dailyMinutes") private var dailyMinutes = 15
    private var groups:[String] { Array(Set(store.shelf.books.map(\.shelf))).filter { !$0.isEmpty }.sorted() }
    private func state(_ book:Book) -> ShelfFilter {
        guard let p = store.reading(book.id).position else { return .unread }
        return p.fraction >= 1 ? .done : .reading
    }
    private var books:[Book] {
        store.shelf.books.filter {
            (filter == .all || state($0) == filter) && (group.isEmpty || $0.shelf == group) &&
            (query.isEmpty || ($0.title + " " + $0.author).localizedCaseInsensitiveContains(query))
        }.sorted { l,r in
            sortByTitle ? l.title.localizedStandardCompare(r.title) == .orderedAscending : (l.opened ?? l.added) > (r.opened ?? r.added)
        }
    }
    private var recent:[Book] {
        store.shelf.books.filter { state($0) == .reading }.sorted { ($0.opened ?? $0.added) > ($1.opened ?? $1.added) }
    }
    private var today:Int { store.shelf.seconds[Shelf.day(Date()),default:0] }
    var body:some View {
        NavigationStack {
            Group {
                if library { collection.searchable(text:$query,prompt:"书名或作者") }
                else { home }
            }
            .background(Color.leafPaper.ignoresSafeArea())
            .navigationTitle(library ? "书库" : "阅读")
            .toolbar {
                ToolbarItemGroup(placement:.topBarTrailing) {
                    if library { organize }
                    Button { previousCount = store.shelf.books.count; adding = true } label: {
                        Image(systemName:"plus").fontWeight(.medium)
                    }.accessibilityLabel("导入书籍")
                }
            }
            .sheet(isPresented:$adding,onDismiss:{
                if store.shelf.books.count > previousCount { tab = 1 }
            }) { ImportScreen() }
            .sheet(item:$editing) { book in EditBook(book:book) }
            .confirmationDialog("移除这本书？",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing = nil}}),
                                titleVisibility:.visible,presenting:removing) { book in
                Button("从书库移除",role:.destructive) { store.remove(book.id); group = "" }
            } message:{ _ in Text("只删除本机书库中的副本。保留阅读进度、书签和摘抄，重新导入同一原件即可找回。") }
            .onChange(of:store.shelf.books.count) { old, new in
                if new > old { resetFilters() }
            }
            .onChange(of:groups) { _, values in if !values.contains(group) { group = "" } }
        }
    }
    private func resetFilters() { query = ""; group = ""; filter = .all }
    private var home:some View {
        let current = recent
        let unread = store.shelf.books.filter { state($0) == .unread }.sorted { $0.added > $1.added }
        let pick = current.first ?? unread.first ?? store.shelf.books.first
        return ScrollView {
            VStack(alignment:.leading,spacing:24) {
                if let pick { feature(pick) }
                else { empty }
                todayButton
                if current.count > 1 { strip("最近在读",Array(current.dropFirst().prefix(10))) }
                let upcoming = unread.filter { $0.id != pick?.id }
                if !upcoming.isEmpty { strip("接下来读",Array(upcoming.prefix(10))) }
                if upcoming.isEmpty && current.count <= 1 && pick != nil {
                    Button {
                        previousCount = store.shelf.books.count
                        adding = true
                    } label: {
                        Label("添加更多书籍",systemImage:"plus.circle.fill")
                            .font(.body.weight(.medium)).padding(.vertical,8)
                    }.buttonStyle(.plain).foregroundStyle(Color.readerAccent)
                }
            }.frame(maxWidth:860,alignment:.leading).padding(.horizontal,20)
                .frame(maxWidth:.infinity).padding(.top,8).padding(.bottom,34)
        }
    }
    private var todayButton:some View {
        NavigationLink { StatsScreen() } label: {
            HStack(spacing:15) {
                ReadingRing(seconds:today,minutes:dailyMinutes).frame(width:52,height:52)
                VStack(alignment:.leading,spacing:4) {
                    Text("今日阅读").font(.headline)
                    Text("\(today/60) 分钟 · 目标 \(dailyMinutes) 分钟").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func strip(_ title:String,_ entries:[Book]) -> some View {
        VStack(alignment:.leading,spacing:15) {
            Divider()
            Button { tab = 1 } label: {
                HStack(spacing:5) {
                    Text(title).font(.title2.bold())
                    Image(systemName:"chevron.right").font(.body.bold()).foregroundStyle(.secondary)
                }
            }.buttonStyle(.plain)
            ScrollView(.horizontal,showsIndicators:false) {
                LazyHStack(alignment:.top,spacing:18) {
                    ForEach(entries) { book in tile(book).frame(width:type.isAccessibilitySize ? 166 : 114) }
                }.scrollTargetLayout()
            }.scrollClipDisabled().scrollTargetBehavior(.viewAligned)
        }
    }
    private func feature(_ book:Book) -> some View {
        let ink = Cover.inks[book.color % Cover.inks.count]
        let dark = scheme == .dark
        let reading = store.reading(book.id).position
        let action = state(book) == .unread ? "开始阅读" : (state(book) == .done ? "再次打开" : "继续阅读")
        return item(book) {
            VStack(spacing:0) {
                Cover(book:book).frame(width:146)
                    .shadow(color:ink.opacity(0.25),radius:15,y:12)
                    .padding(.top,29).padding(.bottom,24)
                Text(book.title).font(.system(.title2,design:.serif,weight:.bold))
                    .multilineTextAlignment(.center).lineLimit(2)
                Text(byline(book)).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(2).multilineTextAlignment(.center).padding(.top,5)
                Group {
                    if type.isAccessibilitySize {
                        VStack(spacing:4) {
                            Text(action).multilineTextAlignment(.center)
                            if let reading,reading.fraction < 1 {
                                Text(status(book)).font(.caption).monospacedDigit().opacity(0.8)
                            }
                        }.frame(maxWidth:.infinity)
                    } else {
                        HStack(spacing:8) {
                            Image(systemName:"book.fill").font(.footnote)
                            Text(action)
                            if let reading,reading.fraction < 1 {
                                Text(status(book)).monospacedDigit().opacity(0.8)
                            }
                        }
                    }
                }.font(.subheadline.bold()).padding(.horizontal,22).padding(.vertical,13)
                    .foregroundStyle(Color(uiColor:.systemBackground))
                    .background(Color.primary,in:Capsule()).padding(.top,17).padding(.bottom,23)
            }.padding(.horizontal,17).frame(maxWidth:.infinity)
                .background {
                    ZStack {
                        Color(uiColor:.systemBackground)
                        LinearGradient(colors:[ink.opacity(dark ? 0.58 : 0.21),ink.opacity(dark ? 0.25 : 0.04)],startPoint:.top,endPoint:.bottom)
                        RadialGradient(colors:[.white.opacity(dark ? 0.13 : 0.42),.clear],center:UnitPoint(x:0.5,y:0.3),startRadius:6,endRadius:210)
                    }
                }.clipShape(RoundedRectangle(cornerRadius:25,style:.continuous))
        }
        .overlay(alignment:.topTrailing) {
            Menu { actions(book) } label: {
                Image(systemName:"ellipsis").font(.headline).frame(width:34,height:34).background(.thinMaterial,in:Circle())
            }.padding(13).foregroundStyle(.primary).accessibilityLabel("书籍操作")
        }
    }
    private var organize:some View {
        Menu {
            Picker("视图",selection:$store.shelf.grid) {
                Label("网格",systemImage:"square.grid.2x2").tag(true)
                Label("列表",systemImage:"list.bullet").tag(false)
            }
            Picker("排序",selection:$sortByTitle) {
                Text("最近阅读").tag(false)
                Text("书名").tag(true)
            }
            if !groups.isEmpty {
                Picker("分组",selection:$group) {
                    Text("所有分组").tag("")
                    ForEach(groups,id:\.self) { name in Text(name).tag(name) }
                }
            }
        } label: { Image(systemName:"ellipsis.circle") }.accessibilityLabel("排列方式")
    }
    private var collection:some View {
        let entries = books
        return ScrollView {
            VStack(alignment:.leading,spacing:19) {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:9) {
                        ForEach(ShelfFilter.allCases,id:\.self) { f in
                            Button { filter = f } label: {
                                Text(f.rawValue).font(.subheadline.weight(.medium))
                                    .foregroundStyle(filter == f ? Color(uiColor:.systemBackground) : Color.primary)
                                    .padding(.horizontal,17).padding(.vertical,9)
                                    .background(filter == f ? Color.primary : Color(uiColor:.tertiarySystemFill),in:Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(filter == f ? .isSelected : [])
                        }
                    }
                }
                HStack {
                    Text(group.nonempty("全部书籍")).font(.headline)
                    Text("\(entries.count)").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    if !group.isEmpty {
                        Button("显示全部") { group = "" }.font(.subheadline)
                    } else {
                        Text(sortByTitle ? "按书名" : "最近阅读").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if entries.isEmpty { empty }
                else if store.shelf.grid && !type.isAccessibilitySize {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:94,maximum:164),spacing:18,alignment:.top)],alignment:.leading,spacing:24) {
                        ForEach(entries) { book in tile(book) }
                    }
                } else {
                    LazyVStack(spacing:12) {
                        ForEach(entries) { book in
                            item(book) {
                                HStack(spacing:16) {
                                    Cover(book:book).frame(width:58)
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(book.title).font(.headline).lineLimit(2)
                                        Text(byline(book)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                        Text(status(book)).font(.caption).foregroundStyle(Color.readerAccent)
                                    }
                                    Spacer()
                                    Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                                }
                            }
                            Divider().padding(.leading,74)
                        }
                    }
                }
            }.padding(.horizontal,20).padding(.top,8).padding(.bottom,30)
        }.onChange(of:store.shelf.grid) { _,_ in store.persist() }
    }
    private var empty:some View {
        ContentUnavailableView {
            Label(store.shelf.books.isEmpty ? "书库还是空的" : "没有找到书籍",systemImage:"books.vertical")
        } description: {
            Text(store.shelf.books.isEmpty ? "从「文件」或网盘添加你的第一本书" : "试试其他关键词，或清除筛选条件。")
        } actions: {
            if store.shelf.books.isEmpty {
                Button("导入书籍") { previousCount = 0; adding = true }.buttonStyle(.borderedProminent)
            } else { Button("清除筛选") { resetFilters() } }
        }.padding(.vertical,36)
    }
    private func status(_ book:Book) -> String {
        guard let p = store.reading(book.id).position else { return "未读" }
        if p.fraction >= 1 { return "已读完" }
        return p.fraction.formatted(.percent.precision(.fractionLength(0)))
    }
    private func byline(_ book:Book) -> String {
        book.author.nonempty(book.format.rawValue.uppercased()) + " · 共 \(book.chapterCount) 节"
    }
    private func tile(_ book:Book) -> some View {
        item(book) {
            VStack(alignment:.leading,spacing:6) {
                Cover(book:book).padding(.bottom,5)
                Text(book.title).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                Text(status(book)).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func item<Content:View>(_ book:Book,@ViewBuilder label:() -> Content) -> some View {
        Button { Task { await store.open(book) } } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain).contextMenu { actions(book) }
    }
    @ViewBuilder private func actions(_ book:Book) -> some View {
        Button("编辑书籍",systemImage:"pencil") { editing = book }
        Button("移除",systemImage:"trash",role:.destructive) { removing = book }
    }
}

struct EditBook: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var book: Book
    @State private var problem = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("书籍信息") {
                    TextField("书名",text:$book.title)
                    TextField("作者",text:$book.author)
                    TextField("分组名称",text:$book.shelf)
                }
                Section("书籍封面") {
                    HStack {
                        Cover(book:book).frame(width:78)
                        NavigationLink("选择封面") { ArtworkPicker(book:$book) }
                    }
                    if book.artwork != nil { Button("恢复默认封面") { book.artwork = nil } }
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                }
                Section("封面颜色") {
                    HStack {
                        ForEach(Cover.inks.indices,id:\.self) { i in
                            Button { book.color = i } label: {
                                Circle().fill(Cover.inks[i]).frame(maxWidth:40).overlay {
                                    if i == book.color { Image(systemName:"checkmark").foregroundStyle(.white) }
                                }
                            }.buttonStyle(.plain).accessibilityLabel("颜色 \(i+1)")
                            if i < 5 { Spacer() }
                        }
                    }
                }
            }.navigationTitle("编辑书籍").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) {
                        Button("保存") {
                            if let index = store.shelf.books.firstIndex(where: { $0.id == book.id }) {
                                book.title = String(book.title.trimmed.prefix(200))
                                book.shelf = String(book.shelf.trimmed.prefix(40))
                                do { try store.saveBook(book,at:index) }
                                catch { problem = error.localizedDescription; return }
                            }
                            dismiss()
                        }.disabled(book.title.trimmed.isEmpty)
                    }
                }
        }
    }
}

private struct ArtworkPicker:View {
    @Binding var book:Book
    @Environment(\.dismiss) var dismiss
    @State private var photo:PhotosPickerItem?
    @State private var query = ""
    @State private var ids:[Int] = []
    @State private var working = false
    @State private var message = ""
    struct Results:Decodable {
        struct Hit:Decodable { let cover_i:Int? }
        let docs:[Hit]
    }
    var body:some View {
        Form {
            Section {
                PhotosPicker(selection:$photo,matching:.images) { Label("从相册选择",systemImage:"photo") }
                    .onChange(of:photo) { _,item in
                        guard let item else { return }
                        Task { await choose { try await item.loadTransferable(type:Data.self) } }
                    }
            }
            Section {
                TextField("书名或 ISBN",text:$query)
                Button("搜索封面") { Task { await search() } }.disabled(query.trimmed.isEmpty)
            } footer: { Text("仅点击搜索时将关键词发给 Open Library。选中后回到编辑页点保存。") }
            if working { ProgressView() }
            if !message.isEmpty { Text(message).font(.footnote) }
            if !ids.isEmpty {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:90))],spacing:14) {
                    ForEach(ids,id:\.self) { id in
                        let url = URL(string:"https://covers.openlibrary.org/b/id/\(id)-M.jpg?default=false")!
                        Button {
                            Task { await choose { try await Network().send(URLRequest(url:url),limit:2_000_000,follow:true).success() } }
                        } label: {
                            AsyncImage(url:url) { phase in
                                if let image = phase.image { image.resizable().scaledToFit() }
                                else if phase.error != nil { Image(systemName:"photo.badge.exclamationmark") }
                                else { ProgressView() }
                            }.frame(height:140)
                        }.buttonStyle(.plain).accessibilityLabel("使用封面 \(id)")
                    }
                }
            }
        }.navigationTitle("选择封面").disabled(working).onAppear { query = book.title }
    }
    func search() async {
        working = true
        defer { working = false }
        ids = []
        message = ""
        var u = URLComponents(string:"https://openlibrary.org/search.json")!
        u.queryItems = [URLQueryItem(name:"q",value:query.trimmed),URLQueryItem(name:"fields",value:"cover_i"),URLQueryItem(name:"limit",value:"18")]
        do {
            let data = try await Network().send(URLRequest(url:u.url!),limit:500000,follow:true).success()
            for hit in try JSONDecoder().decode(Results.self,from:data).docs {
                if let id = hit.cover_i,id>0,!ids.contains(id) { ids.append(id) }
            }
            if ids.isEmpty { message = "没有匹配封面，可换用 ISBN 或从相册选择。" }
        } catch { message = error.localizedDescription }
    }
    func choose(_ load:() async throws -> Data?) async {
        working = true
        defer { working = false; photo = nil }
        do {
            guard let bytes = try await load(), let source = CGImageSourceCreateWithData(bytes as CFData,nil) else { throw ReaderError("图片不可读") }
            for edge in [400,280,190] {
                let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:edge] as CFDictionary
                if let thumb = CGImageSourceCreateThumbnailAtIndex(source,0,options),
                   let data = UIImage(cgImage:thumb).jpegData(compressionQuality:0.72),data.count <= 32768 {
                    book.artwork = data
                    dismiss()
                    return
                }
            }
            message = "无法生成缩略图，请换一张图片。"
        } catch { message = error.localizedDescription }
    }
}
