import SwiftUI
import UniformTypeIdentifiers

private enum FileChoice: Int, Identifiable {
    case one, many
    var id:Int { rawValue }
}

struct SystemPicker: UIViewControllerRepresentable {
    let multiple: Bool
    var backup = false
    var folder = false
    let finish: ([URL]) -> Void

    final class Delegate: NSObject, UIDocumentPickerDelegate {
        let done: ([URL]) -> Void
        init(_ done: @escaping ([URL]) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done([]) }
    }
    func makeCoordinator() -> Delegate { Delegate(finish) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // Providers sometimes advertise a book as public.data or a dynamic UTI.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:folder ? [.folder] : [.data, .text, .pdf], asCopy:!folder && !backup)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = multiple
        picker.shouldShowFileExtensions = true
        if !folder && !backup && !Store.droppedFiles().isEmpty { picker.directoryURL = Store.inbox }
        return picker
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context:Context) {}
}

private struct PickDocuments: ViewModifier {
    @Binding var selection: FileChoice?
    let finish: (String) -> Void
    @EnvironmentObject private var store: Store
    func body(content:Content) -> some View {
        content.sheet(item:$selection) { choice in
            SystemPicker(multiple:choice == .many) { urls in
                selection = nil
                guard !urls.isEmpty else { return }
                Task { finish(await store.importURLs(urls)) }
            }.ignoresSafeArea()
        }
    }
}

struct ImportScreen: View {
    @EnvironmentObject var store:Store
    @Environment(\.dismiss) var dismiss
    @State private var result = ""
    @State private var selection: FileChoice?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { result = ""; selection = .one } label: {
                        Label("从「文件」选择",systemImage:"folder")
                    }.accessibilityIdentifier("local.single")
                    Button { result = ""; selection = .many } label: {
                        Label("批量选择",systemImage:"checklist")
                    }
                    Button {
                        result = ""
                        let files = Store.droppedFiles()
                        if files.isEmpty {
                            result = "请在「文件」App 中把书籍存到「我的 iPhone → 拾阅」目录，再点此按钮。"
                        } else { Task { finish(await store.importURLs(files)) } }
                    } label: {
                        Label("导入「我的 iPhone → 拾阅」中的书",systemImage:"tray.and.arrow.down")
                    }.accessibilityIdentifier("local.inbox")
                } header: { Text("本机与 iCloud 云盘") } footer: {
                    Text("轻点文件即可导入。批量选择后点「打开」。支持 TXT、EPUB、Markdown、文字 PDF 和 DOCX。")
                }
                Section {
                    NavigationLink { TransferList() } label: { Label("下载中心",systemImage:"arrow.down.circle") }
                }
                Section("网盘") {
                    ForEach(Drive.allCases) { provider in
                        NavigationLink {
                            DriveEntry(provider:provider,finish:finish)
                        } label: {
                            HStack(spacing:13) {
                                Image(systemName:provider == .dav ? "externaldrive.connected.to.line.below" : "cloud")
                                    .font(.title3).foregroundStyle(Color.pine).frame(width:28)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(provider.rawValue)
                                    Text(subtitle(provider)).font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical,5)
                        }
                    }
                }
                Section { Text("也可以在网盘 App 中下载书籍，使用「用其他应用打开」选择拾阅，或将原文件存到「文件」后导入。分享链接本身不包含书籍。").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("导入书籍")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .disabled(store.busy)
        .interactiveDismissDisabled(store.busy)
        .modifier(PickDocuments(selection:$selection,finish:finish))
        .safeAreaInset(edge:.bottom) {
            if !result.isEmpty && !store.busy {
                VStack(alignment:.leading,spacing:10) {
                    ScrollView { Text(result).font(.callout).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled) }
                        .frame(height:result.count > 60 ? 112 : 54)
                    HStack {
                        Button("继续导入") { result = "" }
                        Spacer()
                        Button("返回书库") { dismiss() }.buttonStyle(.borderedProminent)
                    }
                }.padding().background(.regularMaterial)
            }
        }
        .overlay {
            if store.busy {
                ProgressView(store.importProgress.nonempty("正在处理")).lineLimit(3)
                    .padding(20).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18)).padding()
            }
        }
    }
    func finish(_ s:String) { result = s }
    func subtitle(_ drive:Drive) -> String {
        if UserDefaults.standard.data(forKey:"folder."+drive.id) != nil || DriveEntry.route(drive) != nil { return "直接浏览文件 · 可管理连接" }
        switch drive {
        case .dav: return "浏览文件夹 · 可选进度同步"
        case .openlist: return "浏览已挂载的百度、阿里、夸克网盘"
        case .quark: return "官网下载 · 从文件导入"
        default: return "官网下载 · 开放平台授权"
        }
    }
}

struct DrivePanel: View {
    let provider: Drive
    let finish: (String) -> Void
    @State private var account = Account()
    @State private var selection: FileChoice?
    @State private var error = ""
    @State private var saved = false
    @State private var listing = false
    @State private var connection: DriveClient?
    @State private var remember = false
    @AppStorage("autoDAV") private var autoDAV = false
    @AppStorage("syncNotebook") private var syncNotebook = false
    @State private var chooseFolder = false
    @State private var bound:Data?
    private var dav: Bool { provider == .dav }
    var body: some View {
        Form {
            if let url = provider.site {
                Section {
                    Button { chooseFolder = true } label: { Label("绑定「文件」中的网盘文件夹",systemImage:"folder.badge.plus") }
                } footer: {
                    Text("在系统「文件」里选择网盘目录，以后直接用拾阅浏览。需要该网盘支持文件夹授权，也可绑定本机目录。")
                }
                Section {
                    NavigationLink { DriveBrowser(url:url,finish:finish) } label: { Label("打开网盘官网",systemImage:"globe") }
                    NavigationLink { MountPanel(finish:finish) } label: {
                        Label("通过 OpenList / AList 浏览",systemImage:"folder.badge.gearshape")
                    }
                    Button { selection = .one } label: { Label("选择已导出的文件",systemImage:"folder") }
                } footer: {
                    Text("自动保留网页登录状态，过期后需重新登录。选择下载原文件后，确认导入。网页功能受网盘服务和账号权限限制。")
                }
            }
            if provider.site != nil {
                Section {
                    Button("清除全部网盘网页登录状态",role:.destructive) {
                        Task { await WebDownloads.clearSessions(); finish("已清除网页会话，钥匙串凭据不受影响。") }
                    }
                }
            }
            if provider != .quark {
                Section {
                    if dav {
                        TextField("https://服务器/目录/",text:$account.address).keyboardType(.URL)
                        TextField("用户名",text:$account.user)
                    }
                    SecureField(dav ? "应用密码或授权码" : "Access Token",text:$account.secret)
                    if !dav { Toggle("保存到本机钥匙串",isOn:$remember) }
                    Button(dav ? "保存并浏览" : "浏览目录") {
                        do {
                            var value = account
                            value.address = value.address.trimmed
                            if dav { _ = try DAV(value) } else { value.secret = value.secret.trimmed }
                            if dav || remember {
                                if dav && Keychain.load(provider.id) != value { autoDAV = false; syncNotebook = false }
                                try Keychain.save(provider.id,value)
                                saved = true
                            } else if saved {
                                try Keychain.remove(provider.id)
                                saved = false
                            }
                            connection = DriveClient(provider:provider,account:value)
                            error = ""
                            listing = true
                        } catch { self.error = error.localizedDescription }
                    }.disabled(account.secret.isEmpty)
                    if saved {
                        Button("移除本机凭据",role:.destructive) {
                            do {
                                try Keychain.remove(provider.id)
                                if dav { autoDAV = false; syncNotebook = false }
                                account = Account()
                                saved = false
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                } header:{ Text(dav ? "连接 HTTPS WebDAV" : "开放平台直连 · 可选") }
                footer:{
                    Text(dav ? "支持 Basic 认证。凭据保存在本机钥匙串。同步默认关闭，可在「我的」单独开启。" :
                         "仅填写你自己授权的开放平台访问令牌，过期后需更换。不要填账号密码或 Cookie。")
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
        .modifier(PickDocuments(selection:$selection,finish:finish))
        .sheet(isPresented:$chooseFolder) {
            SystemPicker(multiple:false,folder:true) { urls in
                chooseFolder = false
                guard let url = urls.first else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try url.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil)
                    UserDefaults.standard.set(data,forKey:"folder."+provider.id)
                    bound = data
                } catch { self.error = error.localizedDescription }
            }
        }
        .navigationDestination(isPresented:Binding(get:{ bound != nil },set:{ if !$0 { bound = nil } })) {
            if let bound { FolderShelf(provider:provider,bookmark:bound,finish:finish) }
        }
        .navigationTitle(provider.rawValue).navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if connection == nil {
                account = Keychain.load(provider.id)
                saved = !account.secret.isEmpty
                remember = saved
            }
        }
        .navigationDestination(isPresented:$listing) {
            if let connection { DirectoryScreen(client:connection,finish:finish) }
        }
    }
}

struct DirectoryScreen: View {
    let client: DriveClient
    let finish: (String) -> Void
    var initialFolder:Remote? = nil
    @EnvironmentObject private var store: Store
    @State private var stack = [Remote]()
    @State private var files = [Remote]()
    @State private var next: String?
    @State private var loading = false
    @State private var message = ""
    @State private var search = ""
    private var filtered: [Remote] { search.isEmpty ? files : files.filter { $0.name.localizedCaseInsensitiveContains(search) } }
    var body: some View {
        List {
            if !stack.isEmpty {
                Button { stack.removeLast(); search = "" } label: { Label("上一级",systemImage:"arrow.turn.up.left") }
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
            if !loading && files.isEmpty && message.isEmpty { Text(next == nil ? "此目录没有可导入的书籍" : "本页没有可导入的书籍，请载入更多").foregroundStyle(.secondary) }
            ForEach(filtered) { file in
                Button {
                    if file.folder { stack.append(file); search = "" }
                    else { Task { await download(file) } }
                } label: {
                    HStack {
                        Image(systemName:file.folder ? "folder" : "book.closed").frame(width:26)
                        Text(file.name).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName:file.folder ? "chevron.right" : "arrow.down.circle").foregroundStyle(.secondary)
                    }
                }
                .contextMenu {
                    if !file.folder && (client.provider == .ali || client.provider == .openlist) {
                        Button("后台下载") {
                            Task {
                                do {
                                    let url = try await client.backgroundLink(file)
                                    try Transfers.shared.start(url,name:file.name)
                                    finish("已添加到后台下载，完成后从本机目录导入。")
                                } catch { message = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            if let next { Button("载入更多") { Task { await load(next) } } }
        }
        .disabled(loading)
        .overlay { if loading { ProgressView().padding().background(.thinMaterial,in:Circle()) } }
        .searchable(text:$search,prompt:"筛选已载入的文件")
        .navigationTitle((stack.last ?? initialFolder)?.name ?? client.provider.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if client.provider == .openlist || client.provider == .dav {
                Menu("设为入口") {
                    ForEach([Drive.baidu,.ali,.quark]) { drive in
                        Button(drive.rawValue) {
                            guard !client.account.secret.isEmpty, Keychain.load(client.provider.id) == client.account else {
                                message = "请先保存站点登录凭据，再设置入口。"; return
                            }
                            let dir = stack.last ?? initialFolder
                            UserDefaults.standard.set([client.provider.id,client.account.address,client.account.user,dir?.key ?? "",dir?.name ?? ""],forKey:"mount."+drive.id)
                            finish("已设置，下次点“" + drive.id + "”直接浏览此目录。")
                        }
                    }
                }.disabled(loading || !message.isEmpty)
            }
        }
        .refreshable { await load(nil) }
        .task(id:stack) { await load(nil) }
    }
    func load(_ cursor: String?) async {
        loading = true
        message = ""
        defer { loading = false }
        if cursor == nil { files = []; next = nil }
        do {
            let result = try await client.list(stack.last ?? initialFolder,cursor:cursor)
            try Task.checkCancellation()
            var known = Set(files.map(\.id))
            files.append(contentsOf:result.items.filter { known.insert($0.id).inserted })
            next = result.next == cursor ? nil : result.next
        } catch { if !Task.isCancelled { message = error.localizedDescription } }
    }
    func download(_ item: Remote) async {
        loading = true
        defer { loading = false }
        do {
            let bytes = try await client.download(item)
            let title = try await store.add(bytes,name:item.name)
            finish("《\(title)》已加入书库。")
        } catch { message = error.localizedDescription }
    }
}

private struct MountPanel: View {
    let finish: (String) -> Void
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var otp = ""
    @State private var mode = 0
    @State private var remember = false
    @State private var working = false
    @State private var error = ""
    @State private var connection: DriveClient?
    @State private var saved:Account?
    @State private var listing = false
    var body: some View {
        Form {
            if let saved {
                Section("已保存的站点") {
                    Button { browse(saved) } label: { Label(saved.address,systemImage:"folder") }
                    Button("移除本机凭据",role:.destructive) {
                        do { try Keychain.remove(Drive.openlist.id); self.saved = nil }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
            Section {
                TextField("https://你的站点",text:$address).keyboardType(.URL)
                Picker("登录方式",selection:$mode) {
                    Text("账号").tag(0)
                    Text("令牌").tag(1)
                    Text("访客").tag(2)
                }.pickerStyle(.segmented).onChange(of:mode) { _,_ in password = ""; otp = "" }
                if mode == 0 {
                    TextField("站点用户名",text:$user)
                    SecureField("站点密码",text:$password)
                    TextField("动态验证码（可选）",text:$otp).keyboardType(.numberPad)
                } else if mode == 1 {
                    SecureField("站点访问令牌",text:$password)
                }
                if mode != 2 { Toggle("在钥匙串中保留会话",isOn:$remember) }
                Button {
                    Task { await connect() }
                } label: {
                    HStack {
                        Text("连接并浏览")
                        if working { Spacer(); ProgressView() }
                    }
                }.disabled(address.trimmed.isEmpty || (mode != 2 && password.isEmpty))
            } header: { Text("连接挂载服务") } footer: {
                Text("需要已有的 OpenList 或 AList 服务。填写你信任的站点地址和站点凭据，不要填网盘密码。只读取目录和下载所选文档。")
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("OpenList / AList").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let item = Keychain.load(Drive.openlist.id)
            if !item.address.isEmpty { saved = item }
        }
        .navigationDestination(isPresented:$listing) {
            if let connection { DirectoryScreen(client:connection,finish:finish) }
        }
        .disabled(working)
    }
    func browse(_ a: Account) {
        connection = DriveClient(provider:.openlist,account:a)
        listing = true
    }
    func connect() async {
        working = true
        error = ""
        defer { working = false }
        do {
            var account = Account(address:address.trimmed,secret:mode == 1 ? password.trimmed : "")
            let mount = try MountService(account)
            if mode == 0 { account = try await mount.login(user:user,password:password,otp:otp) }
            if remember && mode != 2 { try Keychain.save(Drive.openlist.id,account); saved = account }
            password = ""
            otp = ""
            browse(account)
        } catch { self.error = error.localizedDescription }
    }
}

private struct DriveEntry:View {
    let provider:Drive
    let finish:(String)->Void
    @State private var manage = false
    static func route(_ drive:Drive) -> (DriveClient,Remote?)? {
        if let pin = UserDefaults.standard.stringArray(forKey:"mount."+drive.id), pin.count == 5,
           let source = Drive(rawValue:pin[0]), source == .openlist || source == .dav {
            let a = Keychain.load(source.id)
            if !a.secret.isEmpty && a.address == pin[1] && a.user == pin[2] {
                return (DriveClient(provider:source,account:a),pin[3].isEmpty ? nil : Remote(name:pin[4],key:pin[3],folder:true))
            }
        }
        let a = Keychain.load(drive.id)
        return a.secret.isEmpty ? nil : (DriveClient(provider:drive,account:a),nil)
    }
    var body:some View {
        if !manage, let data = UserDefaults.standard.data(forKey:"folder."+provider.id) {
            FolderShelf(provider:provider,bookmark:data,finish:finish)
        } else if !manage, let (client,dir) = Self.route(provider) {
            DirectoryScreen(client:client,finish:finish,initialFolder:dir)
                .toolbar {
                    Menu {
                        Button("管理连接") { manage = true }
                        if client.provider != provider {
                            Button("取消目录绑定") {
                                UserDefaults.standard.removeObject(forKey:"mount."+provider.id)
                                manage = true
                            }
                        }
                    } label: { Image(systemName:"gearshape") }
                }
        } else if provider == .openlist { MountPanel(finish:finish) }
        else { DrivePanel(provider:provider,finish:finish) }
    }
}

private struct TransferList:View {
    @EnvironmentObject var store:Store
    @State private var ready:[URL] = []
    @State private var result = ""
    @ObservedObject var queue = Transfers.shared
    @State private var link = ""
    @State private var name = ""
    var body:some View {
        Form {
            Section {
                TextField("HTTPS 文件直链",text:$link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("文件名，如 渡口.epub",text:$name)
                Button("开始后台下载") {
                    guard let url = URL(string:link.trimmed) else { queue.note("链接无效"); return }
                    do {
                        try queue.start(url,name:name.trimmed.isEmpty ? url.lastPathComponent : name.trimmed)
                        link = ""
                        name = ""
                    } catch { queue.note(error.localizedDescription) }
                }
            } footer: { Text("支持 HTTPS 原文件，单本 64 MB 内。也可在阿里直连或 OpenList 原生目录长按书籍。切到后台可继续，强制退出可能中断。") }
            Section("下载任务") {
                ForEach(queue.running.keys.sorted(),id:\.self) { id in
                    VStack(alignment:.leading,spacing:10) {
                        Text(queue.running[id] ?? "").font(.subheadline).monospacedDigit()
                        if let n = queue.fractions[id] { ProgressView(value:n) }
                        HStack {
                            Button(queue.paused.contains(id) ? "继续" : "暂停") { queue.toggle(id) }
                            Spacer()
                            Button("取消",role:.destructive) { queue.cancel(id) }
                        }.buttonStyle(.borderless)
                    }
                }
                Text(queue.status.isEmpty ? "暂无下载" : queue.status).foregroundStyle(.secondary)
            }
            if !queue.failures.isEmpty {
                Section("下载失败 · 链接失效时请重新获取") {
                    ForEach(queue.failures.keys.sorted(),id:\.self) { id in
                        HStack {
                            Text(queue.failures[id] ?? "")
                            Spacer()
                            Button("重试") { queue.retry(id) }
                            Button("移除") { queue.forget(id) }
                        }.buttonStyle(.borderless)
                    }
                }
            }
            Section("本机文件 · 点按加入书库") {
                if !result.isEmpty { Text(result) }
                ForEach(ready,id:\.self) { file in
                    Button(file.lastPathComponent) { Task { result = await store.importURLs([file]) } }
                }
            }
        }.navigationTitle("下载中心").onAppear { queue.refresh(); ready = Store.droppedFiles() }
            .onChange(of:queue.running.count) { _,_ in ready = Store.droppedFiles() }
            .onChange(of:queue.status) { _,_ in ready = Store.droppedFiles() }
    }
}

private struct FolderShelf:View {
    let provider:Drive
    let bookmark:Data
    let finish:(String)->Void
    @EnvironmentObject var store:Store
    @Environment(\.dismiss) var dismiss
    @State private var root:URL?
    @State private var scoped = false
    @State private var stack = [URL]()
    @State private var items = [URL]()
    @State private var query = ""
    @State private var note = ""
    @State private var loading = false
    var body:some View {
        List {
            if !stack.isEmpty {
                Button("上一级",systemImage:"arrow.turn.up.left") { stack.removeLast(); query = "" }
            }
            if !note.isEmpty { Text(note).foregroundStyle(.secondary) }
            ForEach(items.filter { query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query) },id:\.self) { file in
                Button {
                    if file.hasDirectoryPath { stack.append(file); query = "" }
                    else { Task { finish(await store.importURLs([file])) } }
                } label: {
                    HStack {
                        Image(systemName:file.hasDirectoryPath ? "folder.fill" : "doc.text").frame(width:28)
                        Text(file.lastPathComponent).foregroundStyle(.primary).lineLimit(2)
                        Spacer()
                        Image(systemName:file.hasDirectoryPath ? "chevron.right" : "arrow.down.circle")
                    }.padding(.vertical,5)
                }
            }
        }.searchable(text:$query,prompt:"搜索当前目录")
        .navigationTitle((stack.last ?? root)?.lastPathComponent ?? provider.id)
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if loading { ProgressView() } }
        .toolbar {
            Menu {
                Button("解除文件夹绑定",role:.destructive) {
                    UserDefaults.standard.removeObject(forKey:"folder."+provider.id)
                    dismiss()
                }
            } label: { Image(systemName:"ellipsis.circle") }
        }
        .task(id:stack) { await reload() }
        .refreshable { await reload() }
        .onDisappear { if scoped { root?.stopAccessingSecurityScopedResource() }; scoped = false; root = nil }
    }
    func reload() async {
        loading = true
        note = ""
        items = []
        defer { if !Task.isCancelled { loading = false } }
        do {
            if root == nil {
                var stale = false
                let url = try URL(resolvingBookmarkData:bookmark,options:.withoutUI,relativeTo:nil,bookmarkDataIsStale:&stale)
                scoped = url.startAccessingSecurityScopedResource()
                root = url
                if stale, let data = try? url.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil) {
                    UserDefaults.standard.set(data,forKey:"folder."+provider.id)
                }
            }
            guard let dir = stack.last ?? root else { return }
            let list = try await Task.detached(priority:.userInitiated) { () throws -> [URL] in
                let keys:Set<URLResourceKey> = [.isDirectoryKey,.isSymbolicLinkKey,.isRegularFileKey]
                let files = try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles)
                return files.compactMap { file -> URL? in
                    guard let info = try? file.resourceValues(forKeys:keys),info.isSymbolicLink != true else { return nil }
                    if info.isDirectory == true { return dir.appendingPathComponent(file.lastPathComponent,isDirectory:true) }
                    return info.isRegularFile == true && BookFormat.named(file.lastPathComponent) != nil ? file : nil
                }.sorted {
                    if $0.hasDirectoryPath != $1.hasDirectoryPath { return $0.hasDirectoryPath }
                    return $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                }
            }.value
            try Task.checkCancellation()
            items = list
            if list.isEmpty { note = "此目录没有可导入的书籍" }
        } catch { if !Task.isCancelled { note = "目录不可用，请检查网盘登录或解除绑定后重选。" } }
    }
}
