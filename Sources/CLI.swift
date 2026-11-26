import Foundation

// jindu 命令行。改数据一律走 Store.mutate，不自己写文件。

struct Args {
    var positional: [String] = []
    var flags: Set<String> = []
    var opts: [String: String] = [:]
}

private let valueOpts: Set<String> = [
    "--status", "--progress", "--next", "--waiting", "--folder", "--by", "--title", "--note", "--due", "--reason",
]

func parseArgs(_ argv: [String]) throws -> Args {
    var a = Args()
    var i = 0
    while i < argv.count {
        let s = argv[i]
        if s == "--" {
            a.positional.append(contentsOf: argv[(i + 1)...])
            break
        }
        if s.hasPrefix("--") {
            if valueOpts.contains(s) {
                i += 1
                guard i < argv.count else { throw StoreError.usage("\(s) 后面缺值。") }
                a.opts[s] = argv[i]
            } else {
                a.flags.insert(s)
            }
        } else {
            a.positional.append(s)
        }
        i += 1
    }
    return a
}

func cliMain() {
    let argv = Array(CommandLine.arguments.dropFirst())
    do {
        let code = try run(argv)
        exit(code)
    } catch let e as StoreError {
        fputs(e.description + "\n", stderr)
        if case .ambiguous(let items) = e {
            fputs("请用 id 指定其中一条：\n", stderr)
            for it in items {
                fputs("  \(it.id)  \(statusLabel(it.status))  \(it.title)\n", stderr)
            }
        }
        exit(e.exitCode)
    } catch {
        fputs("出错：\(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

func run(_ argv: [String]) throws -> Int32 {
    if argv.isEmpty || argv[0] == "help" || argv[0] == "--help" || argv[0] == "-h" {
        print(usageText)
        return argv.isEmpty ? 1 : 0
    }
    let cmd = argv[0]
    let args = try parseArgs(Array(argv.dropFirst()))
    switch cmd {
    case "path":
        print(dataFilePath())
        return 0
    case "list":
        try cmdList(args)
    case "show":
        try cmdShow(args)
    case "add":
        try cmdAdd(args)
    case "update":
        try cmdUpdate(args)
    case "step":
        try cmdStep(args)
    case "done":
        try cmdDone(args)
    case "rm":
        try cmdRm(args)
    case "today":
        try cmdToday(args)
    case "week":
        try cmdWeek(args)
    default:
        throw StoreError.usage("不认识的命令「\(cmd)」。\n\(usageText)")
    }
    return 0
}

let usageText = """
用法：
  jindu list [--all] [--status 拍摄中] [--review]   列表（默认不含杀青）
  jindu show <条目>                       全部字段 + 最近 20 条历史
  jindu add "标题" [--status 筹备中] [--progress ..] [--next ..] [--waiting ..] [--folder 路径 | --here] [--by 名字]
  jindu update <条目> [--title ..] [--status ..] [--reason ..] [--reviewed] [--progress ..] [--next ..] [--waiting ..] [--clear-waiting] [--due 日期 | --clear-due] [--star | --unstar] [--folder 路径 | --here] [--note ..] [--by 名字]
  jindu step <条目> add "步骤" | done 序号 | undo 序号 | rm 序号
  jindu done <条目> [--note ..] [--by ..]
  jindu rm <条目> --yes
  jindu today                             今天先做（最多 3 条）和挑中的原因
  jindu week [--last]                     本周：杀青、新加、延期；--last 看上周
  jindu path                              打印数据文件路径
状态收片场词（拍摄中/筹备中/停机/杀青）、中文旧词（在做/想做/等你/暂停/做完/没做）、英文码（doing/todo/idea/waiting_me/paused/done）。
改成停机必须带 --reason，或条目里已有原因。
条目可以是 id、标题里的一段字（必须唯一），或 --here（按当前目录找 folder）。
"""

func optStatus(_ args: Args) throws -> String? {
    guard let raw = args.opts["--status"] else { return nil }
    guard let code = parseStatus(raw) else {
        throw StoreError.usage("不认识的状态「\(raw)」。可用：拍摄中/筹备中/停机/杀青，或 doing/todo/paused/done；旧写法在做/想做/等你/暂停/做完、idea/waiting_me 也会换算。")
    }
    return code
}

func actor(_ args: Args) -> String { args.opts["--by"] ?? defaultActor }

/// 没有位置参数时 --here 用来找条目；有位置参数时 --here 表示把 folder 设成当前目录。
func selector(args: Args) throws -> (query: String, here: Bool, setFolderHere: Bool) {
    if args.positional.isEmpty {
        if args.flags.contains("--here") {
            return ("", true, false)
        }
        throw StoreError.usage("缺少条目。可以给 id、标题片段，或 --here。")
    }
    return (args.positional[0], false, args.flags.contains("--here"))
}

func cmdList(_ args: Args) throws {
    let db = try readLatest()
    let status = try optStatus(args)
    let all = args.flags.contains("--all")
    let review = args.flags.contains("--review")
    var items = db.items
    if review {
        items = items.filter { $0.needsReview }
    }
    if let status {
        items = items.filter { $0.status == status }
    } else if !all && !review {
        items = items.filter { $0.status != "done" }
    }
    items.sort { compareItems($0, $1) }
    if items.isEmpty {
        print(review ? "（没有待立项）" : "（没有条目）")
        return
    }
    for it in items {
        let next = it.next.isEmpty ? "—" : it.next
        let wait = it.waitingFor.isEmpty ? "—" : it.waitingFor
        var line = "\(it.id)  \(statusLabel(it.status))  \(it.title)  下一步：\(next)  卡在：\(wait)  \(relativeTime(it.updatedAt))"
        if let due = it.due, !due.isEmpty { line += "  截止：\(due)" }
        if let badge = dueBadgeText(it) { line += "  \(badge)" }
        if it.needsReview { line += "  待立项" }
        if it.star { line += "  ★" }
        if it.status == "paused" && !it.pauseReason.isEmpty { line += "  为什么停机：\(it.pauseReason)" }
        print(line)
    }
}

func cmdShow(_ args: Args) throws {
    let db = try readLatest()
    let sel = try selector(args: args)
    let item = try resolveQuery(sel.query, here: sel.here, items: db.items, cwd: FileManager.default.currentDirectoryPath)
    print("id：\(item.id)")
    print("标题：\(item.title)")
    print("状态：\(statusLabel(item.status))（\(item.status)）")
    print("进度：\(item.progress.isEmpty ? "—" : item.progress)")
    print("下一步：\(item.next.isEmpty ? "—" : item.next)")
    print("卡在：\(item.waitingFor.isEmpty ? "—" : item.waitingFor)")
    print("文件夹：\(item.folder.isEmpty ? "—" : item.folder)")
    if item.steps.isEmpty {
        print("步骤：—")
    } else {
        print("步骤：")
        for (i, s) in item.steps.enumerated() {
            print("  \(i + 1). [\(s.done ? "x" : " ")] \(s.text)")
        }
    }
    print("创建：\(item.createdAt)  更新：\(item.updatedAt)  谁：\(item.updatedBy)")
    print("未读：\(item.unread ? "是" : "否")  完成时间：\(item.doneAt ?? "—")")
    let dueShown = item.due ?? "—"
    let badge = dueBadgeText(item).map { "（\($0)）" } ?? ""
    print("截止：\(dueShown)\(badge)  重点：\(item.star ? "是" : "否")")
    print("为什么停机：\(item.pauseReason.isEmpty ? "—" : item.pauseReason)")
    print("待立项：\(item.needsReview ? "是" : "否")")
    if !item.extra.isEmpty {
        let keys = item.extra.keys.sorted().joined(separator: "、")
        print("其他字段：\(keys)")
    }
    let hist = Array(item.history.suffix(20))
    print("历史（最近 \(hist.count) 条）：")
    if hist.isEmpty { print("  —") }
    for h in hist.reversed() {
        print("  \(h.at) · \(h.by) · \(h.text)")
    }
}

func cmdAdd(_ args: Args) throws {
    guard let title = args.positional.first, !title.trimmingCharacters(in: .whitespaces).isEmpty else {
        throw StoreError.usage("用法：jindu add \"标题\" [--status 筹备中] …")
    }
    let status = try optStatus(args) ?? "todo"
    var folder = args.opts["--folder"] ?? ""
    if args.flags.contains("--here") {
        folder = FileManager.default.currentDirectoryPath
    }
    let input = AddInput(
        title: title,
        status: status,
        progress: args.opts["--progress"] ?? "",
        next: args.opts["--next"] ?? "",
        waiting: args.opts["--waiting"] ?? "",
        folder: folder,
        by: actor(args),
        needsReview: actor(args) == youActor
    )
    let item = try mutate { db in
        addItem(&db, input: input)
    }
    print("已记下 \(item.id)  \(statusLabel(item.status))  \(item.title)")
}

func folderOpt(_ args: Args, setHere: Bool) -> (String?, Bool) {
    if let f = args.opts["--folder"] { return (f, false) }
    if setHere { return (FileManager.default.currentDirectoryPath, false) }
    return (nil, false)
}

func dueOpt(_ args: Args) throws -> (due: String?, clear: Bool) {
    if args.flags.contains("--clear-due") { return (nil, true) }
    guard let raw = args.opts["--due"] else { return (nil, false) }
    guard let day = parseDueInput(raw) else {
        throw StoreError.usage("认不出截止日期「\(raw)」。可用：2026-10-30、10-30、今天、明天、后天。")
    }
    return (day, false)
}

func starOpt(_ args: Args) throws -> Bool? {
    let on = args.flags.contains("--star")
    let off = args.flags.contains("--unstar")
    if on && off { throw StoreError.usage("--star 和 --unstar 不能一起用。") }
    if on { return true }
    if off { return false }
    return nil
}

func cmdUpdate(_ args: Args) throws {
    let sel = try selector(args: args)
    let status = try optStatus(args)
    let (folder, _) = folderOpt(args, setHere: sel.setFolderHere)
    let due = try dueOpt(args)
    let star = try starOpt(args)
    let input = UpdateInput(
        title: args.opts["--title"],
        status: status,
        progress: args.opts["--progress"],
        next: args.opts["--next"],
        waiting: args.flags.contains("--clear-waiting") ? nil : args.opts["--waiting"],
        clearWaiting: args.flags.contains("--clear-waiting"),
        folder: folder,
        due: due.due,
        clearDue: due.clear,
        star: star,
        reason: args.opts["--reason"],
        reviewed: args.flags.contains("--reviewed"),
        note: args.opts["--note"],
        by: actor(args)
    )
    let item = try mutate { db -> Item in
        let found = try resolveQuery(sel.query, here: sel.here, items: db.items, cwd: FileManager.default.currentDirectoryPath)
        guard let idx = findIndex(db, id: found.id) else { throw StoreError.notFound("找不到 \(found.id)。") }
        _ = try updateItem(&db.items[idx], input: input)
        return db.items[idx]
    }
    print("已改 \(item.id)  \(statusLabel(item.status))  \(item.title)")
}

func cmdStep(_ args: Args) throws {
    var pos = args.positional
    var here = args.flags.contains("--here")
    var query = ""
    if here && pos.first == "add" || here && pos.first == "done" || here && pos.first == "undo" || here && pos.first == "rm" {
        query = ""
    } else if !pos.isEmpty {
        query = pos.removeFirst()
        here = false
    } else if !here {
        throw StoreError.usage("用法：jindu step <条目> add \"步骤\" | done 序号 | undo 序号 | rm 序号")
    }
    guard !pos.isEmpty else { throw StoreError.usage("用法：jindu step <条目> add|done|undo|rm …") }
    let opName = pos.removeFirst()
    let op: StepOp
    switch opName {
    case "add":
        guard let text = pos.first, !text.isEmpty else { throw StoreError.usage("jindu step <条目> add \"步骤\"") }
        op = .add(text)
    case "done", "undo", "rm":
        guard let raw = pos.first, let n = Int(raw) else { throw StoreError.usage("序号要从 1 起，例如 done 1。") }
        if opName == "done" { op = .done(n) }
        else if opName == "undo" { op = .undo(n) }
        else { op = .rm(n) }
    default:
        throw StoreError.usage("步骤操作只能是 add、done、undo、rm。")
    }
    let by = actor(args)
    let note = args.opts["--note"]
    let item = try mutate { db -> Item in
        let found = try resolveQuery(query, here: here, items: db.items, cwd: FileManager.default.currentDirectoryPath)
        guard let idx = findIndex(db, id: found.id) else { throw StoreError.notFound("找不到 \(found.id)。") }
        try applyStep(&db.items[idx], op: op, by: by, note: note)
        return db.items[idx]
    }
    print("已改步骤 \(item.id)  \(item.title)  \(stepFraction(item) ?? "无步骤")")
}

func cmdDone(_ args: Args) throws {
    let sel = try selector(args: args)
    let item = try mutate { db -> Item in
        let found = try resolveQuery(sel.query, here: sel.here, items: db.items, cwd: FileManager.default.currentDirectoryPath)
        guard let idx = findIndex(db, id: found.id) else { throw StoreError.notFound("找不到 \(found.id)。") }
        let input = UpdateInput(status: "done", note: args.opts["--note"], by: actor(args))
        _ = try updateItem(&db.items[idx], input: input)
        return db.items[idx]
    }
    print("已杀青 \(item.id)  \(item.title)")
}

func cmdToday(_ args: Args) throws {
    if !args.positional.isEmpty || !args.flags.isEmpty || !args.opts.isEmpty {
        throw StoreError.usage("用法：jindu today")
    }
    let db = try readLatest()
    let picks = todayPicks(db.items)
    if picks.isEmpty {
        print("今天先做：没有")
        return
    }
    print("今天先做：")
    for pick in picks {
        print("\(pick.item.id)  \(pick.item.title)  \(pick.reason)")
    }
}

func printWeek(_ report: WeekReport, last: Bool) {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = shanghaiTimeZone()
    f.dateFormat = "yyyy-MM-dd"
    let start = f.string(from: report.start)
    let endDay = shanghaiCalendar().date(byAdding: .day, value: 6, to: report.start) ?? report.start
    let end = f.string(from: endDay)
    print(last ? "上周（\(start) 至 \(end)）" : "本周（\(start) 至 \(end)）")
    print("本周：杀青 \(report.done.count) · 新加 \(report.addedCount) · 延期 \(report.overdue.count)")
    print("杀青 \(report.done.count) 件")
    if report.done.isEmpty { print("  —") }
    for it in report.done { print("  \(it.id)  \(it.title)") }
    print("新加 \(report.addedCount) 件")
    print("延期 \(report.overdue.count) 件")
    if report.overdue.isEmpty { print("  —") }
    for it in report.overdue { print("  \(it.id)  \(it.title)") }
    print("拍摄中但本周没更新 \(report.staleDoing.count) 件")
    if report.staleDoing.isEmpty { print("  —") }
    for it in report.staleDoing { print("  \(it.id)  \(it.title)") }
}

func cmdWeek(_ args: Args) throws {
    if !args.positional.isEmpty || !args.opts.isEmpty {
        throw StoreError.usage("用法：jindu week [--last]")
    }
    let last = args.flags.contains("--last")
    if args.flags.contains(where: { $0 != "--last" }) {
        throw StoreError.usage("用法：jindu week [--last]")
    }
    let db = try readLatest()
    printWeek(weekReport(db.items, last: last), last: last)
}

func cmdRm(_ args: Args) throws {
    if !args.flags.contains("--yes") {
        throw StoreError.usage("删除要加 --yes。用法：jindu rm <条目> --yes")
    }
    let sel = try selector(args: args)
    let found: Item
    do {
        let db = try readLatest()
        found = try resolveQuery(sel.query, here: sel.here, items: db.items, cwd: FileManager.default.currentDirectoryPath)
    } catch {
        throw error
    }
    let removed = try mutate { db -> Item in
        guard let idx = findIndex(db, id: found.id) else { throw StoreError.notFound("找不到 \(found.id)。") }
        return db.items.remove(at: idx)
    }
    print("已删除 \(removed.id)  \(removed.title)")
}
