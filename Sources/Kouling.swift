import Foundation

struct KoulingSubChip: Equatable, Identifiable {
    let id: String
    let word: String
    let hint: String
}

struct KoulingEntry: Equatable, Identifiable {
    let id: String
    let word: String
    let aliases: [String]
    let exactOnly: Bool
    let shortSummary: String
    let detail: String
    let subChips: [KoulingSubChip]
    let galleryHTMLPath: String?
    let isStyleGrid: Bool

    /// 该词条提供的独立可点口令数
    var availableWordCount: Int {
        if isStyleGrid {
            return max(1, subChips.count)
        }
        return 1 + subChips.count
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        if word.lowercased().contains(q) { return true }
        if aliases.contains(where: { $0.lowercased().contains(q) }) { return true }
        if shortSummary.lowercased().contains(q) { return true }
        if detail.lowercased().contains(q) { return true }
        if subChips.contains(where: { $0.word.lowercased().contains(q) || $0.hint.lowercased().contains(q) }) {
            return true
        }
        return false
    }
}

struct KoulingGroup: Equatable, Identifiable {
    let id: String
    let title: String
    var entries: [KoulingEntry]

    var count: Int {
        entries.reduce(0) { $0 + $1.availableWordCount }
    }
}

struct KoulingSnapshot: Equatable {
    let isConfigured: Bool
    let pinned: [KoulingEntry]
    let groups: [KoulingGroup]
    let uninstalled: [KoulingEntry]
    let totalAvailableCount: Int
    let errorText: String?

    static let empty = KoulingSnapshot(
        isConfigured: false,
        pinned: [],
        groups: [],
        uninstalled: [],
        totalAvailableCount: 0,
        errorText: nil
    )
}

func koulingFilePath() -> String {
    if let env = ProcessInfo.processInfo.environment["JINDU_KOULING_FILE"], !env.isEmpty {
        return (env as NSString).expandingTildeInPath
    }
    return FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/jindu/kouling.md").path
}

func loadKoulingSnapshot(from path: String = koulingFilePath()) -> KoulingSnapshot {
    // 未配置口令表时静默隐藏该模块，不报红错，保持开箱简洁
    guard FileManager.default.fileExists(atPath: path) else {
        return .empty
    }
    let raw: String
    do {
        raw = try String(contentsOfFile: path, encoding: .utf8)
    } catch {
        return KoulingSnapshot(
            isConfigured: true,
            pinned: [],
            groups: [],
            uninstalled: [],
            totalAvailableCount: 0,
            errorText: "无法读取口令表：\(error.localizedDescription)"
        )
    }

    var currentSection: String? = nil
    var sawExplicitPinnedSection = false
    var pinnedEntries: [KoulingEntry] = []
    var groupOrder: [String] = []
    var groupMap: [String: [KoulingEntry]] = [:]
    var uninstalledEntries: [KoulingEntry] = []
    var allParsedCount = 0
    var rowIndex = 0

    for rawLine in raw.components(separatedBy: .newlines) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("## ") {
            let sec = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            if !sec.isEmpty {
                currentSection = sec
                if isPinnedSection(sec) {
                    sawExplicitPinnedSection = true
                }
            }
            continue
        }

        guard line.hasPrefix("|"), line.hasSuffix("|") else { continue }
        let inner = String(line.dropFirst().dropLast())
        let parts = inner.components(separatedBy: "|")
        guard parts.count >= 2 else { continue }

        let col1 = parts[0].trimmingCharacters(in: .whitespaces)
        let col2 = parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespaces)

        if col1.isEmpty || col1 == "请求" || col1 == "口令" || col1 == "触发词" { continue }
        if col1.allSatisfy({ $0 == "-" || $0 == ":" || $0 == " " }) { continue }

        let quotedWords = extractQuotedWords(from: col1)
        guard !quotedWords.isEmpty else { continue }
        allParsedCount += 1
        rowIndex += 1

        let hasWarn = col2.contains("⚠️")
        let isPartialAvailable = hasWarn && (col2.contains("照常能用") || col2.contains("均可用"))
        let isFullyUninstalled = hasWarn && !isPartialAvailable

        if isFullyUninstalled {
            let mainWord = quotedWords[0]
            let reason = extractUninstalledShortReason(col2)
            uninstalledEntries.append(
                KoulingEntry(
                    id: "uninst_\(rowIndex)_\(mainWord)",
                    word: mainWord,
                    aliases: Array(quotedWords.dropFirst()),
                    exactOnly: col2.contains("只认启动词"),
                    shortSummary: reason,
                    detail: cleanDetailText(col2, aliases: []),
                    subChips: [],
                    galleryHTMLPath: nil,
                    isStyleGrid: false
                )
            )
            continue
        }

        var usableWords = quotedWords
        if isPartialAvailable {
            let warnClause = extractWarnClause(col2)
            let filtered = quotedWords.filter { candidate in
                let prefix = String(candidate.prefix(2))
                return prefix.isEmpty || !warnClause.contains(prefix)
            }
            if !filtered.isEmpty {
                usableWords = filtered
            }
        }

        let galleryPath = extractFirstLocalHTMLPath(from: col2)
        let secName = currentSection ?? "启动词"
        let isStyle = secName.contains("画风")
            || secName.contains("图鉴")
            || (galleryPath != nil && usableWords.count >= 3)

        let mainWord = usableWords[0]
        let exactOnly = col2.contains("只认启动词")

        let subChips: [KoulingSubChip]
        let aliases: [String]

        if isStyle {
            subChips = usableWords.map { w in
                KoulingSubChip(id: "style_\(w)", word: w, hint: "")
            }
            aliases = []
        } else if isPartialAvailable && usableWords.count > 1 {
            subChips = usableWords.dropFirst().map { w in
                KoulingSubChip(id: "sub_\(w)", word: w, hint: "")
            }
            aliases = []
        } else {
            subChips = []
            aliases = Array(usableWords.dropFirst())
        }

        let summary = buildShortSummary(col2: col2)
        let detail = cleanDetailText(col2, aliases: aliases)

        let entry = KoulingEntry(
            id: "kl_\(rowIndex)_\(mainWord)",
            word: mainWord,
            aliases: aliases,
            exactOnly: exactOnly,
            shortSummary: summary,
            detail: detail,
            subChips: subChips,
            galleryHTMLPath: galleryPath,
            isStyleGrid: isStyle
        )

        if let sec = currentSection, isPinnedSection(sec) {
            pinnedEntries.append(entry)
        } else {
            if groupMap[secName] == nil {
                groupOrder.append(secName)
                groupMap[secName] = []
            }
            groupMap[secName]?.append(entry)
        }
    }

    if allParsedCount == 0 {
        return KoulingSnapshot(
            isConfigured: true,
            pinned: [],
            groups: [],
            uninstalled: [],
            totalAvailableCount: 0,
            errorText: "口令表格式有误或未读到有效词条"
        )
    }

    // 若原文件未写「常驻/常用/快捷」小标题，自动取首个分组的前 4 条作为常驻词
    if !sawExplicitPinnedSection && pinnedEntries.isEmpty, let firstSec = groupOrder.first, var firstList = groupMap[firstSec] {
        let takeCount = min(4, firstList.count)
        pinnedEntries = Array(firstList.prefix(takeCount))
        firstList.removeFirst(takeCount)
        if firstList.isEmpty {
            groupOrder.removeFirst()
            groupMap.removeValue(forKey: firstSec)
        } else {
            groupMap[firstSec] = firstList
        }
    }

    let groups: [KoulingGroup] = groupOrder.compactMap { title in
        guard let list = groupMap[title], !list.isEmpty else { return nil }
        return KoulingGroup(id: "grp_\(title)", title: title, entries: list)
    }

    let totalAvailable = pinnedEntries.reduce(0) { $0 + $1.availableWordCount }
        + groups.reduce(0) { $0 + $1.count }

    return KoulingSnapshot(
        isConfigured: true,
        pinned: pinnedEntries,
        groups: groups,
        uninstalled: uninstalledEntries,
        totalAvailableCount: totalAvailable,
        errorText: nil
    )
}

// MARK: - 解析辅助函数

private func isPinnedSection(_ sec: String) -> Bool {
    sec.contains("常驻") || sec.contains("调度") || sec.contains("快捷")
}

private func extractQuotedWords(from col1: String) -> [String] {
    var results: [String] = []
    let pattern = "[“\"「]([^”\"」]+)[”\"」]"
    if let regex = try? NSRegularExpression(pattern: pattern) {
        let ns = col1 as NSString
        for m in regex.matches(in: col1, range: NSRange(location: 0, length: ns.length)) {
            if m.numberOfRanges > 1 {
                let w = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !w.isEmpty && !results.contains(w) {
                    results.append(w)
                }
            }
        }
    }
    if !results.isEmpty { return results }
    // 兜底：无引号时按 / 或 ／ 切分
    return col1
        .replacingOccurrences(of: "／", with: "/")
        .components(separatedBy: "/")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

private func extractWarnClause(_ col2: String) -> String {
    guard let r = col2.range(of: "⚠️") else { return "" }
    let tail = String(col2[r.upperBound...])
    for sep in ["，", "。", "；"] {
        if let sr = tail.range(of: sep) {
            return String(tail[..<sr.lowerBound])
        }
    }
    return tail
}

private func extractUninstalledShortReason(_ col2: String) -> String {
    guard let r = col2.range(of: "⚠️") else { return "暂未安装" }
    let tail = String(col2[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " 。；"))
    if tail.isEmpty || tail == "没装" { return "本机暂未安装" }
    return tail.count > 18 ? String(tail.prefix(18)) + "…" : tail
}

private func extractFirstLocalHTMLPath(from text: String) -> String? {
    let pattern = "\\]\\(((?:/Users/|~/)[^)\\s#]+\\.html)\\)"
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let ns = text as NSString
    guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
          m.numberOfRanges > 1 else { return nil }
    return (ns.substring(with: m.range(at: 1)) as NSString).expandingTildeInPath
}

private func replaceMarkdownLinks(_ text: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\((?:[^()\\s]|\\([^()\\s]*\\))+\\)") else { return text }
    let ns = text as NSString
    return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "「$1」")
}

private func cleanDetailText(_ rawCol2: String, aliases: [String]) -> String {
    var s = replaceMarkdownLinks(rawCol2)
    // 清理过长的本地路径噪音，保留有辨识度的目录或文件名
    if let pathRegex = try? NSRegularExpression(pattern: "`?(?:/Users/[^`\\s，。；）)]+|~/[^`\\s，。；）)]+)`?") {
        let ns = s as NSString
        let matches = pathRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed()
        for m in matches {
            let full = ns.substring(with: m.range).trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            let last = (full as NSString).lastPathComponent
            let parent = ((full as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let cleanName: String
            if last == "CLAUDE.md" && !parent.isEmpty {
                cleanName = "\(parent)/CLAUDE.md"
            } else {
                cleanName = last.isEmpty ? full : last
            }
            s = (s as NSString).replacingCharacters(in: m.range, with: cleanName)
        }
    }
    s = s.replacingOccurrences(of: "**", with: "")
    s = s.replacingOccurrences(of: "`", with: "")
    if !aliases.isEmpty {
        return "同义可喊：\(aliases.joined(separator: " / "))\n" + s
    }
    return s
}

private func buildShortSummary(col2: String) -> String {
    var s = replaceMarkdownLinks(col2)
    s = s.replacingOccurrences(of: "**", with: "")
    s = s.replacingOccurrences(of: "`", with: "")
    // 去掉开头的「只认启动词……不启动。」防御句
    if let range = s.range(of: "不启动。") {
        s = String(s[range.upperBound...]).trimmingCharacters(in: .whitespaces)
    } else if s.hasPrefix("只认启动词。") {
        s = String(s.dropFirst("只认启动词。".count)).trimmingCharacters(in: .whitespaces)
    }
    // 去掉「进入「xxx」：」前缀
    if let colon = s.range(of: "："), s.distance(from: s.startIndex, to: colon.lowerBound) < 18, s.hasPrefix("进入") {
        s = String(s[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
    }
    for sep in ["。", "；", "，"] {
        if let sr = s.range(of: sep) {
            let head = String(s[..<sr.lowerBound]).trimmingCharacters(in: .whitespaces)
            if head.count >= 4 {
                s = head
                break
            }
        }
    }
    return s.count > 16 ? String(s.prefix(16)) + "…" : s
}
