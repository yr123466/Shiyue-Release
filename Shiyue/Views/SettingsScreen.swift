import SwiftUI
import UniformTypeIdentifiers

private struct PreferenceLabel:View {
    let title:String
    let symbol:String
    let tint:Color
    init(_ title:String,_ symbol:String,_ tint:Color) { self.title = title; self.symbol = symbol; self.tint = tint }
    var body:some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName:symbol).resizable().scaledToFit().fontWeight(.semibold).foregroundStyle(.white)
                .frame(width:19,height:17)
                .frame(width:29,height:29).background(tint.gradient,in:RoundedRectangle(cornerRadius:7))
        }
    }
}

struct SettingsScreen:View {
    @EnvironmentObject var store:Store
    @AppStorage("autoDAV") private var autoDAV = false
    @AppStorage("dailyBackup") private var dailyBackup = false
    var body:some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { UpdatesPanel() } label: {
                        HStack(spacing:15) {
                            ReaderGlyph(side:60)
                            VStack(alignment:.leading,spacing:4) {
                                Text("拾阅").font(.title3.weight(.semibold))
                                Text("版本 \(AppVersion.current.label) · 构建 \(AppVersion.current.build)")
                                    .foregroundStyle(.secondary).font(.footnote)
                            }
                            Spacer(minLength:4)
                            if store.update != nil { Image(systemName:"arrow.down.circle.fill").foregroundStyle(Color.readerAccent) }
                        }.padding(.vertical,7)
                    }.accessibilityLabel("检查更新")
                }
                Section("阅读") {
                    NavigationLink { StatsScreen() } label: { PreferenceLabel("阅读统计","chart.bar.fill",.mint) }
                    NavigationLink { StylePanel() } label: { PreferenceLabel("阅读排版","textformat.size",.orange) }
                    NavigationLink { FontSettings() } label: { PreferenceLabel("字体与回退","textformat",.indigo) }
                    NavigationLink {
                        List {
                            Label("轻点左右两侧，或左右滑动翻页。",systemImage:"hand.draw")
                            Label("轻点中间显示阅读菜单，右上角可添加书签。",systemImage:"bookmark")
                            Label("长按选字，拖动两端调整，选「跨页选文」可展开整节。",systemImage:"highlighter")
                            Label("宽屏可在右侧打开摘抄。排版中可切换双页、滚动和翻页手势。",systemImage:"book.pages")
                            Label("在目录中搜索原文，左滑书签可删除。",systemImage:"text.magnifyingglass")
                            Label("长按封面可改书名、分组、换封面或移除。",systemImage:"books.vertical")
                            Label("净化只改变这本书的显示内容。",systemImage:"wand.and.stars")
                        }.navigationTitle("阅读手势")
                    } label: { PreferenceLabel("使用提示","questionmark",.cyan) }
                }
                Section("书库与数据") {
                    NavigationLink { SyncPreferences() } label: {
                        LabeledContent { Text(autoDAV ? "自动" : "手动") } label: {
                            PreferenceLabel("多设备同步","arrow.triangle.2.circlepath",.blue)
                        }
                    }
                    NavigationLink { BackupPreferences() } label: {
                        LabeledContent { if dailyBackup { Text("每日") } } label: {
                            PreferenceLabel("备份与恢复","externaldrive.fill",.teal)
                        }
                    }.accessibilityLabel("备份与恢复")
                }
                Section("关于拾阅") {
                    NavigationLink { UpdatesPanel() } label: {
                        HStack {
                            PreferenceLabel("软件更新","arrow.down",.gray)
                            Spacer()
                            if let release = store.update {
                                Text("构建 \(release.build)").font(.subheadline).foregroundStyle(Color.readerAccent)
                            }
                        }
                    }
                    NavigationLink { AboutReader() } label: { PreferenceLabel("作者与致谢","heart.fill",.pink) }
                    Link(destination:UpdateClient.current.releases) { PreferenceLabel("GitHub 发布页","safari.fill",.blue) }
                        .foregroundStyle(.primary)
                }
            }.navigationTitle("我的")
        }
    }
}

private struct SyncPreferences:View {
    @AppStorage("syncNotebook") private var syncNotebook = false
    @EnvironmentObject var store:Store
    @AppStorage("autoDAV") private var autoDAV = false
    @State private var info = ""
    var body:some View {
        Form {
                Section {
                    NavigationLink {
                        DrivePanel(provider:.dav) { info = $0 }
                    } label: { Label("WebDAV 连接",systemImage:"externaldrive.connected.to.line.below") }
                    Toggle("同步摘抄与笔记",isOn:$syncNotebook).disabled(store.syncing)
                    Toggle("自动同步进度与书签",isOn:$autoDAV).onChange(of:autoDAV) { _,enabled in
                        if enabled { Task { await store.sync() } }
                    }
                    Button {
                        Task { await store.sync() }
                    } label: {
                        HStack {
                            Label("立即同步",systemImage:"arrow.triangle.2.circlepath")
                            Spacer()
                            if store.syncing { ProgressView() }
                        }
                    }.disabled(store.syncing)
                } header: { Text("多设备同步") } footer: {
                    Text(store.syncMessage + "\n两台设备连接同一 WebDAV 目录并导入相同原件。默认只同步书籍指纹、进度与书签。开启摘抄同步后，选文、笔记、书名和作者会以明文 JSON 存入 ShiyueNotes 目录。关闭后保留已有云端副本。")
                }
        }
        .navigationTitle("多设备同步").navigationBarTitleDisplayMode(.inline)
        .alert("拾阅",isPresented:Binding(get:{ !info.isEmpty },set:{if !$0 { info = "" }})) {
            Button("好") {}
        } message: { Text(info) }
    }
}

private struct BackupPreferences: View {
    @EnvironmentObject var store:Store
    @State private var info = ""
    @AppStorage("dailyBackup") private var dailyBackup = false
    @State private var localFiles:[URL] = []
    @State private var removal:URL?
    @State private var confirmSave = false
    @Environment(\.scenePhase) private var phase
    private func refreshFiles() {
        localFiles = ((try? FileManager.default.contentsOfDirectory(at:Store.inbox,includingPropertiesForKeys:nil)) ?? [])
            .filter { BackupFiles.isBackup($0,in:Store.inbox) }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    private func saveLocal() {
        Task {
            do {
                let url = try await store.backup()
                defer { try? FileManager.default.removeItem(at:url) }
                try FileManager.default.moveItem(at:url,to:Store.inbox.appendingPathComponent(url.lastPathComponent))
                refreshFiles()
            } catch { info = error.localizedDescription }
        }
    }
    private func backupRow(_ url:URL,automatic:Bool) -> some View {
        HStack(spacing:14) {
            Button { restoreFile = url } label: {
                VStack(alignment:.leading,spacing:4) {
                    Text(url.lastPathComponent).font(.subheadline).lineLimit(2).truncationMode(.middle)
                    Text(details(url,automatic:automatic)).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(url.lastPathComponent)
            Menu {
                Button("合并恢复",systemImage:"arrow.counterclockwise") { restoreFile = url }
                ShareLink(item:url) { Label("分享备份",systemImage:"square.and.arrow.up") }
                Button("删除备份",systemImage:"trash",role:.destructive) { removal = url }
            } label: { Image(systemName:"ellipsis.circle").frame(width:44,height:44) }
                .buttonStyle(.borderless).accessibilityLabel("备份操作")
        }.swipeActions(edge:.trailing,allowsFullSwipe:false) {
            Button("删除",role:.destructive) { removal = url }
        }.disabled(store.archiving || store.syncing)
    }
    private func details(_ url:URL,automatic:Bool) -> String {
        let attrs = try? url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        let size = ByteCountFormatter.string(fromByteCount:Int64(attrs?.fileSize ?? 0),countStyle:.file)
        let date = attrs?.contentModificationDate?.formatted(date:.numeric,time:.shortened) ?? ""
        return (automatic ? "自动" : "本机") + " · " + date + " · " + size
    }
    @State private var picking = false
    @State private var restoreFile: URL?
    @State private var export: ExportItem?
    private struct ExportItem: Identifiable { let url: URL; var id:URL { url } }
    var body: some View {
        Form {
                Section {
                    Button {
                        Task {
                            do { export = ExportItem(url:try await store.backup()) }
                            catch { info = error.localizedDescription }
                        }
                    } label: { Label("导出完整备份",systemImage:"square.and.arrow.up") }
                    Button("保存备份到本机") { confirmSave = true }
                        .alert("保存一份新的本机备份？",isPresented:$confirmSave) {
                            Button("取消",role:.cancel) {}
                            Button("保存") { saveLocal() }
                        }
                    Toggle("每日自动备份",isOn:$dailyBackup).onChange(of:dailyBackup) { _,on in
                        if on { Task { await store.dailyBackup() } }
                    }
                    Text("每天首次打开应用时保存，最多保留最近 3 份。自动备份随卸载删除。" + store.historyNote).font(.caption).foregroundStyle(.secondary)
                    Button { picking = true } label: { Label("从文件恢复",systemImage:"arrow.counterclockwise") }
                        .disabled(store.syncing)
                } header: { Text("书库备份") } footer: {
                    Text("包含原书、书库、摘抄、笔记、阅读记录、排版和净化规则。文件未加密，卸载前请导出到其他位置。")
                }
                Section {
                    if store.history.isEmpty && localFiles.isEmpty { Text("暂无本机备份").foregroundStyle(.secondary) }
                    ForEach(store.history,id:\.self) { url in backupRow(url,automatic:true) }
                    ForEach(localFiles,id:\.self) { url in backupRow(url,automatic:false) }
                } header: { Text("备份记录") } footer: {
                    Text("点击文件名确认恢复。左滑删除，点右侧菜单可以分享。")
                }
        }
            .navigationTitle("备份与恢复").navigationBarTitleDisplayMode(.inline)
            .onAppear { refreshFiles(); store.refreshHistory() }
            .onChange(of:phase) { _,state in
                if state == .active { refreshFiles(); store.refreshHistory() }
            }
            .disabled(store.busy || restoreFile != nil || !info.isEmpty)
            .safeAreaInset(edge:.bottom,spacing:0) { restorePanel }
            .alert("删除这份备份？",isPresented:Binding(get:{ removal != nil },set:{ if !$0 { removal = nil } }),presenting:removal) { url in
                Button("取消",role:.cancel) {}
                Button("删除",role:.destructive) {
                    do { try store.deleteBackup(url) }
                    catch { info = error.localizedDescription }
                    refreshFiles()
                }
            } message: { url in Text(url.lastPathComponent + "\n只删除这份文件，不影响书库和其他备份。删除后无法撤销。") }
            .sheet(isPresented:$picking) {
                SystemPicker(multiple:false,backup:true) { urls in
                    // Store the selection in the page itself, even if UIKit dismisses the sheet first.
                    if let url = urls.first { restoreFile = url }
                    picking = false
                }.ignoresSafeArea()
            }
            .sheet(item:$export) { item in
                ExportPicker(file:item.url).onDisappear { try? FileManager.default.removeItem(at:item.url) }
            }
    }

    @ViewBuilder private var restorePanel:some View {
        if let url = restoreFile {
            VStack(alignment:.leading,spacing:12) {
                Text("恢复这份备份？").font(.headline)
                Text(url.lastPathComponent).font(.subheadline).lineLimit(2).truncationMode(.middle)
                Text("保留其他书籍，合并进度和书签。同书的资料、净化规则和排版使用备份内容。")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                HStack(spacing:14) {
                    Button("取消",role:.cancel) { restoreFile = nil }
                        .buttonStyle(.bordered)
                    Spacer(minLength:0)
                    Button("合并恢复") { confirmRestore(url) }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.busy || store.syncing || store.archiving)
                }.controlSize(.large)
            }
            .padding(20).frame(maxWidth:.infinity,alignment:.leading)
            .background(.regularMaterial).overlay(alignment:.top) { Divider() }
        } else if !info.isEmpty {
            VStack(alignment:.leading,spacing:12) {
                Text(info).font(.body).fixedSize(horizontal:false,vertical:true)
                Button { info = "" } label: {
                    Text("好").frame(maxWidth:.infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
            }
            .padding(20).frame(maxWidth:.infinity,alignment:.leading)
            .background(.regularMaterial).overlay(alignment:.top) { Divider() }
        }
    }

    private func confirmRestore(_ url:URL) {
        guard restoreFile == url,!store.busy,!store.syncing,!store.archiving else { return }
        restoreFile = nil
        Task {
            do {
                try await store.restore(url)
                refreshFiles()
                store.refreshHistory()
                info = "已恢复，书库中有 \(store.shelf.books.count) 本书。"
            } catch { info = error.localizedDescription }
        }
    }
}

private struct ExportPicker: UIViewControllerRepresentable {
    let file:URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting:[file],asCopy:true)
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController,context:Context) {}
}


struct ReaderGlyph:View {
    let side:CGFloat
    var body:some View {
        Group {
            if let icon = UIImage(named:"AppIcon60x60") {
                Image(uiImage:icon).resizable().scaledToFill()
            } else {
                Image(systemName:"book.fill").font(.system(size:side*0.48,weight:.semibold))
                    .frame(width:side,height:side).foregroundStyle(.white).background(Color.pine.gradient)
            }
        }.frame(width:side,height:side).clipShape(RoundedRectangle(cornerRadius:side*0.224,style:.continuous))
            .accessibilityHidden(true)
    }
}

struct UpdatesPanel: View {
    @EnvironmentObject var store:Store
    @AppStorage("autoUpdates") private var autoUpdates = true
    @AppStorage("lastUpdateCheck") private var lastCheck:Double = 0
    @State private var error = ""
    @State private var saved = false
    var body: some View {
        Form {
            Section {
                VStack(spacing:10) {
                    ReaderGlyph(side:74)
                    Text("拾阅 \(AppVersion.current.label)").font(.title2.bold())
                    Text("当前构建 \(AppVersion.current.build)").font(.subheadline).foregroundStyle(.secondary)
                    if let release = store.update {
                        Button("查看更新 · 构建 \(release.build)") { store.updatePrompt = release }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                    if store.checking { ProgressView("正在检查更新…") }
                    else if !store.updateMessage.isEmpty {
                        Text(store.updateMessage).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }.frame(maxWidth:.infinity).padding(.vertical,12)
            }.listRowBackground(Color.clear)
            Section {
                Toggle("自动检查更新",isOn:$autoUpdates).onChange(of:autoUpdates) { _,on in
                    if on { Task { await store.checkUpdate() } }
                    else { store.updatePrompt = nil }
                }
                Button { Task { await store.checkUpdate() } } label: {
                    Label("立即检查更新",systemImage:"arrow.clockwise")
                }.disabled(store.checking)
                Link("GitHub 发布页",destination:UpdateClient.current.releases)
            } footer: {
                VStack(alignment:.leading,spacing:6) {
                    if lastCheck > 0 { Text("上次检查 " + Date(timeIntervalSince1970:lastCheck).formatted(date:.abbreviated,time:.shortened)) }
                    Text("启动时自动检查，阅读时不打扰。小幅更新只增加构建号。选择「稍后」会暂停提醒该构建 24 小时。")
                }
            }
            Section("官方渠道") {
                Link("拾阅主页",destination:URL(string:"https://yd.69yr.cn/")!)
                Link("反馈问题",destination:URL(string:"https://github.com/yr123466/Shiyue-Release/issues")!)
                if saved {
                    Button("清除旧版 GitHub 令牌",role:.destructive) {
                        do { try Keychain.remove("GitHub"); saved = false }
                        catch { self.error = error.localizedDescription }
                    }
                }
                if !error.isEmpty { Text(error) }
            }
        }.onAppear { saved = !Keychain.load("GitHub").secret.isEmpty }
            .navigationTitle("软件更新").navigationBarTitleDisplayMode(.inline)
    }
}


struct ReadingRing:View {
    let seconds:Int
    let minutes:Int
    var body:some View {
        GeometryReader { geo in
            let w = min(geo.size.width,geo.size.height)
            let amount = min(1,Double(seconds)/Double(max(1,minutes*60)))
            ZStack {
                Circle().stroke(Color.readerAccent.opacity(0.14),lineWidth:w*0.09)
                Circle().trim(from:0,to:amount).stroke(Color.readerAccent.gradient,style:StrokeStyle(lineWidth:w*0.09,lineCap:.round))
                    .rotationEffect(.degrees(-90))
                Image(systemName:amount >= 1 ? "checkmark" : "book.fill")
                    .font(.system(size:w*0.38,weight:.semibold)).foregroundStyle(Color.readerAccent)
            }.padding(w*0.05)
        }.accessibilityHidden(true)
    }
}

struct StatsScreen: View {
    @EnvironmentObject var store:Store
    @AppStorage("dailyMinutes") private var goal = 15
    @State private var selected = Shelf.day(Date())
    private var days: [Date] {
        (-6...0).compactMap { Calendar.current.date(byAdding:.day,value:$0,to:Date()) }
    }
    func seconds(_ date:Date) -> Int { store.shelf.seconds[Shelf.day(date)] ?? 0 }
    func duration(_ s:Int) -> String {
        s < 60 ? "\(s) 秒" : s < 3600 ? "\(s / 60) 分钟" : "\(s / 3600) 小时 \(s % 3600 / 60) 分钟"
    }
    var body: some View {
        List {
                Section {
                    HStack(spacing:20) {
                        ReadingRing(seconds:seconds(Date()),minutes:goal).frame(width:84,height:84)
                        VStack(alignment:.leading,spacing:6) {
                            Text("今日阅读").font(.subheadline).foregroundStyle(.secondary)
                            Text(duration(seconds(Date()))).font(.system(.title,design:.rounded,weight:.bold))
                            Text(seconds(Date()) >= goal*60 ? "今天的目标已达成" : "距离目标还有 " + duration(max(0,goal*60-seconds(Date()))))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical,12)
                    Stepper("每日目标 · \(goal) 分钟",value:$goal,in:5...180,step:5)
                }
                Section {
                    week
                } header:{ Text("近七天") } footer:{ Text("点按日期查看阅读时长。仅统计本机前台阅读时间。") }
                Section("阅读日历") {
                    ReadingCalendar(seconds:store.shelf.seconds,goal:goal)
                    LabeledContent("连续阅读", value:"\(store.shelf.streak(through:Date())) 天")
                    LabeledContent("达标天数", value:"\(store.shelf.seconds.values.filter { $0 >= goal * 60 }.count) 天")
                }
                Section("阅读概览") {
                    LabeledContent("摘抄",value:"\(store.shelf.notebook.items.count) 条")
                    LabeledContent("笔记",value:"\(store.shelf.notebook.items.values.filter { !$0.note.isEmpty }.count) 条")
                    LabeledContent("累计时长",value:duration(store.shelf.seconds.values.reduce(0,+)))
                    LabeledContent("书籍",value:"\(store.shelf.books.count) 本")
                    LabeledContent("已读完",value:"\(store.shelf.books.filter { store.reading($0.id).position?.fraction == 1 }.count) 本")
                    LabeledContent("书签",value:"\(store.shelf.books.reduce(0) { $0 + store.reading($1.id).visible.count }) 个")
                }
                Section {
                    ForEach(ranking) { book in
                        LabeledContent(book.title,value:duration(store.shelf.timeByBook[book.id] ?? 0))
                    }
                    if ranking.isEmpty { Text("打开书籍，开始记录每本书的阅读时间。").foregroundStyle(.secondary) }
                } header: { Text("按书籍") } footer: { Text("从 1.1.0 开始按书计时。此前的记录保留在日历与累计时长中。") }
        }.navigationTitle("阅读统计")
    }
    private var ranking: [Book] {
        let times = store.shelf.timeByBook
        return store.shelf.books.filter { times[$0.id] != nil }.sorted { (times[$0.id] ?? 0) > (times[$1.id] ?? 0) }
    }
    private var week:some View {
        let chosen = days.first { Shelf.day($0) == selected } ?? Date()
        let peak = max(60,days.map(seconds).max() ?? 0)
        return VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(chosen,format:.dateTime.month().day()).foregroundStyle(.secondary)
                Spacer()
                Text(duration(seconds(chosen))).bold().monospacedDigit()
            }
            HStack(alignment:.bottom,spacing:5) {
                ForEach(days,id:\.self) { day in
                    let active = Shelf.day(day) == selected
                    let n = seconds(day)
                    Button { selected = Shelf.day(day) } label: {
                        VStack(spacing:9) {
                            Capsule().fill(Color.readerAccent.opacity(active ? 1 : 0.35))
                                .frame(width:19,height:max(5,104*CGFloat(n)/CGFloat(peak)))
                            Text(day,format:.dateTime.weekday(.narrow)).font(.caption.weight(.medium))
                                .foregroundStyle(active ? Color.readerAccent : .secondary)
                        }.frame(maxWidth:.infinity).frame(height:142,alignment:.bottom).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityValue(duration(n))
                }
            }
        }.padding(.vertical,10)
    }
}

private struct AboutReader:View {
    @Environment(\.openURL) private var openURL
    @State private var mailUnavailable = false
    private var feedbackMail:URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey:"SYFeedbackEmail") as? String,
              !value.isEmpty else { return nil }
        var message = URLComponents()
        message.scheme = "mailto"
        message.path = value
        message.queryItems = [URLQueryItem(name:"subject",value:"拾阅反馈")]
        return message.url
    }
    var body:some View {
        List {
            Section {
                VStack(spacing:9) {
                    Image(systemName:"book.closed.fill").font(.system(size:31))
                        .foregroundStyle(.white).frame(width:68,height:68)
                        .background(Color.pine,in:RoundedRectangle(cornerRadius:17,style:.continuous))
                    Text("拾阅").font(.title2.weight(.semibold))
                    Text("版本 \(AppVersion.current.label) · 构建 \(AppVersion.current.build)")
                        .font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity).padding(.top,8)
            }.listRowBackground(Color.clear)
            Section {
                CreditRow(asset:"CreditAuthor",nickname:"亦然",role:"拾阅作者")
                if let address = feedbackMail, !mailUnavailable {
                    Button { openURL(address) { ok in mailUnavailable = !ok } } label: {
                        Label("邮件反馈",systemImage:"envelope")
                    }
                } else {
                    Link(destination:URL(string:"https://github.com/yr123466/Shiyue-Release/issues/new")!) {
                        Label("问题反馈",systemImage:"bubble.left.and.bubble.right")
                    }
                }
            } header: { Text("作者") }
            Section {
                CreditRow(asset:"CreditFirst",nickname:"ℳ꧔ꦿ 悟静 ꧔ꦿ᭄ℳ",role:"支持者")
                CreditRow(asset:"CreditSecond",nickname:"亦安知",role:"支持者")
            } header: { Text("特别感谢") } footer: { Text("感谢两位为拾阅提供支持，也谢谢每一位读者。") }
            Section {
                NavigationLink { AppreciationPage() } label: { Label("赞赏拾阅",systemImage:"heart.fill") }
                Link(destination:URL(string:"https://yd.69yr.cn/")!) { Label("拾阅官网",systemImage:"safari") }
                NavigationLink {
                    UsageLicense()
                } label: { Label("使用许可",systemImage:"doc.text") }
            }
        }.navigationTitle("作者与致谢").navigationBarTitleDisplayMode(.inline)
    }
}

private struct UsageLicense:View {
    private static let terms:String = {
        guard let file = Bundle.main.url(forResource:"LICENSE",withExtension:nil),
              let text = try? String(contentsOf:file,encoding:.utf8) else {
            return "仅限个人非商业使用。允许个人修改和免费分享。禁止倒卖 IPA、换皮售卖和收费代打包。完整条款请查看项目仓库。"
        }
        return text
    }()
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                Text(verbatim:Self.terms).font(.body).lineSpacing(6).textSelection(.enabled)
                Link("查看源码与许可",destination:URL(string:"https://github.com/yr123466/Shiyue-Release")!)
            }.frame(maxWidth:680,alignment:.leading).padding(22)
        }.navigationTitle("使用许可").navigationBarTitleDisplayMode(.inline)
    }
}

private struct CreditRow:View {
    let asset:String
    let nickname:String
    let role:String
    var body:some View {
        HStack(spacing:13) {
            ZStack {
                Circle().fill(Color.pine.opacity(0.1))
                if let avatar = UIImage(named:asset) {
                    Image(uiImage:avatar).resizable().scaledToFill()
                } else {
                    Text(asset == "CreditFirst" ? "悟" : String(nickname.prefix(1))).font(.headline).foregroundStyle(Color.pine)
                }
            }.frame(width:44,height:44).clipShape(Circle()).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                Text(nickname).font(.body.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                Text(role).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical,3)
    }
}

private struct AppreciationPage:View {
    private let url = URL(string:"https://zs.69yr.cn/")!
    @State private var copied = false
    var body:some View {
        ScrollView {
            VStack(spacing:20) {
                Image(systemName:"heart.fill").font(.system(size:40))
                    .foregroundStyle(Color.pine).frame(width:92,height:92)
                    .background(Color.pine.opacity(0.1),in:Circle()).padding(.top,42)
                Text("谢谢你喜欢拾阅").font(.title2.weight(.semibold))
                Text("如果拾阅陪你读完了一本好书，\n欢迎给作者一份鼓励。")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(5)
                Link(destination:url) {
                    Label("打开赞赏页",systemImage:"arrow.up.right.square").frame(maxWidth:.infinity).padding(.vertical,7)
                }.buttonStyle(.borderedProminent).controlSize(.large).padding(.top,16)
                Button(copied ? "已复制链接" : "复制赞赏链接") {
                    UIPasteboard.general.string = url.absoluteString
                    copied = true
                }
                Text("zs.69yr.cn · 赞赏自愿，不影响任何阅读功能")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.frame(maxWidth:430).padding(28).frame(maxWidth:.infinity)
        }.navigationTitle("赞赏拾阅").navigationBarTitleDisplayMode(.inline)
    }
}

private struct ReadingCalendar: View {
    let seconds: [String:Int]
    let goal: Int
    @State private var selected = Date()
    private var calendar: Calendar { Calendar(identifier:.gregorian) }
    private var start: Date { calendar.dateInterval(of:.month,for:selected)?.start ?? selected }
    private var first: Int { (calendar.component(.weekday,from:start) + 5) % 7 }
    private var count: Int { calendar.range(of:.day,in:.month,for:start)?.count ?? 0 }
    private func move(_ n:Int) { selected = calendar.date(byAdding:.month,value:n,to:start) ?? selected }

    var body: some View {
        VStack(spacing:12) {
            HStack {
                Button { move(-1) } label: { Image(systemName:"chevron.left").frame(width:40,height:40) }.accessibilityLabel("上个月")
                Spacer()
                Button { selected = Date() } label: { Text(selected,format:.dateTime.year().month(.wide)).bold() }
                Spacer()
                Button { move(1) } label: { Image(systemName:"chevron.right").frame(width:40,height:40) }
                    .accessibilityLabel("下个月").disabled(calendar.isDate(selected,equalTo:Date(),toGranularity:.month))
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:3),count:7),spacing:6) {
                ForEach(["一","二","三","四","五","六","日"],id:\.self) { Text($0).foregroundStyle(.secondary) }
                ForEach(0..<(count+first),id:\.self) { i in
                    if i < first { Color.clear.frame(height:30) }
                    else if let day = calendar.date(byAdding:.day,value:i-first,to:start) {
                        let value = seconds[Shelf.day(day)] ?? 0
                        let active = calendar.isDate(day,inSameDayAs:selected)
                        Button { selected = day } label: {
                            Text(String(i-first+1)).monospacedDigit().frame(width:30,height:30)
                                .foregroundStyle(value >= goal*60 ? Color.white : Color.primary)
                                .background(Color.readerAccent.opacity(value == 0 ? 0 : (value >= goal*60 ? 1 : 0.18)),in:Circle())
                                .overlay { if active { Circle().stroke(Color.primary,lineWidth:1.2) } }
                        }.accessibilityValue("\(value) 秒")
                    }
                }
            }.font(.footnote)
            let time = seconds[Shelf.day(selected)] ?? 0
            Text("\(Shelf.day(selected)) · \(time/60) 分 \(time%60) 秒").font(.footnote).foregroundStyle(.secondary)
        }.buttonStyle(.plain)
    }
}
