import Foundation

enum ReadingMode: String, CaseIterable, Codable {
    case automatic = "自动", single = "单页", spread = "双页", scroll = "滚动"
    func columns(width: Double, height: Double, sidebar: Bool) -> Int {
        guard !sidebar, width >= 720 else { return 1 }
        if self == .spread { return 2 }
        return self == .automatic && width >= 900 && width > height ? 2 : 1
    }
    static func firstPage(_ index: Int, columns: Int) -> Int {
        max(0, index) / max(1, columns) * max(1, columns)
    }
}

enum Stroke: String, Codable, CaseIterable {
    case normal = "常规", medium = "适中", bold = "加粗"
}
enum TapStyle: String, Codable, CaseIterable {
    case edges = "左退右进", reverse = "左进右退", forward = "两侧前进", off = "仅显示菜单"
    func turn(fraction: Double, edge: Double) -> Int {
        guard self != .off, fraction < edge || fraction > 1 - edge else { return 0 }
        if self == .forward { return 1 }
        return (fraction < edge) == (self == .edges) ? -1 : 1
    }
}

enum Tint: String, Codable, CaseIterable {
    case yellow = "黄", mint = "绿", blue = "蓝", rose = "粉", lilac = "紫"
}
enum Marking: String, Codable, CaseIterable {
    case highlight = "高亮", line = "下划线", wave = "波浪线", plain = "仅摘抄"
}

// Offsets are UTF-16 positions in the chapter, never screen page numbers.
// Use the selected text to verify anchors before drawing a mark after cleanup changes.
struct Passage: Identifiable, Equatable, Codable {
    var id = UUID().uuidString
    var bookID: String
    var bookTitle: String
    var author: String
    var chapterTitle: String
    var start: Place
    var end: Place
    var quote: String
    var note = ""
    var tint: Tint = .yellow
    var marking: Marking = .highlight
    var created = Date()
    var stamp = Stamp.next(nil)

    init?(book: Book, chapter: Int, title: String, text: RenderText, range: NSRange) {
        let ns = text.body as NSString
        guard range.location >= 0, range.location < ns.length, range.length > 0,
              range.length <= ns.length - range.location, !text.spans.isEmpty else { return nil }
        let whole = ns.rangeOfComposedCharacterSequences(for: range)
        let value = ns.substring(with: whole)
        guard !value.trimmed.isEmpty else { return nil }
        bookID = book.id
        bookTitle = book.title
        author = book.author
        chapterTitle = String(title.prefix(512))
        start = text.place(chapter: chapter, at: whole.location)
        end = text.place(chapter: chapter, at: NSMaxRange(whole))
        quote = value
    }

    func range(in text: RenderText) -> NSRange? {
        guard !quote.isEmpty, let span = text.spans.first(where: { $0.line == start.line }) else { return nil }
        let body = text.body as NSString
        let length = quote.utf16.count
        let guess = NSRange(location:span.start + min(start.offset,span.length),length:length)
        if NSMaxRange(guess) <= body.length, body.substring(with:guess) == quote { return guess }
        // Only recover a unique match originating in the same source line.
        let region = NSRange(location:span.start,length:min(body.length - span.start,span.length + length))
        let first = body.range(of:quote, options:.literal,range:region)
        guard first.location != NSNotFound, first.location < span.start + span.length,
              first == body.range(of:quote,options:[.literal,.backwards],range:region) else { return nil }
        return first
    }

    func validate() throws {
        guard UUID(uuidString:id) != nil, bookID.utf8.count == 64, bookID.allSatisfy(\.isHexDigit),
              start.chapter == end.chapter, start < end,
              [start,end].allSatisfy({ (0..<50_000).contains($0.chapter) && (0...750_000).contains($0.line) && (0...500_000).contains($0.offset) }),
              !quote.trimmed.isEmpty, quote.utf16.count <= 500_000, note.utf16.count <= 20_000,
              [bookTitle,author,chapterTitle].allSatisfy({ $0.count <= 512 }),
              (0...32_503_680_000).contains(created.timeIntervalSince1970), stamp.isValid
        else { throw ReaderError("摘抄内容、长度或位置无效。") }
    }
    var attribution: String {
        "《\(bookTitle)》" + (author.isEmpty ? "" : " · " + author) + " · " + chapterTitle
    }
    var markdown: String {
        let content = quote.replacingOccurrences(of:"\n",with:"\n> ")
        return "## " + attribution + "\n\n> " + content + "\n\n" + (note.isEmpty ? "" : note + "\n\n") +
            created.formatted(date:.numeric,time:.omitted) + " · " + marking.rawValue + " · " + tint.rawValue + "\n"
    }
}

extension Stamp {
    var isValid: Bool { (0...32_503_680_000_000).contains(millis) && UUID(uuidString:unique) != nil }
}

protocol DAVSnapshot: Codable, Equatable {
    static var folder: String { get }
    func validate() throws
    mutating func merge(_ peer: Self)
}
extension CloudState: DAVSnapshot {
    static var folder: String { "ShiyueSync" }
}

struct Notebook: DAVSnapshot {
    static var folder: String { "ShiyueNotes" }
    var version = 1
    private(set) var items = [String:Passage]()
    // Deleted quotes are not retained or included in subsequent uploads.
    private(set) var removed = [String:Stamp]()

    mutating func save(_ item: Passage) throws {
        guard removed[item.id] == nil else { throw ReaderError("这条摘抄已被删除，请重新选择原文。") }
        var edited = item
        edited.stamp = .next(max(items[item.id]?.stamp ?? item.stamp, item.stamp))
        try edited.validate()
        items[edited.id] = edited
    }
    mutating func delete(_ id: String) {
        guard let item = items.removeValue(forKey:id) else { return }
        removed[id] = .next(item.stamp)
    }
    mutating func merge(_ peer: Self) {
        removed.merge(peer.removed,uniquingKeysWith:max)
        items.merge(peer.items) { $0.stamp < $1.stamp ? $1 : $0 }
        for id in removed.keys { items[id] = nil }
    }
    func validate() throws {
        guard version == 1, items.count + removed.count <= 100_000,
              removed.allSatisfy({ UUID(uuidString:$0.key) != nil && $0.value.isValid }) else {
            throw ReaderError("摘抄本版本或记录数不受支持。")
        }
        for (key,item) in items {
            guard item.id == key, removed[key] == nil else { throw ReaderError("摘抄编号冲突。") }
            try item.validate()
        }
    }
    func list(bookID: String? = nil, chapter: Int? = nil) -> [Passage] {
        items.values.filter { (bookID == nil || $0.bookID == bookID) && (chapter == nil || $0.start.chapter == chapter) }
            .sorted { $0.created > $1.created }
    }
}

extension Shelf {
    var notebook: Notebook {
        get { annotations ?? Notebook() }
        set { annotations = newValue }
    }
    var timeByBook: [String:Int] {
        get { bookSeconds ?? [:] }
        set { bookSeconds = newValue }
    }
    // Count foreground intervals once and split them at the local day boundary.
    mutating func record(_ book: String, from start: Date, to end: Date) {
        var cursor = start
        let limit = min(end,start.addingTimeInterval(1800))
        var counted = 0
        while cursor < limit {
            let edge = min(Calendar.current.dateInterval(of:.day,for:cursor)?.end ?? limit,limit)
            guard edge > cursor else { break }
            let n = Int(edge.timeIntervalSince(start)) - counted
            if n > 0 { seconds[Self.day(cursor),default:0] += n; counted += n }
            cursor = edge
        }
        if counted > 0 { timeByBook[book,default:0] += counted }
    }
    func streak(through today:Date) -> Int {
        var date = today
        if seconds[Self.day(date),default:0] == 0 {
            date = Calendar.current.date(byAdding:.day,value:-1,to:date) ?? date
        }
        var days = 0
        while seconds[Self.day(date),default:0] > 0, days < seconds.count {
            days += 1
            guard let before = Calendar.current.date(byAdding:.day,value:-1,to:date) else { break }
            date = before
        }
        return days
    }
}

enum NarrationSlice {
    static func next(in text:NSString, from index:Int) -> NSRange {
        let limit = min(180,text.length-index)
        let look = NSRange(location:index,length:limit)
        let stop = text.rangeOfCharacter(from:CharacterSet(charactersIn:"。！？!?\n；."),options:[],range:look)
        let end = stop.location == NSNotFound ? index+limit : NSMaxRange(stop)
        return text.rangeOfComposedCharacterSequences(for:NSRange(location:index,length:end-index))
    }
}
