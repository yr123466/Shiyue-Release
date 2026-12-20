import Foundation
#if SWIFT_PACKAGE
import NativeReader
#endif

// All persisted state lives in one database. No remote connection details enter this table.
final class LibraryDB: @unchecked Sendable {
    private let db: OpaquePointer
    private let lock = NSRecursiveLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private static let magic = Data("SHIYUE01".utf8)

    init(at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let connection = handle else {
            sqlite3_close(handle)
            throw ReaderError("无法打开本地书库。")
        }
        db = connection
        try run("CREATE TABLE IF NOT EXISTS library (k TEXT PRIMARY KEY, b BLOB NOT NULL)")
        try run("PRAGMA synchronous=FULL")
    }
    deinit { sqlite3_close(db) }
    private var dbError: ReaderError { ReaderError("书库操作失败 · \(String(cString: sqlite3_errmsg(db)))") }
    private func run(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw dbError }
    }
    private func transaction(_ change: () throws -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        try run("BEGIN IMMEDIATE")
        do { try change(); try run("COMMIT") }
        catch { try? run("ROLLBACK"); throw error }
    }
    private func value(_ key: String, set bytes: Data? = nil, delete: Bool = false) throws -> Data? {
        let sql = delete ? "DELETE FROM library WHERE k=?" :
            (bytes == nil ? "SELECT b FROM library WHERE k=?" : "INSERT OR REPLACE INTO library(k,b) VALUES(?,?)")
        var ptr: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &ptr, nil) == SQLITE_OK, let stmt = ptr else { throw dbError }
        defer { sqlite3_finalize(stmt) }
        let code: Int32
        if let bytes {
            code = bytes.withUnsafeBytes { sy_bind(stmt, key, $0.baseAddress, Int32($0.count)) }
        } else { code = sy_bind(stmt, key, nil, 0) }
        guard code == SQLITE_OK else { throw dbError }
        switch sqlite3_step(stmt) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            guard let p = sqlite3_column_blob(stmt, 0) else { throw dbError }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, 0)))
        default: throw dbError
        }
    }
    func shelf() throws -> Shelf? {
        lock.lock()
        defer { lock.unlock() }
        guard let d = try value("index") else { return nil }
        return try decoder.decode(Shelf.self, from: d)
    }
    func save(_ shelf: Shelf) throws {
        lock.lock()
        defer { lock.unlock() }
        let data = try encoder.encode(shelf)
        guard data.count <= Limits.index else { throw ReaderError("书库索引超过 16 MB。") }
        _ = try value("index", set: data)
    }
    private func put(_ imported: Imported) throws {
        _ = try value("source-" + imported.book.id, set: imported.source)
        _ = try value("pages-" + imported.book.id, set: encoder.encode(imported.doc))
    }
    func add(_ book: Imported, to shelf: Shelf) throws {
        try transaction { try put(book); try save(shelf) }
    }
    func remove(_ id: String, keeping shelf: Shelf) throws {
        try transaction {
            _ = try value("source-" + id, delete: true)
            _ = try value("pages-" + id, delete: true)
            try save(shelf)
        }
    }
    func document(_ id: String) throws -> Document {
        lock.lock()
        defer { lock.unlock() }
        guard let d = try value("pages-" + id) else { throw ReaderError("找不到正文，请重新导入。") }
        return try decoder.decode(Document.self, from: d)
    }
    func source(_ id: String) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try value("source-" + id) else { throw ReaderError("缺少书籍原文件。") }
        return data
    }

    // Length-prefixed blocks with SHA-256; bounded memory even for a multi-book backup.
    private static func write(_ data: Data, to stream: FileHandle) throws {
        var n = UInt32(data.count).bigEndian
        try withUnsafeBytes(of: &n) { try stream.write(contentsOf: Data($0)) }
        try stream.write(contentsOf: Data(data.fingerprint.utf8))
        try stream.write(contentsOf: data)
    }
    private static func read(_ stream: FileHandle, limit: Int) throws -> Data {
        guard let size = try stream.read(upToCount: 4), size.count == 4 else { throw ReaderError("备份不完整。") }
        let n = size.reduce(0) { $0 * 256 + Int($1) }
        guard n > 0, n <= limit, let hash = try stream.read(upToCount: 64),
              let bytes = try stream.read(upToCount: n), bytes.count == n,
              Data(bytes.fingerprint.utf8) == hash else { throw ReaderError("备份校验失败，请检查文件是否完整。") }
        return bytes
    }
    func backup(to url: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let state = try shelf() else { throw ReaderError("没有书库数据。") }
        let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard FileManager.default.createFile(atPath: temp.path, contents: nil) else { throw ReaderError("无法写入备份。") }
        let out = try FileHandle(forWritingTo: temp)
        defer { try? out.close() }
        try out.write(contentsOf: Self.magic)
        try Self.write(encoder.encode(state), to: out)
        for book in state.books { try Self.write(source(book.id), to: out) }
        try out.synchronize()
        try FileManager.default.moveItem(at: temp, to: url)
    }

    // Preserve books added locally since export. Merge marks, including deletion records.
    func restore(from url: URL) throws -> Shelf {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard try input.read(upToCount: Self.magic.count) == Self.magic else { throw ReaderError("请选择拾阅备份。") }
        var state = try JSONDecoder().decode(Shelf.self, from: Self.read(input, limit: Limits.index))
        try state.validate()
        try transaction {
            let local = try shelf() ?? Shelf()
            let ids = Set(state.books.map(\.id))
            for i in state.books.indices {
                let b = state.books[i]
                let bytes = try Self.read(input, limit: Limits.source)
                let parsed = try BookImporter.parse(bytes, name: "book." + b.format.rawValue)
                guard parsed.book.id == b.id else { throw ReaderError("备份中的书籍指纹不一致。") }
                state.books[i].chapterCount = parsed.doc.chapters.count
                try put(parsed)
            }
            guard (try input.read(upToCount: 1) ?? Data()).isEmpty else { throw ReaderError("备份末尾数据异常。") }
            for book in local.books where !ids.contains(book.id) {
                state.books.append(book)
                state.rules[book.id] = local.rules[book.id]
            }
            state.seconds.merge(local.seconds, uniquingKeysWith: max)
            state.cloud.merge(local.cloud)
            state.notebook.merge(local.notebook)
            state.timeByBook.merge(local.timeByBook,uniquingKeysWith:max)
            try state.validate()
            try save(state)
        }
        return state
    }
}

enum BackupFiles {
    static func isBackup(_ url:URL, in folder:URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "shiyue",
              url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path == folder.standardizedFileURL.resolvingSymlinksInPath().path,
              let values = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }
    static func remove(_ url:URL, in folder:URL) throws {
        guard isBackup(url,in:folder) else { throw ReaderError("找不到这份本机备份，请刷新列表。") }
        try FileManager.default.removeItem(at:url)
    }
    static func shouldCreate(_ url:URL,last:String?) -> Bool {
        last != url.lastPathComponent && !FileManager.default.fileExists(atPath:url.path)
    }
}
