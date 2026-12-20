import PDFKit
import ImageIO
import SwiftUI
import Security

enum Keychain {
    static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Shiyue") + ".accounts"]
    }
    static func load(_ key: String) -> Account {
        var q = query(key)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let raw = out as? Data,
              let account = try? JSONDecoder().decode(Account.self, from: raw) else { return Account() }
        return account
    }
    static func save(_ key: String, _ account: Account) throws {
        var q = query(key)
        let record: [String:Any] = [kSecValueData as String:try JSONEncoder().encode(account),
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var result = SecItemUpdate(q as CFDictionary, record as CFDictionary)
        if result == errSecItemNotFound {
            q.merge(record) { _, value in value }
            result = SecItemAdd(q as CFDictionary,nil)
        }
        guard result == errSecSuccess else { throw ReaderError("钥匙串写入失败，请确认应用已正确签名。") }
    }
    static func remove(_ key: String) throws {
        let code = SecItemDelete(query(key) as CFDictionary)
        if code != errSecSuccess && code != errSecItemNotFound { throw ReaderError("无法移除凭据。") }
    }
}

struct OpenBook: Identifiable {
    let book: Book
    let doc: Document
    var focus: Passage? = nil
    var id: String { book.id }
}

@MainActor final class Store: ObservableObject {
    @Published var shelf = Shelf()
    @Published private(set) var fontFiles:[ReaderFontFile] = []
    @Published private(set) var importingFonts = false
    private let fontFolder = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("ReaderFonts",isDirectory:true)
    private func loadFonts() {
        let files = (try? FileManager.default.contentsOfDirectory(at:fontFolder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []
        fontFiles = files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { try? ReaderFonts.register($0) }
    }
    nonisolated private static func installFont(_ url:URL,in dir:URL,existing:Set<String>) throws -> ReaderFontFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var issue:NSError?
        var result:Result<Data,Error>?
        NSFileCoordinator(filePresenter:nil).coordinate(readingItemAt:url,options:.withoutChanges,error:&issue) { local in
            result = Result { try Data.load(local,maxBytes:128 * 1024 * 1024) }
        }
        if let issue { throw issue }
        guard let result else { throw ReaderError("无法读取字体，请先下载到本机。") }
        return try ReaderFonts.install(result.get(),ext:url.pathExtension,in:dir,existing:existing)
    }
    func addFonts(_ urls:[URL]) async -> String {
        guard !importingFonts else { return "正在导入字体。" }
        importingFonts = true
        defer { importingFonts = false }
        var count = 0
        var errors = [String]()
        let dir = fontFolder
        for url in urls {
            let existing = Set(fontFiles.flatMap(\.names))
            do {
                let file = try await Task.detached(priority:.userInitiated) {
                    try Self.installFont(url,in:dir,existing:existing)
                }.value
                fontFiles.append(file)
                count += file.names.count
            } catch { errors.append(url.lastPathComponent + " · " + error.localizedDescription) }
        }
        let summary = "成功导入 \(count) 款字体" + (errors.isEmpty ? "。点按字体加入回退顺序。" : "，\(errors.count) 个文件未导入。")
        return ([summary] + Array(errors.prefix(3))).joined(separator:"\n")
    }
    func removeFont(_ file:ReaderFontFile) throws {
        try ReaderFonts.remove(file)
        fontFiles.removeAll { $0.id == file.id }
        let before = shelf.typography.orderedFonts
        let next = before.filter { !file.names.contains($0) }
        if next != before { shelf.typography.setFonts(next); persist() }
    }
    @Published var opened: OpenBook?
    @Published var notice: String?
    @Published var busy = false
    @Published var importProgress = ""
    @Published var syncing = false
    @Published var syncMessage = "尚未同步"
    @Published var update: ReaderRelease?
    @Published var updatePrompt: ReaderRelease?
    private var lastAttempt:TimeInterval?
    private var showWhenReady = false
    var automaticChecks:Bool { defaults.object(forKey:"autoUpdates") == nil || defaults.bool(forKey:"autoUpdates") }
    @Published var checking = false
    @Published var updateMessage = ""
    @Published var failure: String?
    private var db: LibraryDB?
    private let covers = NSCache<NSString,NSData>()
    func cover(_ book:Book) async -> Data? {
        let ext = book.format.rawValue.lowercased()
        guard let db, ["pdf","epub"].contains(ext) else { return nil }
        let id = book.id
        if let hit = covers.object(forKey:id as NSString) { return hit as Data }
        let bytes = await Task.detached(priority:.utility) { () -> Data? in
            guard let data = try? db.source(id) else { return nil }
            if ext == "pdf" {
                return PDFDocument(data:data)?.page(at:0)?.thumbnail(of:CGSize(width:240,height:340),for:.cropBox).jpegData(compressionQuality:0.8)
            }
            guard let raw = try? EPUB.artwork(data),
                  let src = CGImageSourceCreateWithData(raw as CFData,nil),
                  let img = CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:540,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else { return nil }
            return UIImage(cgImage:img).jpegData(compressionQuality:0.83)
        }.value
        covers.countLimit = 80
        if let bytes { covers.setObject(bytes as NSData,forKey:id as NSString) }
        return bytes
    }
    private var pendingSync: Task<Void, Never>?
    private let defaults = UserDefaults.standard
    private let device: UUID

    init() {
        // The installation identifier lives in Caches to avoid cloning the same writer ID via device backups.
        let url = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("writer-id")
        if let id = try? String(contentsOf:url,encoding:.utf8), let uuid = UUID(uuidString:id) { device = uuid }
        else {
            let id = UUID()
            device = id
            try? id.uuidString.write(to:url,atomically:true,encoding:.utf8)
        }
        loadFonts()
        do {
            let root = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            let db = try LibraryDB(at:root.appendingPathComponent("Shiyue.sqlite"))
            self.db = db
            if let existing = try db.shelf() { shelf = existing }
            else {
                var demo = try BookImporter.parse(Data(Self.welcome.utf8), name:"渡口来信.txt")
                demo.book.author = "拾阅"
                demo.book.color = 0
                var first = Shelf()
                first.books = [demo.book]
                try db.add(demo,to:first)
                shelf = first
            }
        } catch { failure = error.localizedDescription }
    }
    func reading(_ id: String) -> Reading { shelf.cloud.entries[id] ?? Reading() }
    func saveBook(_ book:Book,at index:Int) throws {
        guard let db else { throw ReaderError("书库暂不可用。") }
        var next = shelf
        next.books[index] = book
        try db.save(next)
        shelf = next
    }
    func persist() {
        do { try db?.save(shelf) }
        catch { notice = error.localizedDescription }
    }
    nonisolated static var inbox: URL {
        FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
    }
    nonisolated static func droppedFiles() -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey]
        let files = (try? FileManager.default.contentsOfDirectory(at:inbox,includingPropertiesForKeys:Array(keys),
                                                                  options:.skipsHiddenFiles)) ?? []
        return files.filter { url in
            guard BookFormat.named(url.lastPathComponent) != nil,
                  let values = try? url.resourceValues(forKeys:keys) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    nonisolated private static func fileData(_ url:URL) throws -> Data {
        let lease = url.startAccessingSecurityScopedResource()
        defer { if lease { url.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator(filePresenter:nil)
        var failure: NSError?
        var bytes: Result<Data,Error>?
        coordinator.coordinate(readingItemAt:url,options:.withoutChanges,error:&failure) { actual in
            bytes = Result { try Data.load(actual) }
        }
        if let failure { throw failure }
        guard let bytes else { throw ReaderError("未能取得文件，请先在「文件」中下载到本机。") }
        return try bytes.get()
    }
    private func insert(_ result: Imported) throws -> String {
        guard let db else { throw ReaderError("书库暂不可用。") }
        if let old = shelf.books.first(where: { $0.id == result.book.id }) {
            throw ReaderError("已在书库中，书名为《\(old.title)》。")
        }
        var next = shelf
        next.books.insert(result.book,at:0)
        try db.add(result,to:next)
        shelf = next
        return result.book.title
    }
    func add(_ data: Data, name: String) async throws -> String {
        guard !busy else { throw ReaderError("书库正在处理其他文件。") }
        busy = true
        defer { busy = false }
        let result = try await Task.detached(priority:.userInitiated) { try BookImporter.parse(data,name:name) }.value
        return try insert(result)
    }
    func importURLs(_ urls: [URL]) async -> String {
        guard !urls.isEmpty else { return "未选择文件。" }
        guard !busy else { return "书库正在处理其他文件，请稍后重试。" }
        busy = true
        defer { importProgress = ""; busy = false }
        var titles = [String](), errors = [String]()
        for (i,url) in urls.enumerated() {
            importProgress = "正在导入 \(i+1)/\(urls.count)\n\(url.lastPathComponent)"
            do {
                let parsed = try await Task.detached(priority:.userInitiated) {
                    try BookImporter.parse(Self.fileData(url),name:url.lastPathComponent)
                }.value
                titles.append(try insert(parsed))
            } catch {
                let message = error is ReaderError ? error.localizedDescription :
                    "\(error.localizedDescription) 请尝试先将文件存到「我的 iPhone」。"
                errors.append("\(url.lastPathComponent) · \(message)")
            }
        }
        let summary = titles.count == 1 ? "《\(titles[0])》已加入书库" : "已导入 \(titles.count) 本"
        let suffix = errors.count > 4 ? ["另有 \(errors.count - 4) 个文件未导入"] : []
        return ([summary] + Array(errors.prefix(4)) + suffix).joined(separator:"\n")
    }
    func open(_ book: Book, focus: Passage? = nil) async {
        guard let db, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let doc = try await Task.detached { try db.document(book.id) }.value
            if let i = shelf.books.firstIndex(where: { $0.id == book.id }) { shelf.books[i].opened = Date() }
            persist()
            opened = OpenBook(book:book,doc:doc,focus:focus)
        } catch { notice = error.localizedDescription }
    }
    func remove(_ id: String) {
        guard let db else { return }
        var next = shelf
        next.books.removeAll { $0.id == id }
        next.rules[id] = nil
        do { try db.remove(id,keeping:next); shelf = next }
        catch { notice = error.localizedDescription }
    }
    @Published var history:[URL] = []
    @Published var historyNote = ""
    @Published private(set) var archiving = false
    private var archiveDir:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("DailyBackups",isDirectory:true)
    }
    func refreshHistory() {
        history = ((try? FileManager.default.contentsOfDirectory(at:archiveDir,includingPropertiesForKeys:nil)) ?? [])
            .filter { BackupFiles.isBackup($0,in:archiveDir) && $0.lastPathComponent.hasPrefix("自动备份-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    func deleteBackup(_ url:URL) throws {
        guard !busy, !archiving else { throw ReaderError("正在处理书库，请稍后再试。") }
        if history.contains(url) {
            try BackupFiles.remove(url,in:archiveDir)
            if url.lastPathComponent == defaults.string(forKey:"lastDailyBackupFile") || url.lastPathComponent == dailyName {
                defaults.set(url.lastPathComponent,forKey:"lastDailyBackupFile")
                historyNote = ""
            }
            refreshHistory()
        } else {
            try BackupFiles.remove(url,in:Self.inbox)
        }
    }
    private var dailyName:String {
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "自动备份-" + f.string(from:Date()) + ".shiyue"
    }
    func dailyBackup() async {
        guard defaults.bool(forKey:"dailyBackup"),!archiving,!busy,let db,!shelf.books.isEmpty else { return }
        let dir = archiveDir
        let url = dir.appendingPathComponent(dailyName)
        refreshHistory()
        guard BackupFiles.shouldCreate(url,last:defaults.string(forKey:"lastDailyBackupFile")) else { return }
        archiving = true
        historyNote = "正在保存书库…"
        defer { archiving = false }
        do {
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try await Task.detached(priority:.utility) { try db.backup(to:url) }.value
            refreshHistory()
            defaults.set(url.lastPathComponent,forKey:"lastDailyBackupFile")
            for old in history.filter({ $0 != url }).dropFirst(2) { try BackupFiles.remove(old,in:dir) }
            refreshHistory()
            historyNote = "已保存今日备份"
        } catch { historyNote = "自动备份失败 · " + error.localizedDescription }
    }
    func backup() async throws -> URL {
        guard let db, !busy else { throw ReaderError("书库暂不可用。") }
        busy = true
        defer { busy = false }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("拾阅备份-\(Int(Date().timeIntervalSince1970)).shiyue")
        try await Task.detached { try db.backup(to:file) }.value
        return file
    }
    func restore(_ file: URL) async throws {
        guard let db, !busy, !syncing else { throw ReaderError("书库正在使用中，请稍后恢复。") }
        busy = true
        defer { busy = false }
        shelf = try await Task.detached { () -> Shelf in
            let allowed = file.startAccessingSecurityScopedResource()
            defer { if allowed { file.stopAccessingSecurityScopedResource() } }
            var issue:NSError?
            var result:Result<Shelf,Error>?
            NSFileCoordinator(filePresenter:nil).coordinate(readingItemAt:file,options:.withoutChanges,error:&issue) { url in
                result = Result { try db.restore(from:url) }
            }
            if let result { return try result.get() }
            if let issue { throw issue }
            throw ReaderError("未能读取备份，请先从云盘下载到本机。")
        }.value
        scheduleSync()
    }

    func moved(_ id: String, _ place: Place, _ fraction: Double) {
        shelf.cloud.entries[id, default:Reading()].move(to:place,fraction:fraction)
        persist()
        scheduleSync()
    }
    func bookmark(_ id: String, _ place: Place) {
        shelf.cloud.entries[id,default:Reading()].toggle(place)
        persist()
        scheduleSync()
    }
    func editNotebook(_ edit: (inout Notebook) throws -> Void) throws {
        guard let db, !busy else { throw ReaderError("书库正在处理文件，请稍后再试。") }
        var next = shelf
        try edit(&next.notebook)
        try next.notebook.validate()
        try db.save(next)
        shelf = next
        if defaults.bool(forKey:"syncNotebook") { scheduleSync() }
    }

    func scheduleSync() {
        pendingSync?.cancel()
        guard defaults.bool(forKey:"autoDAV") else { return }
        pendingSync = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(6)) } catch { return }
            guard let self, self.defaults.bool(forKey:"autoDAV") else { return }
            await self.sync()
        }
    }
    func sync() async {
        guard !syncing, !busy, failure == nil else { return }
        syncing = true
        defer { syncing = false }
        do {
            let credential = Keychain.load(Drive.dav.id)
            let dav = try DAV(credential)
            let includeNotes = defaults.bool(forKey:"syncNotebook")
            let before = shelf.cloud
            let remote = try await dav.sync(before,device:device)
            guard Keychain.load(Drive.dav.id) == credential else { throw ReaderError("连接已变更，请重新同步。") }
            if before != shelf.cloud { scheduleSync() }
            shelf.cloud.merge(remote)
            persist()
            if includeNotes && defaults.bool(forKey:"syncNotebook") {
                let local = shelf.notebook
                do {
                    let notes = try await dav.sync(local,device:device)
                    guard defaults.bool(forKey:"syncNotebook"), Keychain.load(Drive.dav.id) == credential else {
                        throw ReaderError("连接或摘抄同步设置已变更。")
                    }
                    if local != shelf.notebook { scheduleSync() }
                    var next = shelf
                    next.notebook.merge(notes)
                    try next.notebook.validate()
                    try db?.save(next)
                    shelf = next
                } catch { throw ReaderError("进度已同步，摘抄同步失败 · " + error.localizedDescription) }
            }
            syncMessage = "已同步 · " + Date().formatted(date:.omitted,time:.shortened)
        } catch { syncMessage = error.localizedDescription }
    }
    func postponeUpdate() {
        guard let release = updatePrompt else { return }
        defaults.set(release.id,forKey:"deferredRelease")
        defaults.set(Date().timeIntervalSince1970 + 86400,forKey:"deferredUntil")
        updatePrompt = nil
    }
    func checkUpdate(manual:Bool = true) async {
        if checking { if manual { showWhenReady = true }; return }
        if !manual && !UpdatePolicy.due(enabled:automaticChecks,lastAttempt:lastAttempt,now:Date().timeIntervalSince1970) { return }
        checking = true
        showWhenReady = manual
        lastAttempt = Date().timeIntervalSince1970
        defer { checking = false; showWhenReady = false }
        do {
            let next = try await UpdateClient.current.fetch()
            guard automaticChecks || showWhenReady else { return }
            update = next
            let now = Date().timeIntervalSince1970
            defaults.set(now,forKey:"lastUpdateCheck")
            updateMessage = next == nil ? "已是最新版本" : "有新版本可以下载"
            guard let next else { updatePrompt = nil; return }
            if UpdatePolicy.prompt(for:next.version,manual:showWhenReady,
                                   deferredTag:defaults.string(forKey:"deferredRelease"),
                                   until:defaults.double(forKey:"deferredUntil"),now:now) {
                updatePrompt = next
            }
        } catch {
            updateMessage = "检查失败 · " + error.localizedDescription
            lastAttempt = Date().timeIntervalSince1970 - 6 * 3600 + 900
        }
    }
    func active() {
        guard failure == nil else { return }
        Task { await dailyBackup() }
        if defaults.bool(forKey:"autoDAV") { Task { await sync() } }
        if automaticChecks { Task { await checkUpdate(manual:false) } }
    }
    private static let welcome = """
    第一章 风从渡口来
    小城的渡口一年比一年安静。最后一班船靠岸，卖橘子的老人把秤收进木箱，留下一盏小灯，照亮通往堤岸的石阶。
    我在候船室捡到一封信。信封是旧地图折的，蓝色的河道从背面绕过来，恰好流到收信人的名字旁边。
    上面写着，给下次路过的人。
    第二章 一张船票
    信里只有一张旧船票，和一行用铅笔写下的小字。
    “如果你恰好有空，可以在这里坐一会儿。黄昏时，河面会亮起两个月亮。”
    我等到灯塔转了三圈。渡船从水上的月影中穿过，船尾的浪花把月亮轻轻分成了两半。
    第三章 寄往明天
    天亮时，我从随身的本子上撕下一页纸，把昨夜看见的河水画了下来。再沿着原来的折痕，把信放回长椅的缝隙里。
    下一班船的汽笛响了。有人在窗边翻开一本书，晨光正落在新的一页上。
    """
}
