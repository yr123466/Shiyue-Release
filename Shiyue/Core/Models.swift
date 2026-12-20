import Foundation
#if SWIFT_PACKAGE
import NativeReader
#endif

struct ReaderError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Limits {
    static let source = 64 * 1_024 * 1_024
    static let text = 32 * 1_024 * 1_024
    static let index = 16 * 1_024 * 1_024
    static let cloud = 4 * 1_024 * 1_024
}

extension Data {
    var fingerprint: String {
        var output = [UInt8](repeating: 0, count: 32)
        withUnsafeBytes { sy_hash($0.bindMemory(to: UInt8.self).baseAddress, count, &output) }
        return output.map { String(format: "%02x", $0) }.joined()
    }

    static func load(_ url: URL, maxBytes: Int = Limits.source) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        // File providers can present streams that do not support seeking.
        if let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size > maxBytes {
            throw ReaderError("文件超过 \(maxBytes / 1_048_576) MB。")
        }
        var bytes = Data()
        while let chunk = try file.read(upToCount:Swift.min(512 * 1024, maxBytes - bytes.count + 1)), !chunk.isEmpty {
            bytes.append(chunk)
            guard bytes.count <= maxBytes else { throw ReaderError("文件超过 \(maxBytes / 1_048_576) MB。") }
        }
        guard !bytes.isEmpty else { throw ReaderError("文件为空。若书籍仍在云端，请先下载原件。") }
        return bytes
    }
}

enum BookFormat: String, Codable {
    case txt, epub, pdf, docx
    static func named(_ name: String) -> Self? {
        let ext = (name.trimmed as NSString).pathExtension.lowercased()
        switch ext {
        case "txt", "text", "md", "markdown", "log": return .txt
        default: return Self(rawValue:ext)
        }
    }
    static let list = "TXT、EPUB、Markdown、文字 PDF 或 DOCX"
}
enum Paper: String, Codable, CaseIterable { case system = "自动", ivory = "杏白", leaf = "竹青", night = "深夜", paper = "素纸", parchment = "羊皮纸", forest = "墨绿", black = "纯黑" }
enum Typeface: String, Codable, CaseIterable { case song = "宋体", sans = "黑体", rounded = "圆体" }

struct Typography: Codable, Equatable {
    var size: Double = 20
    var line: Double = 9
    var paragraph: Double = 10
    var margin: Double = 23
    var face: Typeface = .song
    var fontStack: [String]?
    var orderedFonts: [String] {
        if let stack = fontStack, !stack.isEmpty { return stack }
        switch face {
        case .song: return ["@song"]
        case .sans: return ["@system"]
        case .rounded: return ["@rounded"]
        }
    }
    mutating func setFonts(_ values:[String]) {
        var seen = Set<String>()
        let names = values.filter { !$0.isEmpty && seen.insert($0).inserted }
        fontStack = names.isEmpty ? ["@system","@ping"] : names
        switch fontStack?.first {
        case "@song": face = .song
        case "@rounded": face = .rounded
        default: face = .sans
        }
    }
    var paper: Paper = .system
    var indent = true
    var mode: ReadingMode?
    var stroke: Stroke?
    var indentUnits: Int?
    var taps: TapStyle?
    var edgeWidth: Double?
    var swipe: Bool?
    var reversedSwipe: Bool?

    func validate() throws {
        if let stack = fontStack {
            guard !stack.isEmpty,stack.count <= 256, Set(stack).count == stack.count,
                  stack.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }) else { throw ReaderError("字体回退配置无效。") }
        }
        guard (14...34).contains(size), (2...20).contains(line), (0...30).contains(paragraph),
              (12...48).contains(margin), (1...4).contains(indentUnits ?? 2),
              (0.15...0.40).contains(edgeWidth ?? 0.27) else { throw ReaderError("排版参数超出范围。") }
    }
}

struct Cleanup: Codable, Equatable {
    var removeAds = false
    var deduplicate = false
    var joinLines = false
    var pattern = ""
    var replacement = ""
    var active: Bool { removeAds || deduplicate || joinLines || !pattern.isEmpty }

    func rule() throws -> NSRegularExpression? {
        if pattern.isEmpty { return nil }
        guard pattern.utf8.count <= 500, replacement.utf8.count <= 500 else { throw ReaderError("规则过长。") }
        do { return try NSRegularExpression(pattern: pattern) }
        catch { throw ReaderError("正则表达式无法解析，请检查括号和转义。") }
    }
}

struct Book: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var author: String
    var format: BookFormat
    var chapterCount: Int
    var added = Date()
    var opened: Date?
    var shelf = ""
    var color = 0
    var artwork: Data?
}

struct Chapter: Codable, Equatable {
    var title: String
    var lines: [String]
}

struct Document: Codable {
    var chapters: [Chapter]
    func clamp(_ p: Place) -> Place {
        let i = min(max(0, p.chapter), chapters.count - 1)
        let j = min(max(0, p.line), max(0, chapters[i].lines.count - 1))
        return Place(chapter: i, line: j, offset: min(max(0, p.offset), chapters[i].lines[j].utf16.count))
    }
}

struct Place: Codable, Equatable, Comparable {
    var chapter = 0
    var line = 0
    var offset = 0
    var key: String { "\(chapter).\(line).\(offset)" }
    static func < (l: Self, r: Self) -> Bool {
        (l.chapter, l.line, l.offset) < (r.chapter, r.line, r.offset)
    }
}

// Use logical time when the clock has not moved since a previous write.
struct Stamp: Codable, Equatable, Comparable {
    var millis: Int64
    var unique: String
    static func next(_ last: Stamp?) -> Stamp {
        Stamp(millis: max(Int64(Date().timeIntervalSince1970 * 1000), (last?.millis ?? 0) + 1),
              unique: UUID().uuidString)
    }
    static func < (l: Self, r: Self) -> Bool { (l.millis, l.unique) < (r.millis, r.unique) }
}

struct Position: Codable, Equatable {
    var place: Place
    var fraction: Double
    var stamp: Stamp
}

struct Mark: Identifiable, Codable, Equatable {
    var place: Place
    var removed: Bool
    var stamp: Stamp
    var id: String { place.key }
}

struct Reading: Codable, Equatable {
    var position: Position?
    var marks = [String: Mark]()
    var visible: [Mark] { marks.values.filter { !$0.removed }.sorted { $0.place < $1.place } }

    mutating func move(to place: Place, fraction: Double) {
        position = Position(place: place, fraction: min(1, max(0, fraction)), stamp: .next(position?.stamp))
    }
    mutating func toggle(_ place: Place) {
        let old = marks[place.key]
        marks[place.key] = Mark(place: place, removed: !(old?.removed ?? true), stamp: .next(old?.stamp))
    }
    mutating func merge(_ other: Reading) {
        if let p = other.position, position.map({ $0.stamp < p.stamp }) ?? true { position = p }
        marks.merge(other.marks) { a, b in a.stamp < b.stamp ? b : a }
    }
}

struct CloudState: Codable, Equatable {
    var version = 1
    var entries = [String: Reading]()

    mutating func merge(_ other: Self) {
        for (key, incoming) in other.entries { entries[key, default: Reading()].merge(incoming) }
    }
    func validate() throws {
        func valid(_ p: Place, _ s: Stamp) -> Bool {
            (0...1_000_000).contains(p.chapter) && (0...1_000_000).contains(p.line) &&
            (0...10_000_000).contains(p.offset) && (0...32_503_680_000_000).contains(s.millis) &&
            UUID(uuidString: s.unique) != nil
        }
        guard version == 1, entries.count <= 20_000 else { throw ReaderError("同步版本或数量不受支持。") }
        for (key, item) in entries {
            guard key.utf8.count == 64, key.allSatisfy({ $0.isHexDigit }) else { throw ReaderError("无效的书籍标识。") }
            if let p = item.position, !valid(p.place, p.stamp) || !(0...1).contains(p.fraction) {
                throw ReaderError("阅读进度格式有误。")
            }
            for (k, m) in item.marks where k != m.id || !valid(m.place, m.stamp) {
                throw ReaderError("书签格式有误。")
            }
        }
    }
}

struct Shelf: Codable {
    var books = [Book]()
    var cloud = CloudState()
    var typography = Typography()
    var rules = [String: Cleanup]()
    var seconds = [String: Int]()
    var grid = true
    var annotations: Notebook?
    var bookSeconds: [String:Int]?
    static func day(_ date: Date) -> String {
        let part = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", part.year ?? 0, part.month ?? 0, part.day ?? 0)
    }
    func validate() throws {
        try typography.validate()
        try cloud.validate()
        try notebook.validate()
        guard timeByBook.count <= 100_000, timeByBook.allSatisfy({ $0.key.count == 64 && $0.key.allSatisfy(\.isHexDigit) && (0...3_200_000_000).contains($0.value) }) else {
            throw ReaderError("书籍阅读时长无效。")
        }
        guard books.count <= 10_000, Set(books.map(\.id)).count == books.count,
              books.allSatisfy({ $0.id.utf8.count == 64 && $0.id.allSatisfy(\.isHexDigit) &&
                !$0.title.isEmpty && $0.title.count <= 512 && ($0.artwork?.count ?? 0) <= 32768 && (0...5).contains($0.color) }),
              seconds.count <= 100_000, seconds.values.allSatisfy({ (0...1_000_000).contains($0) })
        else { throw ReaderError("备份的书架数据无效。") }
        for c in rules.values { _ = try c.rule() }
    }
}

struct Imported {
    var book: Book
    var source: Data
    var doc: Document
}

#if canImport(CoreText)
import CoreText

struct ReaderFontFile:Identifiable,Sendable {
    let url:URL
    let names:[String]
    var id:String { url.lastPathComponent }
}

enum ReaderFonts {
    static let formats:Set<String> = ["ttf","otf","ttc","otc"]
    static func faces(_ url:URL) throws -> [String] {
        guard formats.contains(url.pathExtension.lowercased()),
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              !descriptors.isEmpty else { throw ReaderError("请使用有效的 TTF、OTF、TTC 或 OTC 字体文件。") }
        let names = descriptors.compactMap { CTFontDescriptorCopyAttribute($0,kCTFontNameAttribute) as? String }
        guard names.count == descriptors.count,names.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("@") && $0.utf8.count <= 256 }) else {
            throw ReaderError("无法识别字体名称。")
        }
        return Array(Set(names)).sorted()
    }
    static func register(_ url:URL) throws -> ReaderFontFile {
        let names = try faces(url)
        var problem:Unmanaged<CFError>?
        guard CTFontManagerRegisterFontsForURL(url as CFURL,.process,&problem) else {
            _ = problem?.takeRetainedValue()
            throw ReaderError("字体无法注册，可能与已有字体同名。")
        }
        return ReaderFontFile(url:url,names:names)
    }
    static func install(_ bytes:Data,ext:String,in directory:URL,existing:Set<String>) throws -> ReaderFontFile {
        let suffix = ext.lowercased()
        guard formats.contains(suffix) else { throw ReaderError("仅支持 TTF、OTF、TTC、OTC。") }
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let url = directory.appendingPathComponent(bytes.fingerprint).appendingPathExtension(suffix)
        guard !FileManager.default.fileExists(atPath:url.path) else { throw ReaderError("此字体已导入。") }
        try bytes.write(to:url,options:.withoutOverwriting)
        do {
            let names = try faces(url)
            guard existing.isDisjoint(with:names) else { throw ReaderError("已存在同名字体。") }
            return try register(url)
        } catch {
            try? FileManager.default.removeItem(at:url)
            throw error
        }
    }
    static func remove(_ file:ReaderFontFile) throws {
        var problem:Unmanaged<CFError>?
        guard CTFontManagerUnregisterFontsForURL(file.url as CFURL,.process,&problem) else {
            _ = problem?.takeRetainedValue()
            throw ReaderError("字体仍在使用，请关闭阅读器后再移除。")
        }
        do { try FileManager.default.removeItem(at:file.url) }
        catch { _ = try? register(file.url); throw error }
    }
    static func cascade(_ base:CTFont,others:[CTFont]) -> CTFont {
        guard !others.isEmpty else { return base }
        let list = others.map { CTFontCopyFontDescriptor($0) }
        let attributes = [kCTFontCascadeListAttribute:list] as CFDictionary
        return CTFontCreateCopyWithAttributes(base,0,nil,CTFontDescriptorCreateWithAttributes(attributes))
    }
}
#endif
