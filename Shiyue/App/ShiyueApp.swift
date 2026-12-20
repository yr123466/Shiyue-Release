import SwiftUI

@main
struct ShiyueApp: App {
    @UIApplicationDelegateAdaptor(TransferDelegate.self) var transferDelegate
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase
    @State private var tab = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var prompt: ReaderRelease? {
        guard phase == .active,store.opened == nil,!store.busy,store.notice == nil else { return nil }
        return store.updatePrompt
    }
    var body: some Scene {
        WindowGroup {
            Group {
                if let message = store.failure {
                    ContentUnavailableView("书库暂时无法打开",systemImage:"externaldrive.badge.exclamationmark",description:Text(message))
                } else {
                    TabView(selection:$tab) {
                        ShelfScreen(tab:$tab,library:false).tabItem { Label("阅读",systemImage:"book.fill") }.tag(0)
                        ShelfScreen(tab:$tab,library:true).tabItem { Label("书库",systemImage:"books.vertical.fill") }.tag(1)
                        NavigationStack { NotebookView() }.tabItem { Label("摘抄",systemImage:"highlighter") }.tag(2)
                        SettingsScreen().tabItem { Label("我的",systemImage:"person.crop.circle.fill") }.tag(3)
                            .badge(store.update == nil ? 0 : 1)
                    }
                    .disabled(store.busy || prompt != nil)
                    .accessibilityHidden(prompt != nil)
                    .overlay { if store.busy { LoadingBox() } }
                    .overlay {
                        if let prompt {
                            UpdatePopup(release:prompt)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with:.scale(scale:0.97)))
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration:0.22),value:prompt?.id)
                    .fullScreenCover(item:$store.opened, onDismiss:{ store.scheduleSync() }) { entry in
                        ReaderScreen(entry:entry)
                    }
                    .alert("拾阅",isPresented:Binding(get:{store.notice != nil},set:{ if !$0 { store.notice = nil } })) {
                        Button("好") { store.notice = nil }
                    } message: { Text(store.notice ?? "") }
                    .onOpenURL { url in
                        guard url.isFileURL else { return }
                        tab = 1
                        Task { store.notice = await store.importURLs([url]) }
                    }
                }
            }
            .tint(.readerAccent)
            .environmentObject(store)
            .onChange(of:phase,initial:true) { _, phase in
                if phase == .active { store.active(); Transfers.shared.refresh() }
            }
        }
    }
}

extension Color {
    static let readerAccent = Color(uiColor:UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red:1,green:0.59,blue:0.32,alpha:1) : UIColor(red:0.79,green:0.26,blue:0.06,alpha:1)
    })
    static let leafPaper = Color(uiColor:UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white:0.063,alpha:1) : UIColor(red:0.997,green:0.993,blue:0.984,alpha:1)
    })
    static let pine = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red:0.44,green:0.83,blue:0.75,alpha:1)
          : UIColor(red:0.07,green:0.41,blue:0.36,alpha:1)
    })
    static let card = Color(uiColor:.secondarySystemGroupedBackground)
    static let canvas = Color(uiColor:.systemGroupedBackground)
}

struct LoadingBox: View {
    var body: some View {
        ProgressView("正在处理").padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
    }
}

final class TransferDelegate:NSObject, UIApplicationDelegate {
    func application(_ application:UIApplication,handleEventsForBackgroundURLSession identifier:String,completionHandler:@escaping () -> Void) {
        Transfers.shared.completion = completionHandler
        Transfers.shared.refresh()
    }
}

final class Transfers:NSObject, ObservableObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = Transfers()
    var completion:(()->Void)?
    @Published var paused = Set<Int>()
    @Published var fractions = [Int:Double]()
    @Published var failures = [Int:String]()
    private var retryLinks = [Int:URL]()
    func toggle(_ id:Int) {
        session.getAllTasks { tasks in
            DispatchQueue.main.async {
                guard let task = tasks.first(where:{ $0.taskIdentifier == id }) else { return }
                if task.state == .running { task.suspend(); self.paused.insert(id) }
                else if task.state == .suspended { task.resume(); self.paused.remove(id) }
            }
        }
    }
    func forget(_ id:Int) { failures[id] = nil; retryLinks[id] = nil }
    func retry(_ id:Int) {
        guard let url = retryLinks[id], let name = failures[id] else { return }
        do { try start(url,name:name); forget(id) } catch { note(error.localizedDescription) }
    }
    func failed(_ task:URLSessionTask) {
        if let url = task.originalRequest?.url,let name = task.taskDescription {
            retryLinks[task.taskIdentifier] = url
            failures[task.taskIdentifier] = name
        }
    }
    @Published var running:[Int:String] = [:]
    @Published var status = UserDefaults.standard.string(forKey:"transferResult") ?? ""
    private lazy var session:URLSession = {
        let cfg = URLSessionConfiguration.background(withIdentifier:"app.shiyue.books.v1")
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        cfg.sessionSendsLaunchEvents = true
        cfg.isDiscretionary = false
        return URLSession(configuration:cfg,delegate:self,delegateQueue:.main)
    }()
    func note(_ text:String) {
        status = text
        UserDefaults.standard.set(text,forKey:"transferResult")
    }
    func refresh() {
        session.getAllTasks { tasks in
            DispatchQueue.main.async {
                for task in tasks where task.state == .running || task.state == .suspended {
                    if task.state == .suspended { self.paused.insert(task.taskIdentifier) }
                    self.running[task.taskIdentifier] = task.taskDescription ?? "正在下载"
                }
            }
        }
    }
    func start(_ url:URL,name:String) throws {
        let safe = (name as NSString).lastPathComponent
        guard url.scheme == "https",url.host != nil,url.user == nil,url.password == nil,
              !safe.hasPrefix("."),BookFormat.named(safe) != nil else { throw ReaderError("请使用 HTTPS 直链，并填写含扩展名的书名。") }
        let task = session.downloadTask(with:url)
        task.taskDescription = safe
        running[task.taskIdentifier] = safe
        task.resume()
        note("完成后，在导入页点「导入我的 iPhone 中的书」。")
    }
    func cancel(_ id:Int) {
        session.getAllTasks { tasks in tasks.first { $0.taskIdentifier == id }?.cancel() }
    }
    func urlSession(_ session:URLSession,downloadTask task:URLSessionDownloadTask,didWriteData bytesWritten:Int64,totalBytesWritten n:Int64,totalBytesExpectedToWrite total:Int64) {
        if max(n,total) > Int64(Limits.source) { task.cancel(); note("超过 64 MB，下载已停止。"); return }
        if total > 0 { fractions[task.taskIdentifier] = min(1,Double(n)/Double(total)) }
        let suffix = total > 0 ? " · " + String(min(100,n*100/total)) + "%" : ""
        running[task.taskIdentifier] = (task.taskDescription ?? "") + " · " + ByteCountFormatter.string(fromByteCount:n,countStyle:.file) + suffix
    }
    func urlSession(_ session:URLSession,downloadTask task:URLSessionDownloadTask,didFinishDownloadingTo location:URL) {
        guard let response = task.response as? HTTPURLResponse, [200,206].contains(response.statusCode),
              response.url?.scheme == "https", response.mimeType != "text/html",
              let size = try? location.resourceValues(forKeys:[.fileSizeKey]).fileSize,size > 0,size <= Limits.source,
              let name = task.taskDescription else { failed(task); note("文件不可用或链接已过期，请重新获取。"); return }
        var dest = Store.inbox.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath:dest.path) { dest = Store.inbox.appendingPathComponent(String(UUID().uuidString.prefix(6))+"-"+name) }
        do { try FileManager.default.moveItem(at:location,to:dest); note("已下载 " + dest.lastPathComponent + "，请从本机目录导入。") }
        catch { note(error.localizedDescription) }
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
        paused.remove(task.taskIdentifier)
        fractions[task.taskIdentifier] = nil
        running[task.taskIdentifier] = nil
        guard let e = error as NSError? else { return }
        if e.code == NSURLErrorCancelled { return }
        if let data = e.userInfo[NSURLSessionDownloadTaskResumeData] as? Data, task.taskDescription != nil,
           task.countOfBytesReceived > 0, task.priority != URLSessionTask.lowPriority {
            let retry = session.downloadTask(withResumeData:data)
            retry.taskDescription = task.taskDescription
            retry.priority = URLSessionTask.lowPriority
            running[retry.taskIdentifier] = retry.taskDescription
            retry.resume()
        } else { failed(task); note("下载中断，请检查网络并重新获取链接。") }
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session:URLSession) {
        DispatchQueue.main.async { let done = self.completion; self.completion = nil; done?() }
    }
}


struct UpdatePopup:View {
    @EnvironmentObject var store:Store
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.openURL) private var openURL
    @State private var failed = false
    let release:ReaderRelease
    private var canOfferInstaller:Bool {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return v.majorVersion == 17 && v.minorVersion == 0 && v.patchVersion == 0 && release.installer != nil
    }
    private var tint:LinearGradient {
        LinearGradient(colors:[Color(red:0.99,green:0.36,blue:0.25), Color(red:0.83,green:0.16,blue:0.14)],
                       startPoint:.topLeading,endPoint:.bottomTrailing)
    }
    var body:some View {
        ZStack {
            Color.black.opacity(0.31).ignoresSafeArea().accessibilityHidden(true)
            ViewThatFits(in:.vertical) {
                content.fixedSize(horizontal:false,vertical:true)
                ScrollView { content }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxWidth:408)
            .background(opaque ? AnyShapeStyle(Color(uiColor:.secondarySystemBackground)) : AnyShapeStyle(.regularMaterial))
            .clipShape(RoundedRectangle(cornerRadius:34,style:.continuous))
            .overlay { RoundedRectangle(cornerRadius:34,style:.continuous).stroke(.white.opacity(0.32),lineWidth:0.8) }
            .shadow(color:.black.opacity(0.18),radius:28,y:12)
            .padding(.horizontal,20).padding(.vertical,12)
        }
        .accessibilityElement(children:.contain).accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { store.postponeUpdate() }
        .onAppear { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil) }
    }
    private var content:some View {
        VStack(spacing:0) {
            Image(systemName:"arrow.down").font(.system(size:29,weight:.heavy,design:.rounded))
                .foregroundStyle(.white).frame(width:60,height:60)
                .background(tint,in:Circle()).accessibilityHidden(true).padding(.bottom,17)
            Text(release.headline()).font(.title2.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            Text(release.comparison()).font(.subheadline.weight(.medium)).monospacedDigit()
                .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top,6)
            if !release.changes.isEmpty {
                VStack(alignment:.leading,spacing:8) {
                    ForEach(Array(release.changes.prefix(3).enumerated()),id:\.offset) { _,line in
                        HStack(alignment:.firstTextBaseline,spacing:9) {
                            Circle().fill(Color.readerAccent).frame(width:5,height:5).offset(y:-3)
                            Text(line).font(.subheadline).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,19)
            } else { Divider().padding(.vertical,18) }
            Text(canOfferInstaller ? "仅已启用 TrollStore URL Scheme 的设备可跳转安装。" : "下载后需自行签名安装，建议先备份书库。")
                .foregroundStyle(.secondary).font(.footnote).multilineTextAlignment(.center)
            if failed { Text("无法打开链接，请从 GitHub 发布页下载。").font(.footnote).foregroundStyle(.red).padding(.top,4) }
            Button {
                if canOfferInstaller, let url = release.installer { launch(url) }
                else { launch(release.ipa) }
            } label: {
                HStack(spacing:6) {
                    Text(canOfferInstaller ? "用 TrollStore 安装" : "下载 IPA").bold().multilineTextAlignment(.center)
                    if !type.isAccessibilitySize,!canOfferInstaller,let bytes = release.size {
                        Text("· " + ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)).font(.subheadline.weight(.medium))
                    }
                }.frame(maxWidth:.infinity).padding(.vertical,15).foregroundStyle(.white).background(tint,in:Capsule())
            }.buttonStyle(.plain).padding(.top,16)
            Button { launch(canOfferInstaller ? release.ipa : release.page) } label: {
                Text(canOfferInstaller ? "下载 IPA 手动安装" : "查看完整更新说明")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.readerAccent)
                    .frame(maxWidth:.infinity,minHeight:46).contentShape(Rectangle())
            }
            Button { store.postponeUpdate() } label: {
                Text("稍后").font(.body).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
            }
        }.buttonStyle(.plain).padding(.horizontal,23).padding(.top,27).padding(.bottom,11)
    }
    private func launch(_ url:URL) {
        openURL(url) { ok in
            if ok && url == release.ipa { store.postponeUpdate() }
            failed = !ok
        }
    }
}
