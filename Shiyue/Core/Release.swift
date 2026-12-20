import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct AppVersion: Comparable, Equatable {
    let version: [Int]
    let build: Int
    init?(_ label: String, build: Int) {
        let parts = label.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        guard parts.count == 3, numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }), build >= 0 else { return nil }
        self.version = numbers
        self.build = build
    }
    init?(tag: String) {
        let parts = tag.dropFirst().components(separatedBy: "-b")
        guard tag.hasPrefix("v"), parts.count == 2, let n = Int(parts[1]) else { return nil }
        self.init(parts[0], build: n)
    }
    static func < (a: Self, b: Self) -> Bool {
        a.version == b.version ? a.build < b.build : a.version.lexicographicallyPrecedes(b.version)
    }
    var label: String { version.map(String.init).joined(separator: ".") }
    var tag: String { "v\(label)-b\(build)" }
    static var current: Self {
        let info = Bundle.main.infoDictionary ?? [:]
        return Self(info["CFBundleShortVersionString"] as? String ?? "1.1.0",
                    build: Int(info["CFBundleVersion"] as? String ?? "") ?? 1) ?? Self("1.1.0", build: 1)!
    }
}

struct ReaderRelease: Equatable, Identifiable {
    let version: AppVersion
    let ipa: URL
    let page: URL
    let size: Int64?
    let changes: [String]
    var id:String { version.tag }
    var label:String { version.label }
    var build:Int { version.build }
    func headline(installed:AppVersion = .current) -> String {
        installed.version == version.version ? "拾阅 \(label) 有更新" : "发现新版本 \(label)"
    }
    func comparison(installed:AppVersion = .current) -> String {
        let previous = installed.version == version.version ? "当前构建 \(installed.build)" : "当前 \(installed.label)（\(installed.build)）"
        return previous + "  →  新构建 \(build)"
    }
    var installer:URL? {
        var parts = URLComponents()
        parts.scheme = "apple-magnifier"
        parts.host = "install"
        parts.queryItems = [URLQueryItem(name:"url",value:ipa.absoluteString)]
        return parts.url
    }
}

enum UpdatePolicy {
    static func due(enabled:Bool, lastAttempt:TimeInterval?, now:TimeInterval) -> Bool {
        guard enabled else { return false }
        guard let lastAttempt else { return true }
        return now < lastAttempt || now - lastAttempt >= 6 * 3600
    }
    static func prompt(for version:AppVersion, manual:Bool, deferredTag:String?, until:TimeInterval, now:TimeInterval) -> Bool {
        manual || deferredTag != version.tag || now >= until
    }
}

struct UpdateClient {
    let repo: String
    var http: Transport = Network()
    static var current: Self {
        Self(repo: Bundle.main.object(forInfoDictionaryKey: "SYRepository") as? String ?? "yr123466/Shiyue-Release")
    }
    var releases: URL { URL(string: "https://github.com/\(repo)/releases/latest")! }
    func check(token: String, installed: AppVersion = .current) async throws -> AppVersion? {
        try await fetch(token:token,installed:installed)?.version
    }
    func fetch(token:String = "",installed:AppVersion = .current) async throws -> ReaderRelease? {
        guard repo.range(of: #"^[A-Za-z0-9_-][A-Za-z0-9_.-]*/[A-Za-z0-9_-][A-Za-z0-9_.-]*$"#, options:.regularExpression) != nil,
              let url = URL(string:"https://api.github.com/repos/\(repo)/releases/latest") else {
            throw ReaderError("GitHub 仓库配置有误。")
        }
        // Public release assets are available without API credentials or an API quota.
        // Never send a token to the download endpoint or to a redirect destination.
        if token.trimmed.isEmpty {
            let link = releases.appendingPathComponent("download").appendingPathComponent("update.json")
            var request = URLRequest(url:link,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:8)
            request.setValue("Shiyue-iOS/\(installed.label)",forHTTPHeaderField:"User-Agent")
            do {
                let manifest = try await http.send(request,limit:65_536,follow:true)
                return try parse(manifest.success(),installed:installed,manifest:true)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Older releases have no manifest. One API request also covers an unavailable CDN.
                try Task.checkCancellation()
            }
        }
        var r = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15)
        r.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
        r.setValue("Shiyue-iOS/\(installed.label)",forHTTPHeaderField:"User-Agent")
        if !token.trimmed.isEmpty { r.setValue("Bearer " + token.trimmed,forHTTPHeaderField:"Authorization") }
        let reply = try await http.send(r,limit:1_048_576,follow:false)
        switch reply.status {
        case 403,429: throw ReaderError("GitHub 暂时限制了请求，请稍后重试，或直接查看发布页。")
        case 404: throw ReaderError("暂未找到公开版本。")
        default: break
        }
        return try parse(reply.success(),installed:installed,manifest:false)
    }

    private func parse(_ data:Data,installed:AppVersion,manifest:Bool) throws -> ReaderRelease? {
        struct Release: Decodable {
            struct Asset: Decodable { let name:String; let size:Int64?; let state:String? }
            let schema:Int?
            let repository:String?
            let tag_name:String
            let assets:[Asset]
            let body:String?
            let draft:Bool?
            let prerelease:Bool?
        }
        let release = try JSONDecoder().decode(Release.self,from:data)
        guard release.draft != true,release.prerelease != true,
              let version = AppVersion(tag:release.tag_name),version.tag == release.tag_name else {
            throw ReaderError("未找到有效的正式发布版本。")
        }
        if manifest {
            let expected = "Shiyue-\(version.label)-b\(version.build)-unsigned.ipa"
            guard release.schema == 1,release.repository == repo,release.assets.count == 1,
                  let asset = release.assets.first,asset.name == expected,asset.state == "uploaded",
                  (asset.size ?? 0) > 0 else { throw ReaderError("更新清单与发布文件不一致。") }
        }
        guard version > installed else { return nil }
        // Only open the fixed repository's own release. Never follow arbitrary asset or notes URLs.
        let assets = release.assets.filter {
            ($0.state == nil || $0.state == "uploaded") && ($0.size ?? 1) > 0 &&
            $0.name.range(of:#"^[A-Za-z0-9][A-Za-z0-9_.-]*\.ipa$"#,options:.regularExpression) != nil
        }
        let expected = "Shiyue-\(version.label)-b\(version.build)-unsigned.ipa"
        guard let file = assets.first(where: { $0.name == expected }) ?? (assets.count == 1 ? assets.first : nil),
              let ipa = URL(string:"https://github.com/\(repo)/releases/download/\(version.tag)/\(file.name)"),
              let page = URL(string:"https://github.com/\(repo)/releases/tag/\(version.tag)") else {
            throw ReaderError("发布文件尚未就绪，请稍后再试。")
        }
        let lines = (release.body ?? "").components(separatedBy:.newlines).map { $0.trimmed }.filter { !$0.isEmpty }
        let bullets = lines.filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") || $0.hasPrefix("• ") }
        let changes = (bullets.isEmpty ? lines : bullets).prefix(4).map {
            String((bullets.isEmpty ? $0[...] : $0.dropFirst(2)).prefix(110))
        }
        return ReaderRelease(version:version,ipa:ipa,page:page,size:file.size,changes:changes)
    }
}
