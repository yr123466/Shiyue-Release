import XCTest
#if canImport(CoreText)
import CoreText
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ReaderCore

private final class Mock: Transport {
    var replies: [Reply]
    var requests = [URLRequest]()
    var redirects = [Bool]()
    init(_ examples: [String]) { replies = examples.map { Reply(status: 200, data: Data($0.utf8)) } }
    func send(_ request: URLRequest, limit: Int, follow: Bool) async throws -> Reply {
        requests.append(request)
        redirects.append(follow)
        guard !replies.isEmpty else { throw ReaderError("多余的请求") }
        return replies.removeFirst()
    }
}

final class ReaderTests: XCTestCase {
    func testFontOrderAndLegacyPreferences() throws {
        var old = Typography()
        old.face = .rounded
        let saved = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding:saved,as:UTF8.self).contains("fontStack"))
        var restored = try JSONDecoder().decode(Typography.self,from:saved)
        XCTAssertEqual(restored.orderedFonts,["@rounded"])
        restored.setFonts(["MyFont","@system","MyFont","@ping"])
        XCTAssertEqual(restored.orderedFonts,["MyFont","@system","@ping"])
        XCTAssertEqual(try JSONDecoder().decode(Typography.self,from:JSONEncoder().encode(restored)),restored)
        restored.setFonts([])
        XCTAssertEqual(restored.orderedFonts,["@system","@ping"])
        restored.fontStack = ["duplicate","duplicate"]
        XCTAssertThrowsError(try restored.validate())
    }
#if canImport(CoreText)
    func testFontRegistrationAndCascade() throws {
        // Original single-glyph fixtures. The primary covers A, both collection faces cover 书.
        let dir = try temp()
        let first = Data(base64Encoded:"AAEAAAAKAIAAAwAgT1MvMkUhRDUAAAEoAAAAYGNtYXAADACUAAABkAAAADRnbHlmGN77eQAAAcwAAAAYaGVhZDAFRLIAAACsAAAANmhoZWEFegH2AAAA5AAAACRobXR4ArwAAAAAAYgAAAAGbG9jYQAMAAAAAAHEAAAABm1heHAABAAFAAABCAAAACBuYW1lZphPHQAAAeQAAADGcG9zdGZ5eHQAAAKsAAAAKwABAAAAAQAA3sX/EF8PPPUAAwPoAAAAAOdLgIsAAAAA50uAiwBkAAAB9AK8AAAAAwACAAAAAAAAAAEAAAMg/zgAAAJYAGQAZAH0AAEAAAAAAAAAAAAAAAAAAAABAAEAAAACAAMAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwJYAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAAAEEAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAACWAAAAGQAAAAAAAIAAAADAAAAFAADAAEAAAAUAAQAIAAAAAQABAABAAAAQf//AAAAQf///8AAAQAAAAAAAAAAAAwAAAABAGQAAAH0ArwAAgAAMxMTZMjIArz9RAAAAAoAfgABAAAAAAABABEAAAABAAAAAAACAAcAEQABAAAAAAADABEAAAABAAAAAAAEABEAAAABAAAAAAAGABEAAAADAAEECQABACIAGAADAAEECQACAA4AOgADAAEECQADACIAGAADAAEECQAEACIAGAADAAEECQAGACIAGFNoaXl1ZVFBVGlueUFscGhhUmVndWxhcgBTAGgAaQB5AHUAZQBRAEEAVABpAG4AeQBBAGwAcABoAGEAUgBlAGcAdQBsAGEAcgAAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAQIEdGVzdAA=")!
        let collection = Data(base64Encoded:"dHRjZgABAAAAAAACAAAAFAAAAuQAAQAAAAoAgAADACBPUy8yk0WaWgAAAWQAAABgY21hcAAMTrkAAAHEAAAANGdseWYY3vt5AAAAwAAAABhoZWFkMAVEsgAAAQAAAAA2aGhlYQV6AfYAAAFAAAAAJGhtdHgCvAAAAAABOAAAAAZsb2NhAAwAAAAAAPgAAAAGbWF4cAAEAAUAAADYAAAAIG5hbWUSZkXlAAAB+AAAAMBwb3N0Znl4dAAAArgAAAArAAEAZAAAAfQCvAACAAAzExNkyMgCvP1EAAEAAAACAAMAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAAAABAAAAAQAA3uLWRl8PPPUAAwPoAAAAAOdLgIsAAAAA50uAiwBkAAAB9AK8AAAAAwACAAAAAAAAAlgAAABkAAAAAQAAAyD/OAAAAlgAZABkAfQAAQAAAAAAAAAAAAAAAAAAAAEAAwJYAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAAAAAAAAAAAAAPz8/PwAATmZOZgMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAAAAAACAAAAAwAAABQAAwABAAAAFAAEACAAAAAEAAQAAQAATmb//wAATmb//7GbAAEAAAAAAAAACgB+AAEAAAAAAAEADwAAAAEAAAAAAAIABwAPAAEAAAAAAAMADwAAAAEAAAAAAAQADwAAAAEAAAAAAAYADwAAAAMAAQQJAAEAHgAWAAMAAQQJAAIADgA0AAMAAQQJAAMAHgAWAAMAAQQJAAQAHgAWAAMAAQQJAAYAHgAWU2hpeXVlUUFUaW55SGFuUmVndWxhcgBTAGgAaQB5AHUAZQBRAEEAVABpAG4AeQBIAGEAbgBSAGUAZwB1AGwAYQByAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAQIEdGVzdAAAAQAAAAoAgAADACBPUy8yk0WaWgAAAWQAAABgY21hcAAMTrkAAAHEAAAANGdseWYY3vt5AAAAwAAAABhoZWFkMAVEsgAAAQAAAAA2aGhlYQV6AfYAAAFAAAAAJGhtdHgCvAAAAAABOAAAAAZsb2NhAAwAAAAAAPgAAAAGbWF4cAAEAAUAAADYAAAAIG5hbWUYZT77AAADkAAAAMBwb3N0Znl4dAAAArgAAAArAAAACgB+AAEAAAAAAAEADwAAAAEAAAAAAAIABwAPAAEAAAAAAAMADwAAAAEAAAAAAAQADwAAAAEAAAAAAAYADwAAAAMAAQQJAAEAHgAWAAMAAQQJAAIADgA0AAMAAQQJAAMAHgAWAAMAAQQJAAQAHgAWAAMAAQQJAAYAHgAWU2hpeXVlUUFUaW55QWx0UmVndWxhcgBTAGgAaQB5AHUAZQBRAEEAVABpAG4AeQBBAGwAdABSAGUAZwB1AGwAYQBy")!
        let a = try ReaderFonts.install(first,ext:"TTF",in:dir,existing:[])
        defer { try? ReaderFonts.remove(a) }
        XCTAssertEqual(a.names,["ShiyueQATinyAlpha"])
        XCTAssertThrowsError(try ReaderFonts.install(first,ext:"ttf",in:dir,existing:Set(a.names)))
        XCTAssertThrowsError(try ReaderFonts.install(Data("bad".utf8),ext:"otf",in:dir,existing:[]))
        let b = try ReaderFonts.install(collection,ext:"ttc",in:dir,existing:Set(a.names))
        defer { try? ReaderFonts.remove(b) }
        XCTAssertEqual(b.names,["ShiyueQATinyAlt","ShiyueQATinyHan"])
        func rendered(_ names:[String]) -> [String] {
            let fonts = names.map { CTFontCreateWithName($0 as CFString,20,nil) }
            let font = ReaderFonts.cascade(CTFontCreateWithName(a.names[0] as CFString,20,nil),others:fonts)
            let text = NSAttributedString(string:"A书",attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font])
            let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(text)) as! [CTRun]
            return runs.map { run in
                let attr = CTRunGetAttributes(run) as NSDictionary
                return CTFontCopyPostScriptName(attr[kCTFontAttributeName] as! CTFont) as String
            }
        }
        XCTAssertEqual(rendered(b.names),a.names+[b.names[0]])
        XCTAssertEqual(rendered(Array(b.names.reversed())),a.names+[b.names[1]])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:dir.path).count,2)
    }
#endif

    private func fixture(_ file: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/" + file)
        return try Data.load(url)
    }
    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }
    func testChineseText() throws {
        let gb = try fixture("gb.txt")
        let a = try BookImporter.parse(gb, name: "a.TXT")
        let b = try BookImporter.parse(gb, name: "重命名.txt")
        XCTAssertEqual(a.book.id, b.book.id)
        XCTAssertEqual(a.doc.chapters.map(\.title), ["第一章 你好","第二章 你好"])
        XCTAssertEqual(try BookImporter.decode(Data([0xFF,0xFE,0x2d,0x4e])), "中")
        XCTAssertThrowsError(try BookImporter.parse(Data("<html>error".utf8), name: "b.txt"))
        XCTAssertEqual(Data("abc".utf8).fingerprint,"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
    func testEPUB() throws {
        let bytes = try fixture("book.epub")
        let a = try BookImporter.parse(bytes, name: "a.epub")
        XCTAssertEqual(a.book.title, "潮汐")
        XCTAssertEqual(a.book.author, "拾阅")
        XCTAssertEqual(a.doc.chapters.map(\.title), ["清晨","返航"])
        XCTAssertEqual(a.doc.chapters.first?.lines, ["清晨","船 离开了。"])
        XCTAssertThrowsError(try BookImporter.parse(Data(bytes.dropLast()), name:"a.epub"))
        var damaged = bytes
        if let range = bytes.range(of: Data("潮水".utf8)) { damaged[range.lowerBound] ^= 1 }
        XCTAssertThrowsError(try BookImporter.parse(damaged, name: "a.epub"))
    }
    func testCleanAndLocate() throws {
        let c = Chapter(title: "第一章", lines: ["第一章","请收藏本站","雨落","在河面。","在河面。","天晴。"])
        let rules = Cleanup(removeAds:true, deduplicate:true, joinLines:true, pattern:"天晴", replacement:"雨停")
        let result = try RenderText(c, rules)
        XCTAssertEqual(result.body, "第一章\n雨落在河面。\n雨停。")
        let p = Place(chapter:0,line:3,offset:1)
        XCTAssertEqual(result.place(chapter:0,at:result.location(p)),p)
        XCTAssertTrue(try RenderText(c, Cleanup()).body.contains("请收藏本站"))
        XCTAssertThrowsError(try Cleanup(pattern:"[").rule())
    }
    func testMergeAndTombstones() throws {
        var a = Reading()
        a.move(to: Place(chapter:8), fraction:0.8)
        a.toggle(Place())
        var b = a
        b.move(to: Place(chapter:2), fraction:0.2)
        b.toggle(Place())
        a.toggle(Place(chapter:7))
        let old = a
        a.merge(b)
        b.merge(old)
        XCTAssertEqual(a,b)
        XCTAssertEqual(b.position?.place.chapter,2)
        XCTAssertEqual(b.visible.map(\.place.chapter),[7])
        a.merge(old)
        XCTAssertEqual(a,b)
    }
    func testOldShelfAndCoverLimit() throws {
        let book = try BookImporter.parse(Data("测试".utf8),name:"old.txt").book
        var shelf = Shelf()
        shelf.books = [book]
        let data = try JSONEncoder().encode(shelf)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("artwork"))
        XCTAssertNil(try JSONDecoder().decode(Shelf.self,from:data).books.first?.artwork)
        shelf.books[0].artwork = Data(count:32769)
        XCTAssertThrowsError(try shelf.validate())
    }
    func testDeleteBackupAndRespectDailyRemoval() throws {
        let dir = try temp()
        let original = dir.appendingPathComponent("保留.txt")
        let daily = dir.appendingPathComponent("自动备份-2026-12-17.shiyue")
        let external = dir.appendingPathComponent("external")
        try FileManager.default.createDirectory(at:external,withIntermediateDirectories:true)
        let other = external.appendingPathComponent("外部.shiyue")
        for url in [original,daily,other] { try Data([1]).write(to:url) }
        XCTAssertFalse(BackupFiles.shouldCreate(daily,last:nil))
        let link = dir.appendingPathComponent("链接.shiyue")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:other)
        for url in [original,other,link] { XCTAssertThrowsError(try BackupFiles.remove(url,in:dir)) }
        try BackupFiles.remove(daily,in:dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath:daily.path))
        XCTAssertFalse(BackupFiles.shouldCreate(daily,last:daily.lastPathComponent))
        XCTAssertTrue(BackupFiles.shouldCreate(dir.appendingPathComponent("明天.shiyue"),last:daily.lastPathComponent))
        XCTAssertEqual(try Data(contentsOf:other),Data([1]))
    }
    func testBackupAndRollback() throws {
        let path = try temp()
        let db = try LibraryDB(at:path.appendingPathComponent("a.sqlite"))
        let one = try BookImporter.parse(Data("一二三".utf8),name:"一.txt")
        let two = try BookImporter.parse(try fixture("book.epub"),name:"二.epub")
        var shelf = Shelf()
        shelf.books.append(one.book)
        try db.add(one,to:shelf)
        shelf.books.append(two.book)
        shelf.cloud.entries[two.book.id,default:Reading()].toggle(Place(chapter:1))
        try db.add(two,to:shelf)
        shelf.typography.setFonts(["MyFont","@system","@ping"])
        shelf.books[0].artwork = Data([1,2,3])
        try db.save(shelf)
        let backup = path.appendingPathComponent("a.shiyue")
        try db.backup(to:backup)
        let restored = try LibraryDB(at:path.appendingPathComponent("b.sqlite"))
        let damaged = path.appendingPathComponent("bad.shiyue")
        try Data(Data(contentsOf:backup).dropLast(2)).write(to:damaged)
        XCTAssertThrowsError(try restored.restore(from:damaged))
        XCTAssertNil(try restored.shelf())
        XCTAssertThrowsError(try restored.source(one.book.id))
        let after = try restored.restore(from: backup)
        XCTAssertEqual(after.books.count,2)
        XCTAssertEqual(after.typography.orderedFonts,shelf.typography.orderedFonts)
        XCTAssertEqual(after.books[0].artwork,Data([1,2,3]))
        XCTAssertEqual(after.cloud,shelf.cloud)
        XCTAssertEqual(try restored.source(two.book.id),two.source)
        XCTAssertEqual(try restored.document(one.book.id).chapters,one.doc.chapters)
        let again = try restored.restore(from:backup)
        XCTAssertEqual(again.books.count,2)
    }
    let credentials = Account(address:"https://files.example/dav",user:"u",secret:"p")
    func testWebDAV() async throws {
        let mock = Mock([#"<D:multistatus xmlns:D="DAV:"><D:response><D:href>/dav/</D:href></D:response><D:response><D:href>/dav/%E4%B9%A6%20A.txt</D:href></D:response><D:response><D:href>/dav/folder/</D:href><D:collection/></D:response><D:response><D:href>https://evil.example/dav/file.txt</D:href></D:response><D:response><D:href>/dav/%2E%2E/b.epub</D:href></D:response></D:multistatus>"#])
        let dav = try DAV(credentials,http:mock)
        let page = try await dav.list()
        XCTAssertEqual(page.map(\.name),["folder","书 A.txt"])
        XCTAssertEqual(mock.requests.first?.value(forHTTPHeaderField:"Depth"),"1")
        XCTAssertEqual(mock.redirects,[false])
        do { _ = try await dav.book("https://evil.example/a.txt"); XCTFail() } catch {}
        XCTAssertEqual(mock.requests.count, 1)
    }
    func testDAVSync() async throws {
        let other = UUID(), here = UUID(), id = Data("source".utf8).fingerprint
        var a = CloudState(), b = CloudState()
        a.entries[id,default:Reading()].toggle(Place(chapter:1))
        b.entries[id,default:Reading()].toggle(Place(chapter:2))
        let mock = Mock(["","<multistatus xmlns='DAV:'><response><href>/dav/ShiyueSync/\(other.uuidString).json</href></response></multistatus>",
                         String(decoding:try JSONEncoder().encode(b),as:UTF8.self),""])
        mock.replies[0].status = 405
        let merged = try await DAV(credentials,http:mock).sync(a,device:here)
        XCTAssertEqual(merged.entries[id]?.visible.count,2)
        XCTAssertEqual(mock.requests.compactMap(\.httpMethod),["MKCOL","PROPFIND","GET","PUT"])
        XCTAssertEqual(mock.requests.last?.url?.lastPathComponent,here.uuidString+".json")
        let encoded = try XCTUnwrap(mock.requests.last?.httpBody)
        XCTAssertEqual(try JSONDecoder().decode(CloudState.self,from:encoded),merged)
        XCTAssertFalse(String(decoding:encoded,as:UTF8.self).contains("source"))
    }
    func testBaidu() async throws {
        let mock = Mock([#"{"errno":0,"list":[{"path":"/a.txt","fs_id":98765432123456789,"server_filename":"a.txt","isdir":0}]}"#,
                         #"{"errno":0,"list":[{"dlink":"https://d.pcs.baidu.com/file/example?x=1"}]}"#,"abc"])
        let client = DriveClient(provider:.baidu,account:Account(secret:"test"),http:mock)
        let list = try await client.list()
        let item = try XCTUnwrap(list.items.first)
        XCTAssertEqual(item.key,"98765432123456789")
        let data = try await client.download(item)
        XCTAssertEqual(data,Data("abc".utf8))
        XCTAssertEqual(mock.requests.last?.value(forHTTPHeaderField:"User-Agent"),"pan.baidu.com")
        XCTAssertEqual(mock.redirects,[false,false,true])
    }
    func testAli() async throws {
        let mock = Mock([#"{"default_drive_id":"1","resource_drive_id":"1","backup_drive_id":"2"}"#,
                         #"{"items":[{"name":"x.epub","file_id":"x","type":"file"}],"next_marker":"p2"}"#,
                         #"{"url":"https://cdn.example/d"}"#,"zip"])
        let client = DriveClient(provider:.ali,account:Account(secret:"test"),http:mock)
        let drives = try await client.list()
        XCTAssertEqual(drives.items.count,2)
        let list = try await client.list(drives.items.first)
        XCTAssertEqual(list.next,"p2")
        let data = try await client.download(XCTUnwrap(list.items.first))
        XCTAssertEqual(data,Data("zip".utf8))
        XCTAssertNil(mock.requests.last?.value(forHTTPHeaderField:"Authorization"))
        XCTAssertEqual(mock.requests.first?.value(forHTTPHeaderField:"Authorization"), "Bearer test")
    }
    func testUpdate() async throws {
        let v1 = try XCTUnwrap(AppVersion(tag:"v1.0.0-b1"))
        let v2 = try XCTUnwrap(AppVersion(tag:"v1.0.0-b2"))
        XCTAssertLessThan(v1,v2)
        XCTAssertGreaterThan(try XCTUnwrap(AppVersion(tag:"v2.0.0-b1")),v2)
        XCTAssertEqual(v1.label,v2.label)
        let json = #"{"tag_name":"v1.0.0-b2","assets":[{"name":"Shiyue.ipa"}]}"#
        let mock = Mock([json,json])
        let api = UpdateClient(repo:"test/repo",http:mock)
        let newer = try await api.check(token:"test", installed:v1)
        XCTAssertEqual(newer,v2)
        let old = try await api.check(token:"test", installed:v2)
        XCTAssertNil(old)
    }
}

extension ReaderTests {
    func testGenericDataAndAdditionalTextTypes() throws {
        let original = Data("第一章 试读\n午后".utf8)
        for n in ["一本书","测试.TXT","随笔.md","随笔.MARKDOWN","下载.bin","文章.text"] {
            let decoded = try BookImporter.parse(original,name:n)
            XCTAssertEqual(decoded.doc.chapters.first?.lines.last,"午后")
        }
        let renamed = try BookImporter.parse(fixture("book.epub"),name:"下载文件.dat")
        XCTAssertEqual(renamed.book.format,.epub)
        let utf = try XCTUnwrap("Reading 小书".data(using:.utf16LittleEndian))
        XCTAssertEqual(try BookImporter.decode(utf),"Reading 小书")
        XCTAssertThrowsError(try BookImporter.parse(Data("%PNG".utf8),name:"非文本.png"))
        XCTAssertThrowsError(try BookImporter.parse(Data("<!doctype html><title>登录</title>".utf8),name:"download.txt"))
    }
    func testReadAllChunksAndRejectOverflow() throws {
        let dir = try temp()
        let file = dir.appendingPathComponent("未命名.txt")
        let bytes = Data(repeating:65,count:512*1024+15)
        try bytes.write(to:file)
        XCTAssertEqual(try Data.load(file,maxBytes:bytes.count),bytes)
        XCTAssertThrowsError(try Data.load(file,maxBytes:bytes.count-1))
        try Data().write(to:file)
        XCTAssertThrowsError(try Data.load(file))
    }
    func testWordImportAndRestore() throws {
        let src = try fixture("letter.docx")
        let word = try BookImporter.parse(src,name:"信.docx")
        XCTAssertEqual(word.book.format,.docx)
        XCTAssertEqual(word.doc.chapters.first?.lines,["第一章 试读","湖边的信"])
        let dir = try temp()
        let a = try LibraryDB(at:dir.appendingPathComponent("a.db"))
        var state = Shelf()
        state.books.append(word.book)
        try a.add(word,to:state)
        let file = dir.appendingPathComponent("a.shiyue")
        try a.backup(to:file)
        let b = try LibraryDB(at:dir.appendingPathComponent("b.db"))
        _ = try b.restore(from:file)
        XCTAssertEqual(try b.source(word.book.id),src)
    }
    #if canImport(PDFKit)
    func testPDF() throws {
        let book = try BookImporter.parse(fixture("notes.pdf"),name:"Notes.pdf")
        XCTAssertEqual(book.book.format,.pdf)
        XCTAssertEqual(book.doc.chapters.count,2)
        XCTAssertEqual(book.doc.chapters.last?.lines.first,"A second page.")
    }
    #endif
    func testMountLoginFoldersAndDownload() async throws {
        let mock = Mock([
            #"{"code":200,"data":{"token":"test-session"}}"#,
            #"{"code":200,"data":{"total":1,"content":[{"name":"夸克","is_dir":true}]}}"#,
            #"{"code":200,"data":{"total":105,"content":[{"name":"漫画.png","is_dir":false},{"name":"入门.txt","is_dir":false}]}}"#,
            #"{"code":200,"data":{"raw_url":"https://files.example/1?sign=signed"}}"#,
            "第一章 远山\n海岸"
        ])
        let a = Account(address:"https://storage.example/mounts/")
        let authorized = try await MountService(a,http:mock).login(user:"reader",password:"example",otp:"")
        let c = DriveClient(provider:.openlist,account:authorized,http:mock)
        let root = try await c.list()
        let books = try await c.list(root.items.first)
        XCTAssertEqual(books.next,"2")
        XCTAssertEqual(books.items.count,1)
        let item = try XCTUnwrap(books.items.first)
        XCTAssertEqual(item.key,"/夸克/入门.txt")
        let data = try await c.download(item)
        XCTAssertEqual(try BookImporter.parse(data,name:item.name).doc.chapters.first?.title,"第一章 远山")
        XCTAssertEqual(mock.requests[0].url?.path,"/mounts/api/auth/login/hash")
        XCTAssertEqual(mock.requests[1].value(forHTTPHeaderField:"Authorization"),"test-session")
        XCTAssertNil(mock.requests.last?.value(forHTTPHeaderField:"Authorization"))
        XCTAssertEqual(mock.redirects,[false,false,false,false,true])
    }
    func testMountRejectsInvalidLink() async throws {
        let mock = Mock([#"{"code":200,"data":{"raw_url":"http://files.example/1"}}"#])
        let a = Account(address:"https://storage.example",secret:"test")
        do {
            _ = try await MountService(a,http:mock).download(path:"/一.txt")
            XCTFail("did not reject non-HTTPS link")
        } catch { XCTAssertEqual(mock.requests.count,1) }
        XCTAssertThrowsError(try MountService(Account(address:"http://invalid.example")))
    }
}


extension ReaderTests {
    func testReleaseSheetAndTrustedAsset() async throws {
        let old = try XCTUnwrap(AppVersion(tag:"v1.0.0-b11"))
        let data = #"{"tag_name":"v1.0.0-b12","body":"说明\n\n- 新书库\n- 更新提示","assets":[{"name":"Shiyue-1.0.0-b12-unsigned.ipa.sha256"},{"name":"Shiyue-1.0.0-b12-unsigned.ipa","size":123456,"state":"uploaded","browser_download_url":"https://example.com/not-trusted.ipa"}]}"#
        let mock = Mock([data])
        mock.replies.insert(Reply(status:404,data:Data()),at:0)
        let api = UpdateClient(repo:"owner/Shiyue-Release",http:mock)
        let result = try await api.fetch(installed:old)
        let item = try XCTUnwrap(result)
        XCTAssertEqual(mock.redirects,[true,false])
        XCTAssertEqual(mock.requests.last?.url?.host,"api.github.com")
        XCTAssertEqual(item.headline(installed:old),"拾阅 1.0.0 有更新")
        XCTAssertEqual(item.comparison(installed:old),"当前构建 11  →  新构建 12")
        XCTAssertEqual(item.headline(installed:AppVersion("0.9.0",build:99)!),"发现新版本 1.0.0")
        XCTAssertEqual(item.changes,["新书库","更新提示"])
        XCTAssertEqual(item.size,123456)
        XCTAssertEqual(item.ipa.absoluteString,"https://github.com/owner/Shiyue-Release/releases/download/v1.0.0-b12/Shiyue-1.0.0-b12-unsigned.ipa")
        XCTAssertEqual(item.page.absoluteString,"https://github.com/owner/Shiyue-Release/releases/tag/v1.0.0-b12")
        let launch = try XCTUnwrap(item.installer)
        XCTAssertEqual(URLComponents(url:launch,resolvingAgainstBaseURL:false)?.queryItems?.first?.value,item.ipa.absoluteString)
        XCTAssertNil(mock.requests.first?.value(forHTTPHeaderField:"Authorization"))
    }
    func testRejectUnpublishedOrUnsafeInstall() async throws {
        let old = AppVersion("1.0.0",build:1)!
        for json in [
            #"{"tag_name":"v1.0.0-b2","assets":[{"name":"../bad.ipa"}]}"#,
            #"{"tag_name":"v1.0.0-b2","assets":[{"name":"ok.ipa","size":0}]}"#,
            #"{"tag_name":"v1.0.0-b2","assets":[{"name":"ok.ipa","state":"starter"}]}"#,
            #"{"tag_name":"v1.0.0-b2","prerelease":true,"assets":[{"name":"ok.ipa"}]}"#,
            #"{"tag_name":"v1.0.0-b2","assets":[{"name":"file.zip"}]}"#
        ] {
            do {
                _ = try await UpdateClient(repo:"owner/repo",http:Mock([json])).fetch(token:"test",installed:old)
                XCTFail("Unusable download accepted")
            } catch is ReaderError { }
        }
    }
    private var sampleManifest:String {
        #"{"schema":1,"repository":"owner/repo","tag_name":"v1.0.0-b15","body":"- 更新提示","assets":[{"name":"Shiyue-1.0.0-b15-unsigned.ipa","size":47000,"state":"uploaded","browser_download_url":"https://example.com/other.ipa"}]}"#
    }
    func testPublicManifestSkipsAPIAndChecksBuild() async throws {
        let mock = Mock([sampleManifest,sampleManifest])
        let client = UpdateClient(repo:"owner/repo",http:mock)
        let result = try await client.fetch(installed:AppVersion("1.0.0",build:14)!)
        let next = try XCTUnwrap(result)
        XCTAssertEqual(next.build,15)
        XCTAssertEqual(next.changes,["更新提示"])
        XCTAssertEqual(next.ipa.absoluteString,"https://github.com/owner/repo/releases/download/v1.0.0-b15/Shiyue-1.0.0-b15-unsigned.ipa")
        let latest = try await client.fetch(installed:next.version)
        XCTAssertNil(latest)
        XCTAssertEqual(mock.redirects,[true,true])
        for request in mock.requests {
            XCTAssertEqual(request.url?.absoluteString,"https://github.com/owner/repo/releases/latest/download/update.json")
            XCTAssertNil(request.value(forHTTPHeaderField:"Authorization"))
        }
    }
    func testBadManifestFallsBackToAPIOnce() async throws {
        for example in ["<html/>",sampleManifest.replacingOccurrences(of:"owner/repo",with:"other/repo"),
                        sampleManifest.replacingOccurrences(of:"47000",with:"0"),
                        sampleManifest.replacingOccurrences(of:"-b15-unsigned.ipa",with:"-b2-unsigned.ipa")] {
            let mock = Mock([example,#"{"tag_name":"v1.0.0-b12","assets":[{"name":"Shiyue.ipa"}]}"#])
            let answer = try await UpdateClient(repo:"owner/repo",http:mock).fetch(installed:AppVersion("1.0.0",build:1)!)
            XCTAssertEqual(answer?.build,12)
            XCTAssertEqual(mock.redirects,[true,false])
            XCTAssertEqual(mock.requests.last?.url?.host,"api.github.com")
        }
    }
    func testTokenNeverSentToManifest() async throws {
        let mock = Mock([sampleManifest])
        _ = try await UpdateClient(repo:"owner/repo",http:mock).fetch(token:"test",installed:AppVersion("1.0.0",build:1)!)
        XCTAssertEqual(mock.redirects,[false])
        XCTAssertEqual(mock.requests.first?.url?.host,"api.github.com")
        XCTAssertEqual(mock.requests.first?.value(forHTTPHeaderField:"Authorization"),"Bearer test")
    }
    func testAutomaticUpdatesAndLater() throws {
        let v = AppVersion("1.0.0",build:12)!
        XCTAssertTrue(UpdatePolicy.due(enabled:true,lastAttempt:nil,now:5))
        XCTAssertFalse(UpdatePolicy.due(enabled:false,lastAttempt:nil,now:5))
        XCTAssertFalse(UpdatePolicy.due(enabled:true,lastAttempt:1,now:90))
        XCTAssertTrue(UpdatePolicy.due(enabled:true,lastAttempt:1,now:21601))
        XCTAssertFalse(UpdatePolicy.prompt(for:v,manual:false,deferredTag:v.tag,until:100,now:99))
        XCTAssertTrue(UpdatePolicy.prompt(for:v,manual:true,deferredTag:v.tag,until:100,now:99))
        XCTAssertTrue(UpdatePolicy.prompt(for:v,manual:false,deferredTag:v.tag,until:100,now:100))
        XCTAssertTrue(UpdatePolicy.prompt(for:v,manual:false,deferredTag:"v1.0.0-b11",until:100,now:99))
    }
}

extension ReaderTests {
    private func samplePassage() throws -> Passage {
        let imported = try BookImporter.parse(Data("小船🌊靠岸。\n灯火如星。".utf8),name:"渡口.txt")
        let chapter = imported.doc.chapters[0]
        let text = try RenderText(chapter,Cleanup())
        return try XCTUnwrap(Passage(book:imported.book,chapter:0,title:chapter.title,text:text,
                                  range:(text.body as NSString).range(of:"🌊靠岸。\n灯火")))
    }
    func testResponsiveSpreadAndGestures() {
        XCTAssertEqual(ReadingMode.automatic.columns(width:1210,height:834,sidebar:false),2)
        XCTAssertEqual(ReadingMode.automatic.columns(width:834,height:1210,sidebar:false),1)
        XCTAssertEqual(ReadingMode.automatic.columns(width:1210,height:834,sidebar:true),1)
        XCTAssertEqual(ReadingMode.spread.columns(width:520,height:380,sidebar:false),1)
        XCTAssertEqual(ReadingMode.spread.columns(width:834,height:1210,sidebar:false),2)
        XCTAssertEqual(ReadingMode.scroll.columns(width:1366,height:1024,sidebar:false),1)
        XCTAssertEqual(ReadingMode.firstPage(9,columns:2),8)
        XCTAssertEqual(ReadingMode.firstPage(9,columns:1),9)
        XCTAssertEqual(TapStyle.edges.turn(fraction:0.27,edge:0.27),0)
        XCTAssertEqual(TapStyle.reverse.turn(fraction:0.10,edge:0.30),1)
        XCTAssertEqual(TapStyle.off.turn(fraction:0.85,edge:0.30),0)
        XCTAssertEqual(TapStyle.forward.turn(fraction:0.15,edge:0.30),1)
    }
    func testSelectionAndCleanupRoundTrip() throws {
        let item = try samplePassage()
        try item.validate()
        XCTAssertEqual(item.start,Place(line:0,offset:2))
        XCTAssertEqual(item.end,Place(line:1,offset:2))
        XCTAssertEqual(item.quote,"🌊靠岸。\n灯火")
        let sample = Chapter(title:"正文",lines:["小船🌊靠岸。","灯火如星。"])
        let text = try RenderText(sample,Cleanup(pattern:"小船",replacement:"木船悄悄地"))
        let range = try XCTUnwrap(item.range(in:text))
        XCTAssertEqual((text.body as NSString).substring(with:range),item.quote)
        XCTAssertNil(item.range(in:try RenderText(sample,Cleanup(pattern:"灯火",replacement:"烛火"))))
        XCTAssertTrue(item.markdown.contains("> 🌊靠岸。\n> 灯火"))
        let book = try BookImporter.parse(Data("文字".utf8),name:"a.txt").book
        XCTAssertNil(Passage(book:book,chapter:0,title:"正文",text:text,range:NSRange(location:NSNotFound,length:20)))
        let raw = try RenderText(sample,Cleanup())
        let half = Passage(book:book,chapter:0,title:"正文",text:raw,range:NSRange(location:3,length:1))
        XCTAssertEqual(half?.quote,"🌊")
    }
    func testSeparateMarksOnSamePageAndTombstones() throws {
        let one = try samplePassage()
        var two = try samplePassage()
        two.note = "第二份笔记"
        var a = Notebook()
        try a.save(one)
        var b = a
        try b.save(two)
        a.delete(one.id)
        let old = b
        b.merge(a)
        a.merge(old)
        XCTAssertEqual(a,b)
        XCTAssertEqual(a.list(bookID:two.bookID).map(\.id),[two.id])
        XCTAssertThrowsError(try b.save(one))
        two.note = "编辑后"
        try a.save(two)
        a.merge(old)
        XCTAssertEqual(a.items[two.id]?.note,"编辑后")
        var invalid = try samplePassage()
        invalid.start = invalid.end
        XCTAssertThrowsError(try a.save(invalid))
        a.delete(two.id)
        let payload = String(decoding:try JSONEncoder().encode(a),as:UTF8.self)
        XCTAssertFalse(payload.contains("编辑后"))
        XCTAssertFalse(payload.contains("靠岸"))
    }
    func testNotebookSeparateDAVSpace() async throws {
        let passage = try samplePassage()
        var notes = Notebook()
        try notes.save(passage)
        let mock = Mock(["","<multistatus xmlns='DAV:'/>",""])
        let peer = try await DAV(credentials,http:mock).sync(notes,device:UUID())
        XCTAssertEqual(peer,notes)
        let paths = mock.requests.compactMap { $0.url?.absoluteString }
        let directory = "https://files.example/dav/ShiyueNotes/"
        XCTAssertEqual(paths.count,3)
        XCTAssertEqual(Array(paths.prefix(2)),[directory,directory])
        XCTAssertTrue(paths.last?.hasPrefix(directory) == true,paths.description)
        XCTAssertEqual(try DAV(Account(address:"https://files.example/dav/",user:"u",secret:"p")).root.absoluteString,"https://files.example/dav/")
        let encoded = try XCTUnwrap(mock.requests.last?.httpBody)
        XCTAssertEqual(try JSONDecoder().decode(Notebook.self,from:encoded),notes)
        var shelf = Shelf()
        shelf.notebook = notes
        shelf.cloud.entries[passage.bookID,default:Reading()].toggle(passage.start)
        let data = String(decoding:try JSONEncoder().encode(shelf.cloud),as:UTF8.self)
        XCTAssertFalse(data.contains("靠岸"))
        XCTAssertFalse(data.contains("渡口"))
    }
    func testLegacyMigrationAndNewBackup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let old = try LibraryDB(at:dir.appendingPathComponent("old.sqlite"))
        let other = try LibraryDB(at:dir.appendingPathComponent("new.sqlite"))
        let imported = try BookImporter.parse(Data("小船🌊靠岸。\n灯火如星。".utf8),name:"渡口.txt")
        var legacy = Shelf()
        legacy.books = [imported.book]
        legacy.typography.setFonts(["@system","@ping"])
        legacy.cloud.entries[imported.book.id,default:Reading()].toggle(Place())
        legacy.seconds["2025-05-02"] = 450
        let bytes = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding:bytes,as:UTF8.self).contains("annotations"))
        let decoded = try JSONDecoder().decode(Shelf.self,from:bytes)
        XCTAssertTrue(decoded.notebook.items.isEmpty)
        try old.add(imported,to:legacy)
        let file = dir.appendingPathComponent("old.shiyue")
        try old.backup(to:file)
        var updated = try other.restore(from:file)
        XCTAssertEqual(updated.typography.orderedFonts,["@system","@ping"])
        XCTAssertEqual(updated.cloud,legacy.cloud)
        XCTAssertEqual(updated.seconds,legacy.seconds)
        let item = try samplePassage()
        try updated.notebook.save(item)
        updated.timeByBook[item.bookID] = 123
        updated.typography.mode = .spread
        try other.save(updated)
        let modern = dir.appendingPathComponent("modern.shiyue")
        try other.backup(to:modern)
        var restored = try old.restore(from:modern)
        XCTAssertEqual(restored.notebook,updated.notebook)
        XCTAssertEqual(restored.timeByBook[item.bookID],123)
        XCTAssertEqual(restored.typography.mode,.spread)
        restored.notebook.delete(item.id)
        try old.save(restored)
        XCTAssertTrue(try old.restore(from:modern).notebook.items.isEmpty)
    }
    func testReadingAcrossMidnight() throws {
        let today = Calendar.current.startOfDay(for:Date())
        var shelf = Shelf()
        let key = try samplePassage().bookID
        shelf.record(key,from:today.addingTimeInterval(-21),to:today.addingTimeInterval(12))
        XCTAssertEqual(shelf.seconds[Shelf.day(today.addingTimeInterval(-1))],21)
        XCTAssertEqual(shelf.seconds[Shelf.day(today)],12)
        XCTAssertEqual(shelf.streak(through:today),2)
        XCTAssertEqual(shelf.timeByBook[key],33)
        shelf.record(key,from:today,to:today.addingTimeInterval(7200))
        XCTAssertEqual(shelf.timeByBook[key],1833)
        try shelf.validate()
    }
    func testSpeechChunksReconstructOriginal() {
        let words = String(repeating:"文",count:179) + "👨‍👩‍👧‍👦行。下一段！\n尚有山河。"
        let body = words as NSString
        var cursor = 0, result = ""
        while cursor < body.length {
            let part = NarrationSlice.next(in:body,from:cursor)
            XCTAssertEqual(part.location,cursor)
            guard part.length > 0 else { XCTFail("朗读没有前进"); break }
            result += body.substring(with:part)
            cursor = NSMaxRange(part)
        }
        XCTAssertEqual(words,result)
    }
}
