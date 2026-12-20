import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct DAV {
    let root: URL
    private let header: String
    private let http: Transport
    init(_ account: Account, http: Transport = Network()) throws {
        guard let url = URL(string: account.address.trimmed), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              !account.user.contains(":"), !account.user.isEmpty else {
            throw ReaderError("请填写 HTTPS WebDAV 文件夹地址及用户名。")
        }
        // Appending an empty directory component can add two slashes on Darwin.
        // Keep the percent-encoded path intact and append exactly one delimiter.
        guard let directory = Self.directory(url) else { throw ReaderError("无法识别 WebDAV 路径。") }
        root = directory
        header = "Basic " + Data((account.user + ":" + account.secret).utf8).base64EncodedString()
        self.http = http
    }

    private static func directory(_ url:URL) -> URL? {
        if url.absoluteString.hasSuffix("/") { return url }
        return URL(string:url.absoluteString + "/")
    }

    // Foundation on Apple platforms may include a trailing "/" component for directories.
    // Split the encoded path first. Reject encoded separators instead of treating them as levels.
    private func components(_ url: URL) -> [String] {
        let path = URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedPath ?? ""
        return path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
    }
    private func checked(_ address: String, under base: URL) throws -> URL {
        guard let raw = URL(string: address, relativeTo: base)?.absoluteURL,
              raw.scheme == "https", raw.host?.lowercased() == root.host?.lowercased(),
              (raw.port ?? 443) == (root.port ?? 443), raw.query == nil, raw.fragment == nil,
              raw.user == nil, raw.password == nil else { throw ReaderError("WebDAV 地址超出服务器范围。") }
        let prefix = components(root)
        let path = components(raw)
        guard path.starts(with: prefix), !path.contains(".."), !path.contains("."),
              !path.contains(where: { $0.contains("/") || $0.contains("\\") }) else {
            throw ReaderError("WebDAV 文件不在所选目录中。")
        }
        return raw
    }
    private func request(_ url: URL, _ method: String = "GET") throws -> URLRequest {
        var r = URLRequest(url: try checked(url.absoluteString, under: root))
        r.httpMethod = method
        r.setValue(header, forHTTPHeaderField:"Authorization")
        return r
    }
    func list(_ key: String? = nil) async throws -> [Remote] {
        let folder = try checked(key ?? root.absoluteString, under: root)
        var r = try request(folder, "PROPFIND")
        r.setValue("1", forHTTPHeaderField: "Depth")
        r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>"#.utf8)
        let reply = try await http.send(r, limit: Limits.index, follow: false)
        let data = try reply.success()
        guard !String(decoding: data, as: UTF8.self).localizedCaseInsensitiveContains("<!ENTITY") else { throw ReaderError("目录 XML 不受支持。") }
        let parser = XMLParser(data: data)
        let handler = DAVXML()
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = handler
        guard parser.parse(), handler.multistatus else { throw ReaderError("请检查 WebDAV 路径，服务器未返回文件列表。") }
        var seen = Set<String>()
        return handler.items.compactMap { element -> Remote? in
            guard var url = try? checked(element.0, under: folder), components(url).starts(with: components(folder)),
                  components(url).count == components(folder).count + 1 else { return nil }
            let dir = element.1 || url.hasDirectoryPath
            if dir, let path = Self.directory(url) { url = path }
            guard seen.insert(url.absoluteString).inserted else { return nil }
            return Remote(name: url.lastPathComponent, key: url.absoluteString, folder: dir)
        }.sorted { $0.folder == $1.folder ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.folder }
    }
    func book(_ key: String) async throws -> Data {
        let r = try request(checked(key, under: root))
        return try await http.send(r, limit: Limits.source, follow: true).book()
    }

    // One file per installation. Concurrent writers can never replace each other's files.
    func sync<State: DAVSnapshot>(_ local: State, device: UUID) async throws -> State {
        try local.validate()
        let folder = root.appendingPathComponent(State.folder, isDirectory: true)
        let own = folder.appendingPathComponent(device.uuidString + ".json")
        let created = try await http.send(request(folder,"MKCOL"), limit: 1_048_576, follow: false)
        if ![200,201,204,405,409].contains(created.status) { _ = try created.success() }
        let devices = try await list(folder.absoluteString).filter {
            !$0.folder && $0.name.hasSuffix(".json") && UUID(uuidString: String($0.name.dropLast(5))) != nil
        }
        guard devices.count <= 64 else { throw ReaderError("同步目录设备数超过 64。") }
        var merged = local
        var previous: State?
        for entry in devices {
            try Task.checkCancellation()
            let r = try request(checked(entry.key, under: folder))
            let bytes = try await http.send(r, limit: Limits.cloud, follow: false).success()
            let peer = try JSONDecoder().decode(State.self, from: bytes)
            try peer.validate()
            if entry.name == own.lastPathComponent { previous = peer }
            merged.merge(peer)
        }
        try merged.validate()
        if previous != merged {
            let bytes = try JSONEncoder().encode(merged)
            guard bytes.count <= Limits.cloud else { throw ReaderError("同步数据超过 4 MB。") }
            var put = try request(own, "PUT")
            put.setValue("application/json", forHTTPHeaderField:"Content-Type")
            put.httpBody = bytes
            _ = try await http.send(put, limit: 1_048_576, follow: false).success()
        }
        return merged
    }
}

private final class DAVXML: NSObject, XMLParserDelegate {
    var items = [(String,Bool)]()
    var href = "", inHref = false, isDir = false, multistatus = false
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes a: [String:String] = [:]) {
        switch name {
        case "multistatus": multistatus = true
        case "response": href = ""; isDir = false
        case "href": inHref = true
        case "collection": isDir = true
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { if inHref { href += s } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        if name == "href" { inHref = false }
        if name == "response" && !href.trimmed.isEmpty { items.append((href.trimmed, isDir)) }
    }
}
