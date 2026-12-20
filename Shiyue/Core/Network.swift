import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Reply {
    var status: Int
    var data: Data
    var mime = ""
    func success() throws -> Data {
        if status == 401 || status == 403 { throw ReaderError("登录已过期或权限不足，请检查授权。") }
        guard (200...299).contains(status) else { throw ReaderError("服务返回 HTTP \(status)。") }
        return data
    }
    func book() throws -> Data {
        let bytes = try success()
        guard !mime.contains("html"), !mime.contains("json") else { throw ReaderError("网盘没有返回原文件，请检查下载权限。") }
        return bytes
    }
}

protocol Transport {
    func send(_ request: URLRequest, limit: Int, follow: Bool) async throws -> Reply
}

private final class RedirectGate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let follow: Bool
    init(_ follow: Bool) { self.follow = follow }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Only explicit file downloads and public update manifests may redirect. Strip credentials on every hop.
        guard follow, request.url?.scheme == "https", request.url?.user == nil, request.url?.password == nil else { completionHandler(nil); return }
        var clean = request
        clean.setValue(nil, forHTTPHeaderField: "Authorization")
        clean.setValue(nil, forHTTPHeaderField: "Cookie")
        completionHandler(clean)
    }
}

struct Network: Transport {
    func send(_ request: URLRequest, limit: Int, follow: Bool = false) async throws -> Reply {
        guard request.url?.scheme == "https", request.url?.user == nil,
              request.url?.password == nil else { throw ReaderError("仅支持 HTTPS 地址。") }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 35
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config, delegate: RedirectGate(follow), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse else { throw ReaderError("服务器响应无效。") }
        let length = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard length <= limit else { throw ReaderError("下载内容超过大小限制。") }
        let data = length > 0 ? try Data.load(file, maxBytes: limit) : Data()
        return Reply(status: http.statusCode, data: data, mime: http.mimeType ?? "")
    }
}

enum Drive: String, CaseIterable, Identifiable {
    case baidu = "百度网盘", ali = "阿里云盘", quark = "夸克网盘", dav = "WebDAV", openlist = "OpenList / AList"
    var id: String { rawValue }
    var site: URL? {
        switch self {
        case .baidu: return URL(string: "https://pan.baidu.com/disk/main")
        case .ali: return URL(string: "https://www.alipan.com/drive")
        case .quark: return URL(string: "https://pan.quark.cn/")
        case .dav, .openlist: return nil
        }
    }
}

struct Account: Codable, Equatable {
    var address = ""
    var user = ""
    var secret = ""
}

struct Remote: Identifiable, Hashable {
    let name: String
    let key: String
    var folder: Bool
    var drive = ""
    var id: String { drive + "|" + key }
    var readable: Bool { folder || BookFormat.named(name) != nil }
}

struct Listing {
    var items: [Remote]
    var next: String? = nil
}

struct DriveClient {
    let provider: Drive
    let account: Account
    var http: Transport = Network()

    func list(_ dir: Remote? = nil, cursor: String? = nil) async throws -> Listing {
        switch provider {
        case .openlist:
            return try await MountService(account,http:http).list(folder:dir?.key ?? "/", cursor:cursor)
        case .dav:
            let dav = try DAV(account, http: http)
            return Listing(items: try await dav.list(dir?.key).filter(\.readable))
        case .quark:
            throw ReaderError("请从夸克网页下载或从系统文件导入。")
        case .baidu:
            let offset = Int(cursor ?? "") ?? 0
            let page: BaiduPage = try await baidu("file", ["method":"list", "dir":dir?.key ?? "/",
                "start":String(offset), "limit":"100", "order":"name", "web":"1"])
            let files = page.list.map {
                Remote(name: $0.server_filename, key: $0.isdir == 1 ? $0.path : String($0.fs_id), folder: $0.isdir == 1)
            }
            return Listing(items: files.filter(\.readable), next: files.count == 100 ? String(offset+100) : nil)
        case .ali:
            guard let dir else {
                let drives: AliDrives = try await ali("user/getDriveInfo", [:])
                var items = [Remote]()
                for (name, id) in [("资源库", drives.resource_drive_id), ("备份盘", drives.backup_drive_id), ("默认空间", drives.default_drive_id)] {
                    if let id, !id.isEmpty, !items.contains(where: { $0.drive == id }) {
                        items.append(Remote(name: name, key: "root", folder: true, drive: id))
                    }
                }
                return Listing(items: items)
            }
            var params: [String: Any] = ["drive_id":dir.drive, "parent_file_id":dir.key, "limit":100]
            if let cursor { params["marker"] = cursor }
            let page: AliPage = try await ali("openFile/list", params)
            let items = page.items.map { Remote(name: $0.name, key: $0.file_id, folder: $0.type == "folder", drive: dir.drive) }
            let marker = page.next_marker ?? ""
            return Listing(items: items.filter(\.readable), next: marker.isEmpty ? nil : marker)
        }
    }

    func backgroundLink(_ item: Remote) async throws -> URL {
        guard item.readable && !item.folder else { throw ReaderError("请选择书籍。") }
        if provider == .openlist { return try await MountService(account,http:http).direct(path:item.key) }
        guard provider == .ali else { throw ReaderError("当前来源不支持后台直链。") }
        let link:AliLink = try await ali("openFile/getDownloadUrl",["drive_id":item.drive,"file_id":item.key])
        return link.url
    }
    func download(_ item: Remote) async throws -> Data {
        guard !item.folder && item.readable else { throw ReaderError("请选择支持的书籍或文档。") }
        var request: URLRequest
        switch provider {
        case .openlist: return try await MountService(account,http:http).download(path:item.key)
        case .dav: return try await DAV(account, http: http).book(item.key)
        case .quark: throw ReaderError("请在夸克网页选择下载原文件。")
        case .baidu:
            guard UInt64(item.key) != nil else { throw ReaderError("文件 ID 无效。") }
            let meta: BaiduLinks = try await baidu("multimedia", ["method":"filemetas", "fsids":"[\(item.key)]", "dlink":"1"])
            guard let link = meta.list.first?.dlink, var parts = URLComponents(string: link),
                  let host = parts.host?.lowercased(), host.hasSuffix(".baidu.com") || host.hasSuffix(".baidupcs.com"),
                  parts.scheme == "https" else { throw ReaderError("百度未返回可用下载地址。") }
            parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name:"access_token", value: account.secret)]
            guard let url = parts.url else { throw ReaderError("百度下载地址无效。") }
            request = URLRequest(url: url)
            request.setValue("pan.baidu.com", forHTTPHeaderField:"User-Agent")
        case .ali:
            let link: AliLink = try await ali("openFile/getDownloadUrl", ["drive_id":item.drive, "file_id":item.key])
            request = URLRequest(url: link.url)
        }
        return try await http.send(request, limit: Limits.source, follow: true).book()
    }

    private func baidu<R: Decodable>(_ path: String, _ query: [String:String]) async throws -> R {
        var c = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/" + path)!
        c.queryItems = (query.merging(["access_token":account.secret]) { _, b in b }).map { URLQueryItem(name: $0.key, value: $0.value) }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = c.url else { throw ReaderError("百度网盘目录地址无效。") }
        let data = try await http.send(URLRequest(url: url), limit: Limits.index, follow: false).success()
        if let response = try? JSONDecoder().decode(BaiduStatus.self, from: data), response.errno != 0 {
            throw ReaderError("百度网盘返回 \(response.errno)，请检查令牌和下载权限。")
        }
        guard let payload = try? JSONDecoder().decode(R.self, from: data) else { throw ReaderError("百度网盘授权或响应无效。") }
        return payload
    }

    private func ali<R: Decodable>(_ path: String, _ body: [String:Any]) async throws -> R {
        var req = URLRequest(url: URL(string:"https://openapi.alipan.com/adrive/v1.0/" + path)!)
        req.httpMethod = "POST"
        req.setValue("Bearer " + account.secret, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await http.send(req, limit: Limits.index, follow: false).success()
        guard let decoded = try? JSONDecoder().decode(R.self, from: data) else { throw ReaderError("阿里云盘返回数据无效，请检查授权范围。") }
        return decoded
    }
}

private struct BaiduStatus: Decodable { var errno: Int }
private struct BaiduPage: Decodable {
    struct File: Decodable { var server_filename: String; var path: String; var fs_id: UInt64; var isdir: Int }
    var list: [File]
}
private struct BaiduLinks: Decodable {
    struct Link: Decodable { var dlink: String? }
    var list: [Link]
}
private struct AliDrives: Decodable { var default_drive_id: String?; var resource_drive_id: String?; var backup_drive_id: String? }
private struct AliPage: Decodable {
    struct File: Decodable { var name: String; var type: String; var file_id: String }
    var items: [File]
    var next_marker: String?
}
private struct AliLink: Decodable { var url: URL }

// OpenList and compatible AList servers. Only contact the origin provided by the user
// for authentication, metadata and directory APIs. Never send its token to a download URL.
struct MountService {
    private let root: URL
    private let account: Account
    private let http: Transport

    init(_ account: Account, http:Transport = Network()) throws {
        guard let url = URL(string:account.address.trimmed), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw ReaderError("请输入自己的 HTTPS 站点地址，不要带登录信息或查询参数。")
        }
        self.root = url
        self.account = account
        self.http = http
    }

    private struct Envelope<T:Decodable>: Decodable { let code:Int; let data:T? }
    private struct Session:Decodable { let token:String }
    private struct Directory:Decodable {
        struct Entry:Decodable { let name:String; let is_dir:Bool }
        let content:[Entry]?
        let total:Int
    }
    private struct Link:Decodable { let raw_url:String }

    private func post<T:Decodable>(_ route:String,body:[String:Any],authenticate:Bool = true) async throws -> T {
        let url = root.appendingPathComponent("api").appendingPathComponent(route)
        var request = URLRequest(url:url)
        request.httpMethod = "POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        if authenticate && !account.secret.isEmpty {
            request.setValue(account.secret,forHTTPHeaderField:"Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject:body)
        let bytes = try await http.send(request,limit:Limits.index,follow:false).success()
        guard let response = try? JSONDecoder().decode(Envelope<T>.self,from:bytes) else {
            throw ReaderError("服务响应无法识别，请使用 OpenList 或 AList 站点根地址。")
        }
        switch response.code {
        case 200:
            guard let value = response.data else { throw ReaderError("目录服务没有返回数据。") }
            return value
        case 401,403: throw ReaderError("未授权或没有目录读取权限，请重新登录。")
        case 402: throw ReaderError("需要有效的动态验证码。")
        default: throw ReaderError("目录服务返回 \(response.code)，请检查挂载和下载权限。")
        }
    }

    func login(user:String,password:String,otp:String) async throws -> Account {
        guard !user.trimmed.isEmpty, !password.isEmpty else { throw ReaderError("请输入站点用户名和密码。") }
        let digest = Data((password + "-https://github.com/alist-org/alist").utf8).fingerprint
        let result: Session = try await post("auth/login/hash",body:[
            "username":user.trimmed,"password":digest,"otp_code":otp.trimmed
        ],authenticate:false)
        guard !result.token.isEmpty else { throw ReaderError("获取站点登录凭据失败。") }
        return Account(address:root.absoluteString,user:user.trimmed,secret:result.token)
    }

    func list(folder:String,cursor:String?) async throws -> Listing {
        let page = Int(cursor ?? "") ?? 1
        let value: Directory = try await post("fs/list",body:[
            "path":folder,"password":"","page":page,"per_page":100,"refresh":false
        ])
        let all = value.content ?? []
        let prefix = folder == "/" ? "/" : folder + "/"
        let files = all.compactMap { file -> Remote? in
            guard !file.name.isEmpty, file.name != ".", file.name != "..", !file.name.contains("/") else { return nil }
            let item = Remote(name:file.name,key:prefix+file.name,folder:file.is_dir)
            return item.readable ? item : nil
        }
        return Listing(items:files,next:!all.isEmpty && page * 100 < value.total ? String(page + 1) : nil)
    }
    func direct(path:String) async throws -> URL {
        let meta:Link = try await post("fs/get",body:["path":path,"password":""])
        guard !meta.raw_url.isEmpty, let link = URL(string:meta.raw_url,relativeTo:root)?.absoluteURL,
              link.scheme == "https", link.host != nil, link.user == nil, link.password == nil else {
            throw ReaderError("没有可用的 HTTPS 下载地址。请检查挂载服务的代理下载设置。")
        }
        return link
    }
    func download(path:String) async throws -> Data {
        let link = try await direct(path:path)
        return try await http.send(URLRequest(url:link),limit:Limits.source,follow:true).book()
    }
}
