import Foundation
import Darwin

// 窗口和命令共用的读写、加锁、改条目。规则只写在这里。

let schemaVersion = 1
let historyLimit = 100
let backupKeep = 30
let youActor = "你"
let defaultActor = "AI"

/// 窗口分组顺序。杀青不进窗口，命令 --all 仍会列出。
let statusOrder = ["doing", "todo", "paused", "done"]

let statusLabels: [String: String] = [
    "doing": "拍摄中",
    "todo": "筹备中",
    "paused": "停机",
    "done": "杀青",
]

/// 片场词、中文旧词、英文码、旧码都收。想做/idea → todo，等你/waiting_me → doing。
let statusAliases: [String: String] = [
    "doing": "doing", "在做": "doing", "拍摄中": "doing",
    "waiting_me": "doing", "等你": "doing",
    "todo": "todo", "idea": "todo", "想做": "todo", "筹备中": "todo", "没做": "todo",
    "paused": "paused", "暂停": "paused", "停机": "paused",
    "done": "done", "做完": "done", "杀青": "done",
]

enum StoreError: Error, CustomStringConvertible {
    case corrupt(String)
    case notFound(String)
    case ambiguous([Item])
    case usage(String)
    case io(String)

    var description: String {
        switch self {
        case .corrupt(let m): return m
        case .notFound(let m): return m
        case .ambiguous: return "匹配到多条"
        case .usage(let m): return m
        case .io(let m): return m
        }
    }

    var exitCode: Int32 {
        switch self {
        case .notFound, .ambiguous: return 2
        default: return 1
        }
    }
}

struct Step: Equatable {
    var text: String
    var done: Bool
    var extra: [String: JSONValue] = [:]
}

struct HistoryEntry: Equatable {
    var at: String
    var by: String
    var text: String
    var extra: [String: JSONValue] = [:]
}

struct Item: Equatable {
    var id: String
    var title: String
    var status: String
    var progress: String
    var next: String
    var waitingFor: String
    var folder: String
    var steps: [Step]
    var createdAt: String
    var updatedAt: String
    var updatedBy: String
    var unread: Bool
    var doneAt: String?
    var due: String?
    var star: Bool
    var pauseReason: String
    var needsReview: Bool
    var history: [HistoryEntry]
    var extra: [String: JSONValue] = [:]
}

struct Database {
    var schemaVersion: Int
    var items: [Item]
    var extra: [String: JSONValue]
}

enum JSONValue: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    var jsonObject: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let v): return v
        case .number(let v):
            if v.rounded() == v && v < 9_007_199_254_740_992 && v > -9_007_199_254_740_992 {
                return Int(v)
            }
            return v
        case .string(let v): return v
        case .array(let v): return v.map { $0.jsonObject }
        case .object(let v): return v.mapValues { $0.jsonObject }
        }
    }

    static func from(_ any: Any) -> JSONValue {
        if any is NSNull { return .null }
        if let v = any as? Bool { return .bool(v) }
        if let v = any as? Int { return .number(Double(v)) }
        if let v = any as? Double { return .number(v) }
        if let v = any as? NSNumber {
            if CFGetTypeID(v) == CFBooleanGetTypeID() { return .bool(v.boolValue) }
            return .number(v.doubleValue)
        }
        if let v = any as? String { return .string(v) }
        if let v = any as? [Any] { return .array(v.map { from($0) }) }
        if let v = any as? [String: Any] {
            var o: [String: JSONValue] = [:]
            for (k, val) in v { o[k] = from(val) }
            return .object(o)
        }
        return .string(String(describing: any))
    }
}

func dataFilePath() -> String {
    if let env = ProcessInfo.processInfo.environment["JINDU_FILE"], !env.isEmpty {
        return (env as NSString).expandingTildeInPath
    }
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return home + "/Library/Application Support/进度备忘录/进度.json"
}

func lockPath(for file: String) -> String { file + ".lock" }

func nowISO() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    f.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
    return f.string(from: Date())
}

func parseISO(_ s: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: s)
}

func todayStamp() -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
    f.dateFormat = "yyyyMMdd"
    return f.string(from: Date())
}

func statusLabel(_ code: String) -> String { statusLabels[code] ?? code }

func parseStatus(_ raw: String) -> String? {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return statusAliases[t]
}

/// 读入时把旧码换成新码。不认识的原样留下，避免误改以后的字段。
func canonicalStatus(_ raw: String) -> String {
    switch raw {
    case "idea": return "todo"
    case "waiting_me": return "doing"
    case "doing", "todo", "paused", "done": return raw
    default: return raw
    }
}

func emptyItem(title: String, status: String, by: String) -> Item {
    let t = nowISO()
    return Item(
        id: "",
        title: title,
        status: status,
        progress: "",
        next: "",
        waitingFor: "",
        folder: "",
        steps: [],
        createdAt: t,
        updatedAt: t,
        updatedBy: by,
        unread: by != youActor,
        doneAt: status == "done" ? t : nil,
        due: nil,
        star: false,
        pauseReason: "",
        needsReview: by == youActor,
        history: []
    )
}

private let knownKeys: Set<String> = [
    "id", "title", "status", "progress", "next", "waiting_for", "folder", "steps",
    "created_at", "updated_at", "updated_by", "unread", "done_at", "due", "star",
    "pause_reason", "needs_review", "history",
]

func itemFromObject(_ obj: [String: Any]) -> Item {
    var extra: [String: JSONValue] = [:]
    for (k, v) in obj where !knownKeys.contains(k) {
        extra[k] = JSONValue.from(v)
    }
    var steps: [Step] = []
    if let arr = obj["steps"] as? [Any] {
        for el in arr {
            guard let s = el as? [String: Any] else { continue }
            var se: [String: JSONValue] = [:]
            for (k, v) in s where k != "text" && k != "done" { se[k] = JSONValue.from(v) }
            steps.append(Step(
                text: s["text"] as? String ?? "",
                done: s["done"] as? Bool ?? false,
                extra: se
            ))
        }
    }
    var history: [HistoryEntry] = []
    if let arr = obj["history"] as? [Any] {
        for el in arr {
            guard let h = el as? [String: Any] else { continue }
            var he: [String: JSONValue] = [:]
            for (k, v) in h where k != "at" && k != "by" && k != "text" { he[k] = JSONValue.from(v) }
            history.append(HistoryEntry(
                at: h["at"] as? String ?? "",
                by: h["by"] as? String ?? "",
                text: h["text"] as? String ?? "",
                extra: he
            ))
        }
    }
    let doneRaw = obj["done_at"]
    let doneAt: String? = (doneRaw is NSNull || doneRaw == nil) ? nil : (doneRaw as? String)
    let dueRaw = obj["due"]
    let due: String? = {
        guard let s = dueRaw as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }()
    return Item(
        id: obj["id"] as? String ?? "",
        title: obj["title"] as? String ?? "",
        status: canonicalStatus(obj["status"] as? String ?? "todo"),
        progress: obj["progress"] as? String ?? "",
        next: obj["next"] as? String ?? "",
        waitingFor: obj["waiting_for"] as? String ?? "",
        folder: obj["folder"] as? String ?? "",
        steps: steps,
        createdAt: obj["created_at"] as? String ?? "",
        updatedAt: obj["updated_at"] as? String ?? "",
        updatedBy: obj["updated_by"] as? String ?? "",
        unread: obj["unread"] as? Bool ?? false,
        doneAt: doneAt,
        due: due,
        star: obj["star"] as? Bool ?? false,
        pauseReason: obj["pause_reason"] as? String ?? "",
        needsReview: obj["needs_review"] as? Bool ?? false,
        history: history,
        extra: extra
    )
}

func itemToObject(_ item: Item) -> [String: Any] {
    var o: [String: Any] = [:]
    for (k, v) in item.extra { o[k] = v.jsonObject }
    o["id"] = item.id
    o["title"] = item.title
    o["status"] = item.status
    o["progress"] = item.progress
    o["next"] = item.next
    o["waiting_for"] = item.waitingFor
    o["folder"] = item.folder
    o["steps"] = item.steps.map { s -> [String: Any] in
        var so: [String: Any] = [:]
        for (k, v) in s.extra { so[k] = v.jsonObject }
        so["text"] = s.text
        so["done"] = s.done
        return so
    }
    o["created_at"] = item.createdAt
    o["updated_at"] = item.updatedAt
    o["updated_by"] = item.updatedBy
    o["unread"] = item.unread
    o["done_at"] = item.doneAt ?? NSNull()
    o["due"] = item.due ?? NSNull()
    o["star"] = item.star
    o["pause_reason"] = item.pauseReason
    o["needs_review"] = item.needsReview
    o["history"] = item.history.map { h -> [String: Any] in
        var ho: [String: Any] = [:]
        for (k, v) in h.extra { ho[k] = v.jsonObject }
        ho["at"] = h.at
        ho["by"] = h.by
        ho["text"] = h.text
        return ho
    }
    return o
}

func loadDatabase(from data: Data) throws -> Database {
    let obj: Any
    do {
        obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    } catch {
        throw StoreError.corrupt("数据文件不是合法 JSON，已停止，没有写入。\(error.localizedDescription)")
    }
    guard let root = obj as? [String: Any] else {
        throw StoreError.corrupt("数据文件不是对象，已停止，没有写入。")
    }
    var extra: [String: JSONValue] = [:]
    for (k, v) in root where k != "schema_version" && k != "items" {
        extra[k] = JSONValue.from(v)
    }
    var items: [Item] = []
    if let arr = root["items"] as? [Any] {
        for el in arr {
            if let o = el as? [String: Any] { items.append(itemFromObject(o)) }
        }
    }
    let ver = (root["schema_version"] as? NSNumber)?.intValue ?? schemaVersion
    return Database(schemaVersion: ver, items: items, extra: extra)
}

func dumpDatabase(_ db: Database) throws -> Data {
    var root: [String: Any] = [:]
    for (k, v) in db.extra { root[k] = v.jsonObject }
    root["schema_version"] = db.schemaVersion
    root["items"] = db.items.map { itemToObject($0) }
    return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
}

private let idAlphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")

func newID(existing: Set<String>) -> String {
    for _ in 0..<200 {
        var s = ""
        for _ in 0..<4 {
            s.append(idAlphabet[Int.random(in: 0..<idAlphabet.count)])
        }
        if !existing.contains(s) { return s }
    }
    return String(UUID().uuidString.prefix(4)).lowercased()
}

func appendHistory(_ item: inout Item, by: String, text: String) {
    let entry = HistoryEntry(at: nowISO(), by: by, text: text)
    item.history.append(entry)
    if item.history.count > historyLimit {
        item.history.removeFirst(item.history.count - historyLimit)
    }
}

func touch(_ item: inout Item, by: String) {
    item.updatedAt = nowISO()
    item.updatedBy = by
    if by != youActor { item.unread = true }
}

func applyStatus(_ item: inout Item, status: String) {
    let prev = item.status
    item.status = status
    if status == "done" {
        if item.doneAt == nil || item.doneAt?.isEmpty == true { item.doneAt = nowISO() }
    } else if prev == "done" {
        item.doneAt = nil
    }
}

struct FieldChange {
    var label: String
    var detail: String
}

func changeSummary(_ changes: [FieldChange], note: String?) -> String {
    var parts = changes.map { c in
        c.detail.isEmpty ? c.label : "\(c.label) \(c.detail)"
    }
    if let note, !note.isEmpty { parts.append(note) }
    if parts.isEmpty { return note ?? "改动" }
    return parts.joined(separator: "；")
}

func normalizedPath(_ p: String) -> String {
    var s = (p as NSString).expandingTildeInPath
    s = (s as NSString).standardizingPath
    while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
    return s
}

func resolveQuery(_ query: String, here: Bool, items: [Item], cwd: String) throws -> Item {
    if here {
        let cwdN = normalizedPath(cwd)
        var best: Item?
        var bestLen = -1
        for it in items {
            if it.folder.isEmpty { continue }
            let f = normalizedPath(it.folder)
            let isMatch = cwdN == f || cwdN.hasPrefix(f + "/")
            if isMatch && f.count > bestLen {
                best = it
                bestLen = f.count
            }
        }
        if let best { return best }
        throw StoreError.notFound("当前目录 \(cwdN) 没有对应条目（folder 不是它或它的上级）。")
    }
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if q.isEmpty { throw StoreError.usage("缺少条目。用法：id、标题片段，或 --here。") }
    if let exact = items.first(where: { $0.id == q }) { return exact }
    let hits = items.filter { $0.title.localizedStandardContains(q) || $0.id.localizedStandardContains(q) }
    if hits.count == 1 { return hits[0] }
    if hits.isEmpty { throw StoreError.notFound("找不到「\(q)」。") }
    throw StoreError.ambiguous(hits)
}

func relativeTime(_ iso: String, now: Date = Date()) -> String {
    guard let d = parseISO(iso) else { return iso }
    let sec = now.timeIntervalSince(d)
    if sec < 60 { return "刚刚" }
    if sec < 3600 { return "\(Int(sec / 60)) 分钟前" }
    if sec < 86400 { return "\(Int(sec / 3600)) 小时前" }
    let days = Int(sec / 86400)
    return "\(days) 天前"
}

func staleDoing(_ item: Item, now: Date = Date()) -> Bool {
    guard item.status == "doing", let d = parseISO(item.updatedAt) else { return false }
    return now.timeIntervalSince(d) >= 7 * 86400
}

func within14Days(_ item: Item, now: Date = Date()) -> Bool {
    let raw = item.doneAt ?? item.updatedAt
    guard let d = parseISO(raw) else { return true }
    return now.timeIntervalSince(d) <= 14 * 86400
}

/// 杀青时间：done_at，没有就用 updated_at。
func doneStamp(_ item: Item) -> String {
    if let d = item.doneAt, !d.isEmpty { return d }
    return item.updatedAt
}

/// 窗口「杀青」组只列最近 7 天杀青的。
func doneRecently(_ item: Item, now: Date = Date()) -> Bool {
    guard item.status == "done", let d = parseISO(doneStamp(item)) else { return false }
    return now.timeIntervalSince(d) <= 7 * 86400
}

/// 杀青日期 MM-DD（北京时间）。
func doneShort(_ item: Item) -> String? {
    guard let d = parseISO(doneStamp(item)) else { return nil }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
    f.dateFormat = "MM-dd"
    return f.string(from: d)
}

func stepFraction(_ item: Item) -> String? {
    if item.steps.isEmpty { return nil }
    let done = item.steps.filter { $0.done }.count
    return "\(done)/\(item.steps.count)"
}

// MARK: - 截止日期、今日重点、本周（窗口和命令共用）

func shanghaiTimeZone() -> TimeZone { TimeZone(secondsFromGMT: 8 * 3600)! }

func shanghaiCalendar() -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = shanghaiTimeZone()
    cal.locale = Locale(identifier: "en_US_POSIX")
    cal.firstWeekday = 2
    return cal
}

func dayString(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = shanghaiTimeZone()
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: date)
}

func shortMonthDay(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = shanghaiTimeZone()
    f.dateFormat = "MM-dd"
    return f.string(from: date)
}

/// 合法的公历日，溢出（如 2 月 31 日）返回 nil。
func validDay(year: Int, month: Int, day: Int) -> String? {
    let cal = shanghaiCalendar()
    var comps = DateComponents()
    comps.calendar = cal
    comps.timeZone = shanghaiTimeZone()
    comps.year = year
    comps.month = month
    comps.day = day
    guard let date = cal.date(from: comps) else { return nil }
    if cal.component(.year, from: date) != year { return nil }
    if cal.component(.month, from: date) != month { return nil }
    if cal.component(.day, from: date) != day { return nil }
    return String(format: "%04d-%02d-%02d", year, month, day)
}

/// 收 YYYY-MM-DD、MM-DD、今天、明天、后天。认不出返回 nil。
func parseDueInput(_ raw: String, now: Date = Date()) -> String? {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let cal = shanghaiCalendar()
    let today = cal.startOfDay(for: now)
    if t == "今天" { return dayString(today) }
    if t == "明天", let d = cal.date(byAdding: .day, value: 1, to: today) { return dayString(d) }
    if t == "后天", let d = cal.date(byAdding: .day, value: 2, to: today) { return dayString(d) }
    let bits = t.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
    if bits.count == 3 {
        guard let y = Int(bits[0]), let m = Int(bits[1]), let d = Int(bits[2]), bits[0].count == 4 else { return nil }
        return validDay(year: y, month: m, day: d)
    }
    if bits.count == 2 {
        guard let m = Int(bits[0]), let d = Int(bits[1]) else { return nil }
        return validDay(year: cal.component(.year, from: now), month: m, day: d)
    }
    return nil
}

enum DueKind: Equatable {
    case none
    case overdue(Int)
    case today
    case tomorrow
    case dayAfter
    case later(String)
}

/// 没杀青且日期早于今天（+08:00）算延期。杀青的不标。
func dueKind(due: String?, status: String, now: Date = Date()) -> DueKind {
    guard status != "done", let due, !due.isEmpty else { return .none }
    let parts = due.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, let dayText = validDay(year: parts[0], month: parts[1], day: parts[2]) else { return .none }
    let cal = shanghaiCalendar()
    let today = cal.startOfDay(for: now)
    var comps = DateComponents()
    comps.year = parts[0]
    comps.month = parts[1]
    comps.day = parts[2]
    guard let dueDate = cal.date(from: comps) else { return .none }
    let dueDay = cal.startOfDay(for: dueDate)
    let delta = cal.dateComponents([.day], from: dueDay, to: today).day ?? 0
    if delta > 0 { return .overdue(delta) }
    if delta == 0 { return .today }
    if delta == -1 { return .tomorrow }
    if delta == -2 { return .dayAfter }
    return .later(shortMonthDay(dueDay) == "" ? dayText : shortMonthDay(dueDay))
}

func dueBadgeText(_ item: Item, now: Date = Date()) -> String? {
    switch dueKind(due: item.due, status: item.status, now: now) {
    case .none: return nil
    case .overdue(let n): return "延期 \(n) 天"
    case .today: return "今天到期"
    case .tomorrow: return "明天到期"
    case .dayAfter: return "后天到期"
    case .later(let s): return s
    }
}

/// 窗口一行最多一个小标签：延期 N 天 > 今天到期 > 待立项。
func rowTag(_ item: Item, now: Date = Date()) -> (text: String, kind: String)? {
    switch dueKind(due: item.due, status: item.status, now: now) {
    case .overdue(let n): return ("延期 \(n) 天", "late")
    case .today: return ("今天到期", "today")
    default:
        if item.needsReview { return ("待立项", "review") }
        return nil
    }
}

func stepPercent(_ item: Item) -> Int? {
    if item.steps.isEmpty { return nil }
    let done = item.steps.filter { $0.done }.count
    return Int((Double(done) / Double(item.steps.count) * 100).rounded())
}

func dueShort(_ item: Item) -> String? {
    guard let due = item.due, !due.isEmpty else { return nil }
    let parts = due.split(separator: "-")
    if parts.count == 3 { return "\(parts[1])-\(parts[2])" }
    return due
}

func isOverdue(_ item: Item, now: Date = Date()) -> Bool {
    if case .overdue = dueKind(due: item.due, status: item.status, now: now) { return true }
    return false
}

func overdueDays(_ item: Item, now: Date = Date()) -> Int {
    if case .overdue(let n) = dueKind(due: item.due, status: item.status, now: now) { return n }
    return 0
}

/// 组内顺序：延期天数多的在前 → 今天到期 → 其余有截止日的从近到远 → 没截止日的按更新时间，新的在前。
func compareItems(_ a: Item, _ b: Item, now: Date = Date()) -> Bool {
    func bucket(_ item: Item) -> Int {
        switch dueKind(due: item.due, status: item.status, now: now) {
        case .overdue: return 0
        case .today: return 1
        case .tomorrow, .dayAfter, .later: return 2
        case .none: return 3
        }
    }
    let ba = bucket(a)
    let bb = bucket(b)
    if ba != bb { return ba < bb }
    if ba == 0 {
        let da = overdueDays(a, now: now)
        let db = overdueDays(b, now: now)
        if da != db { return da > db }
    }
    if ba == 2 {
        let da = a.due ?? ""
        let db = b.due ?? ""
        if da != db { return da < db }
    }
    if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
    return a.id < b.id
}

struct TodayPick: Equatable {
    var item: Item
    var reason: String
}

/// 命令 today 仍给 AI 用。窗口不显示。从拍摄中、筹备中里最多挑 3 条。
/// 顺序：延期 → 今天到期 → 标了重点 → 明天到期。同一档按更新时间，新的在前。
func todayPicks(_ items: [Item], now: Date = Date(), limit: Int = 3) -> [TodayPick] {
    struct Cand {
        var item: Item
        var tier: Int
        var reason: String
    }
    var cands: [Cand] = []
    for item in items {
        guard item.status == "todo" || item.status == "doing" else { continue }
        let kind = dueKind(due: item.due, status: item.status, now: now)
        let tier: Int
        let reason: String
        switch kind {
        case .overdue(let n):
            tier = 0
            reason = "延期 \(n) 天"
        case .today:
            tier = 1
            reason = "今天到期"
        default:
            if item.star {
                tier = 2
                reason = "★"
            } else if case .tomorrow = kind {
                tier = 3
                reason = "明天到期"
            } else {
                continue
            }
        }
        cands.append(Cand(item: item, tier: tier, reason: reason))
    }
    cands.sort { a, b in
        if a.tier != b.tier { return a.tier < b.tier }
        if a.item.updatedAt != b.item.updatedAt { return a.item.updatedAt > b.item.updatedAt }
        return a.item.id < b.item.id
    }
    return cands.prefix(limit).map { TodayPick(item: $0.item, reason: $0.reason) }
}

struct WeekReport {
    var start: Date
    var end: Date
    var done: [Item]
    var addedCount: Int
    var overdue: [Item]
    var staleDoing: [Item]
}

func weekStart(now: Date = Date(), last: Bool = false) -> Date {
    let cal = shanghaiCalendar()
    let today = cal.startOfDay(for: now)
    let weekday = cal.component(.weekday, from: today)
    let fromMonday = (weekday + 5) % 7
    let monday = cal.date(byAdding: .day, value: -fromMonday, to: today) ?? today
    if last { return cal.date(byAdding: .day, value: -7, to: monday) ?? monday }
    return monday
}

func dateInHalfOpenRange(_ iso: String?, start: Date, end: Date) -> Bool {
    guard let iso, let date = parseISO(iso) else { return false }
    return date >= start && date < end
}

/// 本周或上周。周一 00:00（+08:00）起，到下周一前。延期按「现在」，不随 --last 改。
func weekReport(_ items: [Item], now: Date = Date(), last: Bool = false) -> WeekReport {
    let cal = shanghaiCalendar()
    let start = weekStart(now: now, last: last)
    let end = cal.date(byAdding: .day, value: 7, to: start) ?? start
    let done = items
        .filter { $0.status == "done" && dateInHalfOpenRange($0.doneAt, start: start, end: end) }
        .sorted { ($0.doneAt ?? "") > ($1.doneAt ?? "") }
    let addedCount = items.filter { dateInHalfOpenRange($0.createdAt, start: start, end: end) }.count
    let overdue = items.filter { isOverdue($0, now: now) }.sorted { compareItems($0, $1, now: now) }
    let stale = items.filter { item in
        guard item.status == "doing" else { return false }
        guard let updated = parseISO(item.updatedAt) else { return true }
        return updated < start
    }.sorted { a, b in
        if a.updatedAt != b.updatedAt { return a.updatedAt < b.updatedAt }
        return a.id < b.id
    }
    return WeekReport(start: start, end: end, done: done, addedCount: addedCount, overdue: overdue, staleDoing: stale)
}

// MARK: - 加锁读写

final class FileLock {
    let fd: Int32
    init(path: String) throws {
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        fd = open(path, O_CREAT | O_RDWR, 0o644)
        if fd < 0 { throw StoreError.io("打不开锁文件 \(path)：\(String(cString: strerror(errno)))") }
        if flock(fd, LOCK_EX) != 0 {
            close(fd)
            throw StoreError.io("加锁失败：\(String(cString: strerror(errno)))")
        }
    }
    func unlock() {
        flock(fd, LOCK_UN)
        close(fd)
    }
}

func readDatabaseFile(_ path: String) throws -> Database {
    let fm = FileManager.default
    if !fm.fileExists(atPath: path) {
        return Database(schemaVersion: schemaVersion, items: [], extra: [:])
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    if data.isEmpty {
        return Database(schemaVersion: schemaVersion, items: [], extra: [:])
    }
    return try loadDatabase(from: data)
}

func backupIfNeeded(file: String) throws {
    let fm = FileManager.default
    guard fm.fileExists(atPath: file) else { return }
    let dir = (file as NSString).deletingLastPathComponent
    let bakDir = dir + "/备份"
    try fm.createDirectory(atPath: bakDir, withIntermediateDirectories: true)
    let dest = bakDir + "/进度-\(todayStamp()).json"
    if !fm.fileExists(atPath: dest) {
        try fm.copyItem(atPath: file, toPath: dest)
    }
    let names = (try? fm.contentsOfDirectory(atPath: bakDir)) ?? []
    let dated = names.filter { $0.hasPrefix("进度-") && $0.hasSuffix(".json") }.sorted()
    if dated.count > backupKeep {
        for name in dated.prefix(dated.count - backupKeep) {
            try? fm.removeItem(atPath: bakDir + "/" + name)
        }
    }
}

func atomicWrite(_ data: Data, to path: String) throws {
    let dir = (path as NSString).deletingLastPathComponent
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let tmp = path + ".tmp.\(getpid()).\(UInt32.random(in: 0...UInt32.max))"
    let url = URL(fileURLWithPath: tmp)
    try data.write(to: url, options: .atomic)
    let dest = URL(fileURLWithPath: path)
    if FileManager.default.fileExists(atPath: path) {
        _ = try FileManager.default.replaceItemAt(dest, withItemAt: url)
    } else {
        try FileManager.default.moveItem(at: url, to: dest)
    }
}

/// 加锁 → 读最新 → 改 → 备份 → 原子写 → 解锁。闭包抛错则不写。
@discardableResult
func mutate<T>(_ path: String = dataFilePath(), _ body: (inout Database) throws -> T) throws -> T {
    let lock = try FileLock(path: lockPath(for: path))
    defer { lock.unlock() }
    var db = try readDatabaseFile(path)
    let result = try body(&db)
    let data = try dumpDatabase(db)
    if FileManager.default.fileExists(atPath: path) {
        let old = try Data(contentsOf: URL(fileURLWithPath: path))
        if old == data { return result }
    }
    try backupIfNeeded(file: path)
    try atomicWrite(data, to: path)
    return result
}

func readLatest(_ path: String = dataFilePath()) throws -> Database {
    let lock = try FileLock(path: lockPath(for: path))
    defer { lock.unlock() }
    return try readDatabaseFile(path)
}

// MARK: - 业务改动（窗口和命令都走这些）

struct AddInput {
    var title: String
    var status: String = "todo"
    var progress: String = ""
    var next: String = ""
    var waiting: String = ""
    var folder: String = ""
    var by: String = defaultActor
    var needsReview: Bool? = nil
}

func addItem(_ db: inout Database, input: AddInput) -> Item {
    var item = emptyItem(title: input.title, status: input.status, by: input.by)
    item.id = newID(existing: Set(db.items.map { $0.id }))
    item.progress = input.progress
    item.next = input.next
    item.waitingFor = input.waiting
    item.folder = input.folder.isEmpty ? "" : normalizedPath(input.folder)
    if let review = input.needsReview { item.needsReview = review }
    var changes: [FieldChange] = [FieldChange(label: "新建", detail: statusLabel(item.status))]
    if !item.progress.isEmpty { changes.append(FieldChange(label: "进度", detail: item.progress)) }
    if !item.next.isEmpty { changes.append(FieldChange(label: "下一步", detail: item.next)) }
    if !item.waitingFor.isEmpty { changes.append(FieldChange(label: "卡在", detail: item.waitingFor)) }
    if !item.folder.isEmpty { changes.append(FieldChange(label: "文件夹", detail: item.folder)) }
    appendHistory(&item, by: input.by, text: changeSummary(changes, note: nil))
    db.items.append(item)
    return item
}

struct UpdateInput {
    var title: String?
    var status: String?
    var progress: String?
    var next: String?
    var waiting: String?
    var clearWaiting: Bool = false
    var folder: String?
    var clearFolder: Bool = false
    var due: String?
    var clearDue: Bool = false
    var star: Bool?
    var reason: String?
    var reviewed: Bool = false
    var note: String?
    var by: String = defaultActor
}

func updateItem(_ item: inout Item, input: UpdateInput) throws -> [FieldChange] {
    var changes: [FieldChange] = []
    if let t = input.title, t != item.title {
        changes.append(FieldChange(label: "标题", detail: "\(item.title)→\(t)"))
        item.title = t
    }
    var nextStatus = item.status
    if let st = input.status {
        nextStatus = st
    }
    let leavingPause = item.status == "paused" && nextStatus != "paused"
    let enteringPause = nextStatus == "paused" && item.status != "paused"
    if enteringPause {
        let given = input.reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if given.isEmpty && item.pauseReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw StoreError.usage("改成停机必须带原因：--reason \"…\"。没有原因，没有改。")
        }
    }
    if nextStatus != item.status {
        changes.append(FieldChange(label: "状态", detail: "\(statusLabel(item.status))→\(statusLabel(nextStatus))"))
        applyStatus(&item, status: nextStatus)
    }
    if leavingPause && !item.pauseReason.isEmpty {
        changes.append(FieldChange(label: "为什么停机", detail: "记入历史并清空（\(item.pauseReason)）"))
        item.pauseReason = ""
    }
    if let reason = input.reason {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != item.pauseReason {
            changes.append(FieldChange(label: "为什么停机", detail: trimmed.isEmpty ? "已清空" : trimmed))
            item.pauseReason = trimmed
        }
    }
    if let p = input.progress, p != item.progress {
        changes.append(FieldChange(label: "进度", detail: p))
        item.progress = p
    }
    if let n = input.next, n != item.next {
        changes.append(FieldChange(label: "下一步", detail: n))
        item.next = n
    }
    if input.clearWaiting {
        if !item.waitingFor.isEmpty {
            changes.append(FieldChange(label: "卡在", detail: "已清空"))
            item.waitingFor = ""
        }
    } else if let w = input.waiting, w != item.waitingFor {
        changes.append(FieldChange(label: "卡在", detail: w))
        item.waitingFor = w
    }
    if input.clearFolder {
        if !item.folder.isEmpty {
            changes.append(FieldChange(label: "文件夹", detail: "已清空"))
            item.folder = ""
        }
    } else if let f = input.folder {
        let nf = f.isEmpty ? "" : normalizedPath(f)
        if nf != item.folder {
            changes.append(FieldChange(label: "文件夹", detail: nf))
            item.folder = nf
        }
    }
    if input.clearDue {
        if item.due != nil {
            changes.append(FieldChange(label: "截止日期", detail: "已清空"))
            item.due = nil
        }
    } else if let due = input.due, due != item.due {
        changes.append(FieldChange(label: "截止日期", detail: due))
        item.due = due
    }
    if let star = input.star, star != item.star {
        changes.append(FieldChange(label: star ? "标重点" : "取消重点", detail: ""))
        item.star = star
    }
    if input.reviewed && item.needsReview {
        changes.append(FieldChange(label: "待立项", detail: "已看过"))
        item.needsReview = false
    }
    let changed = !changes.isEmpty || (input.note != nil && !(input.note ?? "").isEmpty)
    if changed {
        touch(&item, by: input.by)
        if input.by != youActor { item.needsReview = false }
        appendHistory(&item, by: input.by, text: changeSummary(changes, note: input.note))
    }
    return changes
}

enum StepOp {
    case add(String)
    case done(Int)
    case undo(Int)
    case rm(Int)
}

func applyStep(_ item: inout Item, op: StepOp, by: String, note: String?) throws {
    var changes: [FieldChange] = []
    switch op {
    case .add(let text):
        item.steps.append(Step(text: text, done: false))
        changes.append(FieldChange(label: "步骤", detail: "加「\(text)」"))
    case .done(let n), .undo(let n), .rm(let n):
        guard n >= 1 && n <= item.steps.count else {
            throw StoreError.usage("步骤序号 \(n) 超出范围（1…\(item.steps.count)）。")
        }
        switch op {
        case .done:
            item.steps[n - 1].done = true
            changes.append(FieldChange(label: "步骤", detail: "完成第 \(n) 步「\(item.steps[n - 1].text)」"))
        case .undo:
            item.steps[n - 1].done = false
            changes.append(FieldChange(label: "步骤", detail: "撤销第 \(n) 步「\(item.steps[n - 1].text)」"))
        case .rm:
            let text = item.steps[n - 1].text
            item.steps.remove(at: n - 1)
            changes.append(FieldChange(label: "步骤", detail: "删第 \(n) 步「\(text)」"))
        default:
            break
        }
    }
    touch(&item, by: by)
    if by != youActor { item.needsReview = false }
    appendHistory(&item, by: by, text: changeSummary(changes, note: note))
}

func findIndex(_ db: Database, id: String) -> Int? {
    db.items.firstIndex { $0.id == id }
}
