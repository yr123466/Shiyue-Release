import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if SWIFT_PACKAGE
import NativeReader
#endif

// Read individual entries in memory. No path from a downloaded EPUB is written to disk.
private struct ZipBook {
    struct Item {
        let offset: Int, method: Int, packed: Int, size: Int, crc: UInt32
    }
    private var index = [String: Item]()
    private var remaining = Limits.text + 8 * 1_048_576
    private let raw: Data
    static let invalid = ReaderError("EPUB 容器无效、受保护或超出解压限制。")

    init(_ bytes: Data) throws {
        raw = bytes
        guard bytes.count >= 22,
              let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1)
                .first(where: { bytes.u32($0) == 0x06054b50 && $0 + 22 + bytes.u16($0 + 20) == bytes.count }),
              bytes.u16(end + 4) == 0, bytes.u16(end + 6) == 0 else { throw Self.invalid }
        var pos = bytes.u32(end + 16)
        let total = bytes.u16(end + 10)
        guard total < 30_000 else { throw Self.invalid }
        for _ in 0..<total {
            guard pos + 46 <= end, bytes.u32(pos) == 0x02014b50 else { throw Self.invalid }
            let length = bytes.u16(pos + 28)
            let next = pos + 46 + length + bytes.u16(pos + 30) + bytes.u16(pos + 32)
            guard next <= end, length < 4096 else { throw Self.invalid }
            defer { pos = next }
            guard let path = String(data: bytes[(pos + 46)..<(pos + 46 + length)], encoding: .utf8),
                  !path.hasSuffix("/"), bytes.u16(pos + 8) & 1 == 0 else { continue }
            index[path] = Item(offset: bytes.u32(pos + 42), method: bytes.u16(pos + 10),
                packed: bytes.u32(pos + 20), size: bytes.u32(pos + 24), crc: UInt32(bytes.u32(pos + 16)))
        }
    }
    func has(_ path: String) -> Bool { index[path] != nil }
    mutating func extract(_ key: String) throws -> Data {
        guard let entry = index[key], entry.size <= 12 * 1_048_576, entry.size <= remaining,
              entry.offset + 30 <= raw.count, raw.u32(entry.offset) == 0x04034b50,
              [0, 8].contains(entry.method) else { throw Self.invalid }
        let start = entry.offset + 30 + raw.u16(entry.offset + 26) + raw.u16(entry.offset + 28)
        guard start + entry.packed <= raw.count else { throw Self.invalid }
        remaining -= entry.size
        var out: Data
        if entry.method == 0 {
            guard entry.size == entry.packed else { throw Self.invalid }
            out = raw.subdata(in: start..<(start + entry.packed))
        } else {
            out = Data(count: entry.size)
            let ok = out.withUnsafeMutableBytes { dest in
                raw.withUnsafeBytes { src in
                    sy_inflate(src.bindMemory(to: UInt8.self).baseAddress?.advanced(by: start),
                               entry.packed, dest.bindMemory(to: UInt8.self).baseAddress, entry.size)
                }
            }
            guard ok == 1 else { throw Self.invalid }
        }
        guard out.withUnsafeBytes({ sy_crc($0.bindMemory(to: UInt8.self).baseAddress, entry.size) }) == entry.crc
        else { throw Self.invalid }
        return out
    }
}

private extension Data {
    func u16(_ n: Int) -> Int { Int(self[n]) | (Int(self[n+1]) << 8) }
    func u32(_ n: Int) -> Int { u16(n) | (u16(n+2) << 16) }
}

final class EPUB: NSObject, XMLParserDelegate {
    private var coverID = ""
    static func artwork(_ data:Data) throws -> Data {
        var zip = try ZipBook(data)
        let path = try xml(zip.extract("META-INF/container.xml")).rootPath
        let package = try xml(zip.extract(path))
        guard let href = package.manifest[package.coverID] ?? package.manifest.values.sorted().first(where:{
            $0.lowercased().contains("cover") && ["jpeg","jpg","png","webp"].contains(($0 as NSString).pathExtension.lowercased())
        }) else { throw ZipBook.invalid }
        var parts = (path as NSString).deletingLastPathComponent.split(separator:"/").map(String.init)
        for part in (href.removingPercentEncoding ?? href).split(separator:"/") {
            if part == ".." { guard !parts.isEmpty else { throw ZipBook.invalid }; parts.removeLast() }
            else if part != "." { parts.append(String(part)) }
        }
        return try zip.extract(parts.joined(separator:"/"))
    }
    private var rootPath = "", manifest = [String: String](), spine = [String]()
    private var inBody = false, ignore = 0, level = 0
    private var capture = "", buffer = "", heading = "", text = ""
    private(set) var title = "", author = "", chapters = [Chapter]()
    private let blocks: Set<String> = ["p", "br", "div", "h1", "h2", "h3", "h4", "li", "section", "tr", "blockquote"]

    private static func xml(_ data: Data) throws -> EPUB {
        let obj = EPUB()
        var source = try BookImporter.decode(data)
        guard !source.localizedCaseInsensitiveContains("<!ENTITY") else { throw ZipBook.invalid }
        for (name, value) in ["nbsp": " ", "mdash": "—", "hellip": "…", "ldquo": "“", "rdquo": "”", "copy": "©", "ensp":" ", "emsp":"　"] {
            source = source.replacingOccurrences(of: "&\(name);", with: value)
        }
        let parser = XMLParser(data: Data(source.utf8))
        parser.delegate = obj
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), parser.parserError == nil else {
            throw ReaderError("EPUB 的 XML 或 XHTML 排版文件损坏，无法解析。")
        }
        return obj
    }
    static func read(_ data: Data) throws -> EPUB {
        var zip = try ZipBook(data)
        let path = try xml(zip.extract("META-INF/container.xml")).rootPath
        let package = try xml(zip.extract(path))
        guard !package.spine.isEmpty, package.spine.count <= 15_000 else { throw ZipBook.invalid }
        let base = (path as NSString).deletingLastPathComponent
        for item in package.spine {
            guard let href = package.manifest[item] else { continue }
            let file = href.components(separatedBy: "#")[0].removingPercentEncoding ?? href
            var pieces = base.split(separator: "/").map(String.init)
            for p in file.split(separator: "/") {
                if p == ".." {
                    guard !pieces.isEmpty else { throw ZipBook.invalid }
                    pieces.removeLast()
                } else if p != "." { pieces.append(String(p)) }
            }
            let page = try xml(zip.extract(pieces.joined(separator: "/")))
            let header = page.heading.nonempty(page.title).nonempty("第 \(package.chapters.count + 1) 节")
            let chapters = try BookImporter.divide(page.text, title: String(header.prefix(100)), detect: false)
            package.chapters.append(contentsOf: chapters)
        }
        return package
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes a: [String: String] = [:]) {
        level += 1
        guard level <= 128 else { parser.abortParsing(); return }
        let tag = elementName.components(separatedBy: ":").last!.lowercased()
        if ignore > 0 || ["script", "style", "svg", "rt", "noscript"].contains(tag) { ignore += 1; return }
        if tag == "rootfile" && rootPath.isEmpty { rootPath = a["full-path"] ?? "" }
        if tag == "meta", a["name"] == "cover", let id = a["content"] { coverID = id }
        if tag == "item", a["properties"]?.split(separator:" ").contains("cover-image") == true, let id = a["id"] { coverID = id }
        if tag == "item", let id = a["id"], let href = a["href"] { manifest[id] = href }
        if tag == "itemref", let id = a["idref"] { spine.append(id) }
        if tag == "body" { inBody = true }
        if ["title","creator","h1","h2","h3"].contains(tag) { capture = tag; buffer = "" }
        if inBody && blocks.contains(tag) { text += "\n" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard ignore == 0 else { return }
        if !capture.isEmpty { buffer += string }
        if inBody { text += string }
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        level -= 1
        if ignore > 0 { ignore -= 1; return }
        let tag = elementName.components(separatedBy: ":").last!.lowercased()
        if tag == capture {
            if tag == "title" && title.isEmpty { title = buffer.trimmed }
            if tag == "creator" && author.isEmpty { author = buffer.trimmed }
            if tag.hasPrefix("h") && heading.isEmpty { heading = buffer.trimmed }
            capture = ""
        }
        if inBody && blocks.contains(tag) { text += "\n" }
        if tag == "body" { inBody = false }
    }
}

extension EPUB {
    static func identify(_ bytes:Data) throws -> BookFormat {
        let archive = try ZipBook(bytes)
        if archive.has("META-INF/container.xml") { return .epub }
        if archive.has("word/document.xml") && archive.has("[Content_Types].xml") { return .docx }
        throw ReaderError("这个压缩包不含 EPUB 或 DOCX 正文，请选择原书。")
    }

    static func wordText(_ bytes: Data) throws -> String {
        var archive = try ZipBook(bytes)
        let data = try archive.extract("word/document.xml")
        guard let xml = String(data:data,encoding:.utf8),
              !xml.localizedCaseInsensitiveContains("<!DOCTYPE"),
              !xml.localizedCaseInsensitiveContains("<!ENTITY") else { throw ZipBook.invalid }
        let parser = XMLParser(data:data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        let reader = WordText()
        parser.delegate = reader
        guard parser.parse(), parser.parserError == nil else { throw ReaderError("DOCX 正文解析失败。") }
        return reader.body
    }
}

private final class WordText: NSObject, XMLParserDelegate {
    var body = ""
    private var inText = false
    func parser(_ parser:XMLParser, didStartElement name:String, namespaceURI:String?, qualifiedName:String?, attributes:[String:String] = [:]) {
        switch name {
        case "t": inText = true
        case "tab": body += "\t"
        case "br","cr": body += "\n"
        default: break
        }
    }
    func parser(_ parser:XMLParser,foundCharacters value:String) { if inText { body += value } }
    func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
        if name == "t" { inText = false }
        if name == "p" { body += "\n" }
    }
}
