import SwiftUI
@preconcurrency import WebKit

// The provider owns sign-in. This view does not read cookies or inspect page content.
@MainActor final class WebDownloads: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let web: WKWebView
    @Published var host = ""
    @Published var message = ""
    @Published var working = false
    @Published var file: URL?
    private var destination: URL?
    private var active: WKDownload?
    @Published private(set) var received:Int64 = 0
    @Published private(set) var total:Int64 = 0
    @Published private(set) var filename = ""
    @Published private(set) var speed:Int64 = 0
    private var monitor:Task<Void,Never>?

    private func track(_ download:WKDownload, name:String, expected:Int64) {
        filename = name
        total = max(0,expected)
        received = 0
        speed = 0
        monitor?.cancel()
        monitor = Task { [weak self, weak download] in
            var last = ProcessInfo.processInfo.systemUptime
            var bytes:Int64 = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
                guard let self, let download, self.active === download else { return }
                let p = download.progress
                let n = max(self.received,p.completedUnitCount)
                if n > Int64(Limits.source) || p.totalUnitCount > Int64(Limits.source) {
                    self.cancelTransfer()
                    self.message = "文件超过 64 MB，已停止下载。"
                    return
                }
                if p.totalUnitCount > 0 { self.total = p.totalUnitCount }
                self.received = n
                let now = ProcessInfo.processInfo.systemUptime
                if now-last >= 1 {
                    self.speed = Int64(Double(n-bytes)/(now-last))
                    last = now
                    bytes = n
                }
            }
        }
    }
    func cancelTransfer() {
        guard let download = active else { return }
        monitor?.cancel()
        active = nil
        working = false
        let folder = destination?.deletingLastPathComponent()
        destination = nil
        download.cancel { _ in
            if let folder { try? FileManager.default.removeItem(at:folder) }
        }
        message = "下载已取消"
    }
    private static var sessions = [URL:WebDownloads]()
    static func session(_ url:URL) -> WebDownloads {
        if let session = sessions[url] { return session }
        let session = WebDownloads()
        sessions[url] = session
        return session
    }
    static func clearSessions() async {
        for session in sessions.values { session.stop() }
        sessions.removeAll()
        await WKWebsiteDataStore.default().removeData(ofTypes:WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince:.distantPast)
    }
    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        web = WKWebView(frame:.zero,configuration:config)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        host = webView.url?.host ?? ""
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { message = "网页未载入。可在网盘 App 导出原文件后从「文件」导入。" }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme ?? ""
        guard ["https","about","blob","data"].contains(scheme) else {
            decisionHandler(.cancel)
            message = "网页请求跳转至外部应用。也可以从网盘 App 导出文件。"
            return
        }
        decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let name = response.response.suggestedFilename ?? ""
        let supported = BookFormat.named(name) != nil && response.response.mimeType != "text/html"
        decisionHandler((supported || !response.canShowMIMEType) ? .download : .allow)
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let name = (suggestedFilename as NSString).lastPathComponent
        guard active == nil, file == nil, BookFormat.named(name) != nil,
              response.expectedContentLength <= Int64(Limits.source), response.mimeType != "text/html" else {
            completionHandler(nil)
            message = "请一次下载一份 64 MB 以内的受支持文档。"
            return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let url = folder.appendingPathComponent(name)
            active = download
            destination = url
            track(download,name:name,expected:response.expectedContentLength)
            working = true
            message = "正在下载 \(name)"
            completionHandler(url)
        } catch { message = "无法创建临时目录。"; completionHandler(nil) }
    }
    func downloadDidFinish(_ download: WKDownload) {
        guard download === active else { return }
        monitor?.cancel()
        working = false
        active = nil
        guard let url = destination, let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size > 0, size <= Limits.source else {
            clearTemp()
            message = "下载文件为空、不可读或超过 64 MB。"
            return
        }
        file = url
        destination = nil
        message = ""
    }
    func download(_ download: WKDownload,didFailWithError error: Error,resumeData: Data?) {
        guard download === active else { return }
        monitor?.cancel()
        working = false
        active = nil
        clearTemp()
        message = "下载失败，请检查网盘权限或从「文件」导入。"
    }
    func clearTemp() {
        if let url = destination ?? file { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
        destination = nil
        file = nil
    }
    func stop() {
        web.stopLoading()
        cancelTransfer()
        message = ""
        clearTemp()
    }
}
private struct HostedWeb: UIViewRepresentable {
    let surface: WKWebView
    func makeUIView(context: Context) -> WKWebView { surface }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct DriveBrowser: View {
    let url: URL
    let finish: (String) -> Void
    @EnvironmentObject var store: Store
    @StateObject private var browser:WebDownloads
    @MainActor init(url:URL,finish:@escaping (String)->Void) {
        self.url = url
        self.finish = finish
        _browser = StateObject(wrappedValue:WebDownloads.session(url))
    }
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Button { browser.web.goBack() } label: { Image(systemName:"chevron.left").frame(width:36,height:34) }
                    .accessibilityLabel("网页后退")
                Spacer()
                Text(browser.host.nonempty(url.host ?? "")).lineLimit(1).font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button { browser.web.reload() } label: { Image(systemName:"arrow.clockwise").frame(width:36,height:34) }
                    .accessibilityLabel("刷新网页")
            }.padding(.horizontal)
            HostedWeb(surface:browser.web)
            if browser.working {
                TransferPanel(browser:browser)
             } else if let file = browser.file {
                VStack(alignment:.leading,spacing:10) {
                    Label("下载完成",systemImage:"checkmark.circle.fill").foregroundStyle(Color.pine)
                    Text(file.lastPathComponent).font(.subheadline).lineLimit(2).truncationMode(.middle)
                    HStack {
                        Button("移除") { browser.clearTemp() }
                        Spacer()
                        Button("加入书架") {
                            Task {
                                let result = await store.importURLs([file])
                                browser.clearTemp()
                                finish(result)
                            }
                        }.buttonStyle(.borderedProminent)
                    }
                }.padding().background(.regularMaterial)
            } else {
                Text(browser.message.nonempty("选择原文件下载 · 单本上限 64 MB"))
                    .font(.footnote).foregroundStyle(.secondary).padding(12)
            }
        }
        .interactiveDismissDisabled(browser.working)
        .navigationTitle("网盘导入").navigationBarTitleDisplayMode(.inline)
        .onAppear { if browser.web.url == nil { browser.web.load(URLRequest(url:url)) } }
        .onDisappear { if !browser.working { browser.stop() } }
    }
}

private struct TransferPanel:View {
    @ObservedObject var browser:WebDownloads
    private func size(_ n:Int64) -> String {
        ByteCountFormatter.string(fromByteCount:n,countStyle:.file)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                Image(systemName:"arrow.down.doc.fill").font(.title2).foregroundStyle(Color.pine)
                    .frame(width:42,height:46).background(Color.pine.opacity(0.1),in:RoundedRectangle(cornerRadius:11))
                VStack(alignment:.leading,spacing:3) {
                    Text(browser.filename).font(.subheadline.weight(.medium)).lineLimit(2).truncationMode(.middle)
                    Text(browser.received == 0 ? "等待网盘传输" : "正在下载")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                Button("取消") { browser.cancelTransfer() }.buttonStyle(.bordered).font(.footnote)
            }
            if browser.total > 0 {
                let fraction = min(1,Double(browser.received)/Double(browser.total))
                ProgressView(value:fraction).tint(Color.pine)
                HStack {
                    Text(size(browser.received) + " / " + size(browser.total))
                    Spacer()
                    if browser.speed > 0 { Text(size(browser.speed) + "/秒") }
                    Text(fraction >= 1 ? "正在保存" : String(Int(fraction*100)) + "%").bold().foregroundStyle(Color.pine)
                }.font(.caption).monospacedDigit()
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("已接收 " + size(browser.received))
                    Spacer()
                    Text(browser.speed > 0 ? size(browser.speed) + "/秒" : "总大小未知")
                }.font(.caption).monospacedDigit()
            }
        }.padding(16).background(.regularMaterial).overlay(alignment:.top) { Divider() }
    }
}
