import Foundation
#if canImport(PDFKit)
import PDFKit
#endif
#if SWIFT_PACKAGE
import NativeReader
#endif

enum BookImporter {
    static let heading = try! NSRegularExpression(
        pattern: #"^(?:第[〇零一二三四五六七八九十百千万两壹贰叁肆伍陆柒捌玖拾\d０-９]+[回章节卷部篇集幕话]|序[言章幕]?|楔子|前言|引子|开篇|尾声|后记|番外|终章|chapter\s+[\divxlcdm]+|卷[一二三四五六七八九十\d]+)(?:\s*.*)?$"#,
        options: [.caseInsensitive])

    static func parse(_ data: Data, name: String) throws -> Imported {
        guard !data.isEmpty, data.count <= Limits.source else { throw ReaderError("仅支持 64 MB 以内的书籍。") }
        let file = (name.trimmed as NSString).lastPathComponent as NSString
        let hint = BookFormat.named(file as String)
        let ext = file.pathExtension.lowercased()
        let format: BookFormat
        if data.starts(with:[0x50,0x4b,3,4]) {
            format = try EPUB.identify(data)
        } else if data.starts(with:Data("%PDF-".utf8)) {
            format = .pdf
        } else if hint == .txt || ["","dat","bin","download","tmp"].contains(ext) {
            format = .txt
        } else if hint == .epub || hint == .docx || hint == .pdf {
            throw ReaderError("文件内容与后缀不符，请下载完整原件。")
        } else {
            throw ReaderError("暂不支持这种格式。请选择 \(BookFormat.list)。")
        }
        var title = file.deletingPathExtension
        var author = ""
        let sections: [Chapter]
        switch format {
        case .txt:
            guard data.count <= Limits.text else { throw ReaderError("TXT 最大支持 32 MB。") }
            let text = try decode(data)
            guard !text.contains("\0"), !text.prefix(512).lowercased().contains("<html"), !text.prefix(512).lowercased().contains("<!doctype html"), !text.prefix(128).unicodeScalars.contains(where: { $0.value < 9 }) else {
                throw ReaderError("这不是纯文本，可能是网盘登录页。")
            }
            sections = try divide(text, title: "正文", detect: true)
        case .docx:
            sections = try divide(EPUB.wordText(data), title:"正文",detect:true)
        case .pdf:
            sections = try pdfSections(data)
        case .epub:
            let result = try EPUB.read(data)
            if !result.title.isEmpty { title = result.title }
            author = result.author
            sections = result.chapters
        }
        guard !sections.isEmpty, sections.count < 50_000 else { throw ReaderError("未找到可读正文，或章节过多。") }
        let id = data.fingerprint
        let book = Book(id: id, title: String(title.prefix(200)).nonempty("未命名"),
                        author: String(author.prefix(120)), format: format, chapterCount: sections.count,
                        color: (Int(id.prefix(2), radix: 16) ?? 0) % 6)
        return Imported(book: book, source: data, doc: Document(chapters: sections))
    }

    private static func pdfSections(_ bytes:Data) throws -> [Chapter] {
        #if canImport(PDFKit)
        guard let doc = PDFDocument(data:bytes), !doc.isLocked, doc.allowsCopying, doc.pageCount <= 5000 else {
            throw ReaderError("PDF 无法读取、受保护或超过 5000 页。")
        }
        var chapters = [Chapter]()
        var amount = 0
        for i in 0..<doc.pageCount {
            let text = autoreleasepool { doc.page(at:i)?.string ?? "" }
            amount += text.utf8.count
            guard amount <= Limits.text else { throw ReaderError("PDF 提取的文字超过 32 MB。") }
            chapters += try divide(text,title:"第 \(i + 1) 页",detect:false)
        }
        guard !chapters.isEmpty else { throw ReaderError("此 PDF 没有可提取的文字，暂不支持扫描件。") }
        return chapters
        #else
        throw ReaderError("请在 Apple 设备上导入文字 PDF。")
        #endif
    }

    static func decode(_ data: Data) throws -> String {
        if data.starts(with: [0xfe, 0xff]) || data.starts(with: [0xff, 0xfe]) {
            if let s = String(data: data, encoding: .utf16) { return s }
        }
        if data.count >= 4, data.count % 2 == 0 {
            let head = Array(data.prefix(512))
            let pairs = head.count / 2
            let even = (0..<pairs).filter { head[$0 * 2] == 0 }.count
            let odd = (0..<pairs).filter { head[$0 * 2 + 1] == 0 }.count
            if max(even,odd) >= 2, max(even,odd) > 4 * min(even,odd),
               let text = String(data:data,encoding:odd > even ? .utf16LittleEndian : .utf16BigEndian) { return text }
        }
        if let s = String(data: data, encoding: .utf8) {
            return s.first == "\u{feff}" ? String(s.dropFirst()) : s
        }
        var bytes = [UInt8](repeating: 0, count: data.count * 2 + 4)
        let capacity = bytes.count
        let count = data.withUnsafeBytes {
            sy_gb18030($0.bindMemory(to: UInt8.self).baseAddress, data.count, &bytes, capacity)
        }
        guard count > 0 else { throw ReaderError("编码无法识别，请转为 UTF-8、UTF-16 或 GB18030。") }
        return String(decoding: bytes.prefix(count), as: UTF8.self)
    }

    static func divide(_ text: String, title initial: String, detect: Bool) throws -> [Chapter] {
        var list = [Chapter](), lines = [String]()
        var title = initial, size = 0, part = 1, total = 0
        func flush() {
            guard !lines.isEmpty else { return }
            let label = part == 1 ? title : "\(title) · \(part)"
            list.append(Chapter(title: label, lines: lines))
            lines = []
            size = 0
            part += 1
        }
        text.enumerateLines { str, stop in
            let s = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { return }
            if detect && s.utf16.count <= 55 && heading.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil {
                flush()
                title = s
                part = 1
            }
            var remaining = s[...]
            while !remaining.isEmpty {
                let piece = remaining.prefix(3000)
                if size >= 14_000 { flush() }
                lines.append(String(piece))
                size += piece.utf16.count
                remaining = remaining[piece.endIndex...]
                total += 1
                if total > 750_000 { stop = true; break }
            }
        }
        guard total <= 750_000 else { throw ReaderError("文本行数过多。") }
        flush()
        return list
    }
}

extension String {
    func nonempty(_ fallback: String) -> String { isEmpty ? fallback : self }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// Keep coordinates in the original chapter. A changed layout never invalidates the saved anchor.
struct RenderText {
    var body = ""
    struct Span { let line: Int; let start: Int; let length: Int }
    var spans = [Span]()
    static let ad = try! NSRegularExpression(
        pattern: #"^(?:本书(?:由|来自|下载)|请(?:记住|收藏)本站|最新网址|手机用户请|更多(?:免费)?(?:精彩)?小说|关注微信公众号|求收藏求推荐|https?://|www\.)"#,
        options: .caseInsensitive)
    static let punctuation = CharacterSet(charactersIn: "。！？…」”’：；.!?:;—")
    init(_ chapter: Chapter, _ config: Cleanup) throws {
        let regex = try config.rule()
        var previous = "", previousLine = -2, length = 0
        for (i, source) in chapter.lines.enumerated() {
            var line = source
            let range = NSRange(line.startIndex..., in: line)
            if config.removeAds && Self.ad.firstMatch(in: line, range: range) != nil { continue }
            if let regex {
                let matches = regex.matches(in: line, range: range)
                guard matches.count <= 4000,
                      matches.count * config.replacement.utf8.count <= 150_000 else { throw ReaderError("替换结果过长。") }
                line = regex.stringByReplacingMatches(in: line, range: range, withTemplate: config.replacement).trimmed
            }
            if line.isEmpty || (config.deduplicate && line == previous) { continue }
            let join = config.joinLines && previous != chapter.title && previousLine == i - 1 &&
                previous.unicodeScalars.last.map({ !Self.punctuation.contains($0) }) == true
            if !body.isEmpty && !join { body += "\n"; length += 1 }
            let count = line.utf16.count
            guard count < 200_000, length + count < 500_000 else { throw ReaderError("规则使本章节过长。") }
            spans.append(Span(line: i, start: length, length: count))
            body += line
            length += count
            previous = line
            previousLine = i
        }
        if body.isEmpty { body = "本节内容已被净化规则隐藏。可在阅读菜单中关闭净化。" }
    }

    func location(_ p: Place) -> Int {
        guard let s = spans.first(where: { $0.line >= p.line }) else { return max(0, body.utf16.count - 1) }
        return s.start + (s.line == p.line ? min(max(0, p.offset), max(0, s.length - 1)) : 0)
    }
    func place(chapter: Int, at index: Int) -> Place {
        guard let s = spans.last(where: { $0.start <= index }) else { return Place(chapter: chapter) }
        return Place(chapter: chapter, line: s.line, offset: min(s.length, index - s.start))
    }
}
