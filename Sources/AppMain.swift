import AppKit
import SwiftUI
import Foundation

// 悬浮窗。每次保存都走 Store.mutate：加锁、读最新、只改那一条。

let prefsSuite = "com.jindu.memo"
let launchAgentLabel = "com.jindu.memo"
let panelWidth: CGFloat = 320
let collapsedHeightSingle: CGFloat = 44
let collapsedHeightDual: CGFloat = 74

private let appDelegate = AppDelegate()

func appMain() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = appDelegate
    app.run()
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var panel: PanelWindow!
    var model: BoardModel!
    var statusItem: NSStatusItem!
    var watcher: FileWatcher?
    var koulingWatcher: FileWatcher?

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyForcedAppearance()
        model = BoardModel()
        panel = PanelWindow(model: model)
        panel.delegate = self
        buildStatusItem()
        model.onChange = { [weak self] in self?.refreshStatusTitle() }
        model.reload(keepEditing: false)
        model.reloadKouling(resize: false)
        applyMode(model.pinOnTop)
        panel.setCollapsed(model.collapsed, animate: false)
        panel.applyShotFrameIfNeeded()
        panel.orderFrontRegardless()
        startWatching()
        refreshStatusTitle()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// 已经开着时再双击 app（或 open -a），把窗口叫出来。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.orderFrontRegardless()
        refreshStatusTitle()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        model.persistFrame(panel.frame)
    }

    // 挪动就存位置：关机、注销时 app 被直接结束，也不丢。
    func windowDidMove(_ notification: Notification) {
        model.persistFrame(panel.frame)
    }

    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            // 菜单栏雏菊图标（Resources/menubar.png，彩色不当模板）；找不到就用系统清单图标
            if let daisy = Bundle.main.image(forResource: "menubar") {
                daisy.size = NSSize(width: 18, height: 18)
                daisy.isTemplate = false
                daisy.accessibilityDescription = "进度备忘录"
                button.image = daisy
            } else {
                let image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "进度备忘录")
                image?.isTemplate = true
                button.image = image
            }
            button.title = ""
        }
        statusItem.menu = makeStatusMenu()
    }

    func refreshStatusTitle() {
        statusItem.button?.title = ""
        statusItem.menu = makeStatusMenu()
    }

    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        if !model.kouling.pinned.isEmpty {
            for entry in model.kouling.pinned {
                let item = NSMenuItem(title: "复制「\(entry.word)」", action: #selector(copyMenuWord(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.word
                menu.addItem(item)
            }
        }
        if !model.kouling.groups.isEmpty {
            let subRoot = NSMenuItem(title: "全部启动词（\(model.kouling.totalAvailableCount)）", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (gIdx, grp) in model.kouling.groups.enumerated() {
                if gIdx > 0 { sub.addItem(.separator()) }
                let head = NSMenuItem(title: grp.title, action: nil, keyEquivalent: "")
                head.isEnabled = false
                sub.addItem(head)
                for entry in grp.entries {
                    if entry.isStyleGrid {
                        for chip in entry.subChips {
                            let label = chip.hint.isEmpty ? "复制「\(chip.word)」" : "复制「\(chip.word)」 · \(chip.hint)"
                            let mi = NSMenuItem(title: label, action: #selector(copyMenuWord(_:)), keyEquivalent: "")
                            mi.target = self
                            mi.representedObject = chip.word
                            sub.addItem(mi)
                        }
                        if let gPath = entry.galleryHTMLPath {
                            let gi = NSMenuItem(title: "打开画风挑选图鉴 ↗", action: #selector(openMenuHTML(_:)), keyEquivalent: "")
                            gi.target = self
                            gi.representedObject = gPath
                            sub.addItem(gi)
                        }
                    } else {
                        let label = entry.shortSummary.isEmpty ? "复制「\(entry.word)」" : "复制「\(entry.word)」 · \(entry.shortSummary)"
                        let mi = NSMenuItem(title: label, action: #selector(copyMenuWord(_:)), keyEquivalent: "")
                        mi.target = self
                        mi.representedObject = entry.word
                        sub.addItem(mi)
                        for chip in entry.subChips {
                            let si = NSMenuItem(title: "复制「\(chip.word)」", action: #selector(copyMenuWord(_:)), keyEquivalent: "")
                            si.target = self
                            si.representedObject = chip.word
                            sub.addItem(si)
                        }
                    }
                }
            }
            subRoot.submenu = sub
            menu.addItem(subRoot)
        }
        if !model.kouling.pinned.isEmpty || !model.kouling.groups.isEmpty {
            menu.addItem(.separator())
        }
        let show = NSMenuItem(title: panel.isVisible ? "隐藏窗口" : "显示窗口", action: #selector(toggleWindow), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        let mode = NSMenuItem(title: model.pinOnTop ? "改成贴在桌面" : "改成一直在最上面", action: #selector(toggleMode), keyEquivalent: "")
        mode.target = self
        menu.addItem(mode)
        let boot = NSMenuItem(title: "开机自动打开", action: #selector(toggleLaunchAgent), keyEquivalent: "")
        boot.target = self
        boot.state = launchAgentInstalled() ? .on : .off
        menu.addItem(boot)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    @objc func copyMenuWord(_ sender: NSMenuItem) {
        if let word = sender.representedObject as? String {
            model.copyKouling(word)
        }
    }

    @objc func openMenuHTML(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String {
            model.openLocalHTML(path)
        }
    }

    @objc func toggleWindow() {
        if panel.isVisible {
            model.persistFrame(panel.frame)
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
        refreshStatusTitle()
    }

    @objc func toggleMode() {
        model.pinOnTop.toggle()
        model.savePrefs()
        applyMode(model.pinOnTop)
        refreshStatusTitle()
    }

    func applyMode(_ pin: Bool) {
        panel.setPinned(pin)
    }

    @objc func toggleLaunchAgent() {
        do {
            if launchAgentInstalled() {
                try uninstallLaunchAgent()
            } else {
                try installLaunchAgent()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "开机自动打开没改成"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        refreshStatusTitle()
    }

    @objc func quit() {
        model.persistFrame(panel.frame)
        NSApp.terminate(nil)
    }

    func applyForcedAppearance() {
        switch ProcessInfo.processInfo.environment["JINDU_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
    }

    func startWatching() {
        watcher = FileWatcher(path: dataFilePath(), createDir: true) { [weak self] in
            DispatchQueue.main.async { self?.model.reload(keepEditing: true) }
        }
        koulingWatcher = FileWatcher(path: koulingFilePath(), createDir: false) { [weak self] in
            DispatchQueue.main.async {
                self?.model.reloadKouling(resize: true)
                self?.refreshStatusTitle()
            }
        }
    }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class PanelWindow: NSPanel {
    let host: FirstMouseHostingView<BoardView>
    let model: BoardModel

    init(model: BoardModel) {
        self.model = model
        host = FirstMouseHostingView(rootView: BoardView(model: model))
        let frame = model.savedFrame() ?? PanelWindow.defaultFrame()
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        hidesOnDeactivate = false
        // 拖动由顶栏和收起后的小条（DragHandleView）自己处理。
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        contentView = host
        minSize = NSSize(width: 280, height: 44)
        setContentSize(NSSize(width: panelWidth, height: frame.height))
        model.window = self
    }

    func setPinned(_ pin: Bool) {
        if pin {
            level = .statusBar
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        } else {
            level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
        orderFrontRegardless()
    }

    func setCollapsed(_ collapsed: Bool, animate: Bool) {
        let collapsedH: CGFloat = model.kouling.pinned.isEmpty ? collapsedHeightSingle : collapsedHeightDual
        let content = model.collapsed ? collapsedH : model.contentHeight()
        let h: CGFloat = collapsed ? collapsedH : min(content, model.savedExpandedHeight())
        var f = frame
        let top = f.maxY
        f.size.width = panelWidth
        f.size.height = h
        f.origin.y = top - h
        setFrame(fitOnScreen(f), display: true, animate: animate)
    }

    /// 整个窗口挪回屏幕可见区域里：展开时下边不出屏幕，换显示器、改分辨率后不跑丢，顶栏不钻进菜单栏。
    func fitOnScreen(_ f: NSRect) -> NSRect {
        guard let vis = (screen ?? NSScreen.main)?.visibleFrame else { return f }
        var r = f
        r.size.height = min(r.height, vis.height)
        r.origin.x = min(max(r.minX, vis.minX), vis.maxX - r.width)
        r.origin.y = min(max(r.minY, vis.minY), vis.maxY - r.height)
        return r
    }

    static func defaultFrame() -> NSRect {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(x: screen.maxX - panelWidth - 16, y: screen.midY - 240, width: panelWidth, height: 520)
    }

    /// 只给截图：贴在可见区域右上，高度跟内容走，不超过 JINDU_HEIGHT。
    func applyShotFrameIfNeeded() {
        guard !model.collapsed else { return }
        guard ProcessInfo.processInfo.environment["JINDU_HEIGHT"] != nil else { return }
        let screen = NSScreen.main?.visibleFrame ?? frame
        var f = frame
        f.size.width = panelWidth
        let cap = model.savedExpandedHeight()
        f.size.height = min(model.contentHeight(), cap, screen.height - 8)
        f.origin.x = screen.maxX - panelWidth - 12
        f.origin.y = screen.maxY - f.height - 8
        setFrame(f, display: true)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 窗口里的分组，从上到下。
let boardGroups = ["doing", "todo", "paused", "done"]

final class BoardModel: ObservableObject {
    @Published var items: [Item] = []
    @Published var errorText: String?
    @Published var collapsed: Bool
    @Published var pinOnTop: Bool
    @Published var folded: Set<String>
    @Published var expandedID: String?
    @Published var quickText: String = ""
    @Published var kouling: KoulingSnapshot = .empty
    @Published var koulingSearch: String = ""
    @Published var expandedKoulingID: String? = nil
    @Published var uninstalledFolded: Bool = true
    @Published var copiedToast: String? = nil

    var onChange: (() -> Void)?
    weak var window: PanelWindow?
    // 套件名不能用本 app 的 bundle id，系统会拒绝。跑在这个 app 里时，standard 就是 com.jindu.memo。
    private let defaults = UserDefaults.standard
    private var expandedHeight: CGFloat = 520
    private var toastToken: UUID = UUID()

    init() {
        if ProcessInfo.processInfo.environment["JINDU_RESET_PREFS"] == "1" {
            for k in ["collapsed", "pinOnTop", "folded", "foldedGroups", "expandedHeight", "frame", "weekFolded", "doneFoldDefaulted", "koulingFoldDefaulted"] {
                defaults.removeObject(forKey: k)
            }
        }
        collapsed = defaults.object(forKey: "collapsed") as? Bool ?? false
        if ProcessInfo.processInfo.environment["JINDU_START_COLLAPSED"] == "1" {
            collapsed = true
        }
        pinOnTop = defaults.object(forKey: "pinOnTop") as? Bool ?? true
        folded = Set(defaults.stringArray(forKey: "foldedGroups") ?? [])
        // 杀青组第一次默认收起，之后照偏好。
        if defaults.object(forKey: "doneFoldDefaulted") == nil {
            folded.insert("done")
            defaults.set(Array(folded), forKey: "foldedGroups")
            defaults.set(true, forKey: "doneFoldDefaulted")
        }
        // 口令组第一次默认收起（仍常驻露出 4 个防忘词），之后照偏好。
        if defaults.object(forKey: "koulingFoldDefaulted") == nil {
            folded.insert("kouling")
            defaults.set(Array(folded), forKey: "foldedGroups")
            defaults.set(true, forKey: "koulingFoldDefaulted")
        }
        if ProcessInfo.processInfo.environment["JINDU_KOULING_OPEN"] == "1" {
            folded.remove("kouling")
        }
        expandedHeight = CGFloat(defaults.double(forKey: "expandedHeight"))
        if expandedHeight < 120 { expandedHeight = 560 }
        if let raw = ProcessInfo.processInfo.environment["JINDU_HEIGHT"],
           let n = Double(raw), n >= 120 {
            expandedHeight = CGFloat(n)
        }
        if let open = ProcessInfo.processInfo.environment["JINDU_OPEN"], !open.isEmpty {
            expandedID = open
        }
    }

    func savePrefs() {
        defaults.set(collapsed, forKey: "collapsed")
        defaults.set(pinOnTop, forKey: "pinOnTop")
        defaults.set(Array(folded), forKey: "foldedGroups")
        defaults.set(Double(expandedHeight), forKey: "expandedHeight")
    }

    func savedFrame() -> NSRect? {
        guard let s = defaults.string(forKey: "frame") else { return nil }
        let r = NSRectFromString(s)
        if r.width < 100 || r.height < 40 { return nil }
        return r
    }

    func savedExpandedHeight() -> CGFloat { expandedHeight }

    /// 按条目估算内容高度，截图和收起展开时不留大块空白。
    func contentHeight() -> CGFloat {
        var h: CGFloat = 92
        // 口令速查模块高度估算（未配置口令表时自动隐藏，不占高度）
        if kouling.isConfigured {
            h += kouling.pinned.isEmpty ? 30 : 52 // 组头 + 常驻快捷词横条
            if !folded.contains("kouling") {
                if kouling.errorText != nil { h += 30 }
                h += 36 // 搜索框
                for grp in filteredKoulingGroups() {
                    h += 26
                    for entry in grp.entries {
                        if entry.isStyleGrid {
                            let rows = (entry.subChips.count + 1) / 2
                            h += CGFloat(rows) * 30 + 10
                        } else {
                            h += 33
                            if expandedKoulingID == entry.id {
                                h += 24 + CGFloat(max(1, (entry.detail.count + 19) / 20)) * 17
                            }
                        }
                    }
                }
                if koulingSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !kouling.uninstalled.isEmpty {
                    h += 30
                    if !uninstalledFolded {
                        h += CGFloat(kouling.uninstalled.count) * 20 + 12
                    }
                }
            }
        }
        for status in boardGroups {
            let rows = groupRows(status)
            h += 32
            if folded.contains(status) { continue }
            for item in rows {
                if status == "done" {
                    h += 36
                    if expandedID == item.id {
                        h += 34 + CGFloat(max(1, (item.progress.count + 21) / 22)) * 17
                    }
                    continue
                }
                h += item.steps.isEmpty ? 36 : 52
                if expandedID == item.id {
                    h += 52
                    if item.status == "paused" { h += 40 }
                    if !item.steps.isEmpty { h += 22 + CGFloat(item.steps.count) * 20 }
                    if item.due != nil { h += 24 }
                }
            }
        }
        return max(160, h + 16)
    }

    func reloadKouling(resize: Bool) {
        let snap = loadKoulingSnapshot()
        if snap != kouling {
            kouling = snap
        }
        if resize {
            window?.setCollapsed(collapsed, animate: false)
        }
    }

    func filteredKoulingGroups() -> [KoulingGroup] {
        let q = koulingSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return kouling.groups }
        return kouling.groups.compactMap { grp in
            let hits = grp.entries.filter { $0.matches(q) }
            if hits.isEmpty { return nil }
            return KoulingGroup(id: grp.id, title: grp.title, entries: hits)
        }
    }

    func copyKouling(_ word: String) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(clean, forType: .string)

        // 若搜索框或快速输入框曾借用键盘焦点，复制后立即释放，保证 Cmd+V 落回原工作应用
        if let w = window, w.isKeyWindow {
            w.makeFirstResponder(nil)
            w.resignKey()
        }

        let token = UUID()
        toastToken = token
        copiedToast = "已复制「\(clean)」"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.toastToken == token else { return }
            self.copiedToast = nil
        }
    }

    func toggleKoulingDetail(_ id: String) {
        expandedKoulingID = (expandedKoulingID == id) ? nil : id
        window?.setCollapsed(false, animate: false)
    }

    func toggleUninstalledFold() {
        uninstalledFolded.toggle()
        window?.setCollapsed(false, animate: false)
    }

    func updateKoulingSearch(_ text: String) {
        koulingSearch = text
        window?.setCollapsed(false, animate: false)
    }

    func openLocalHTML(_ path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        NSWorkspace.shared.open(url)
    }

    /// 只存位置。高度跟内容走，不拿当前高度去改上限（不然每收起一次上限就可能变矮）。
    func persistFrame(_ frame: NSRect) {
        defaults.set(NSStringFromRect(frame), forKey: "frame")
    }

    func reload(keepEditing: Bool) {
        do {
            let db = try readLatest()
            errorText = nil
            let next = db.items.sorted { compareItems($0, $1) }
            if next != items || errorText != nil {
                items = next
            }
            _ = keepEditing
            onChange?()
            if !collapsed {
                window?.setCollapsed(false, animate: false)
            }
        } catch let e as StoreError {
            errorText = e.description
        } catch {
            errorText = error.localizedDescription
        }
    }

    func count(_ status: String) -> Int { items.filter { $0.status == status }.count }

    /// 一组里显示哪些、什么顺序。杀青组只要最近 7 天的，新的在前。
    func groupRows(_ status: String) -> [Item] {
        if status == "done" {
            return items.filter { doneRecently($0) }.sorted { doneStamp($0) > doneStamp($1) }
        }
        return items.filter { $0.status == status }.sorted { compareItems($0, $1) }
    }

    func toggleCollapse() {
        if !collapsed, let w = window { persistFrame(w.frame) }
        collapsed.toggle()
        savePrefs()
        window?.setCollapsed(collapsed, animate: true)
    }

    func toggleFold(_ status: String) {
        if folded.contains(status) { folded.remove(status) } else { folded.insert(status) }
        savePrefs()
        window?.setCollapsed(false, animate: false)
    }

    func addQuick(_ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return }
        do {
            _ = try mutate { db in
                _ = addItem(&db, input: AddInput(title: t, status: "todo", by: youActor, needsReview: true))
            }
            reload(keepEditing: true)
        } catch {
            errorText = error.localizedDescription
        }
    }

    func openRow(_ id: String) {
        expandedID = expandedID == id ? nil : id
        window?.setCollapsed(false, animate: false)
    }
}

final class FileWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    private var watchPath: String
    private let createDir: Bool
    private let onChange: () -> Void
    private var debounce: DispatchWorkItem?
    private var lastStamp: Date?
    private var timer: Timer?

    init(path: String, createDir: Bool = true, onChange: @escaping () -> Void) {
        self.watchPath = path
        self.createDir = createDir
        self.onChange = onChange
        lastStamp = Self.mtime(path)
        arm()
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.fireIfChanged()
        }
    }

    private static func mtime(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    private func arm() {
        let old = fd
        fd = -1
        source?.cancel()
        source = nil
        if old >= 0 { close(old) }
        let dir = (watchPath as NSString).deletingLastPathComponent
        if createDir {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        let target = FileManager.default.fileExists(atPath: watchPath) ? watchPath : dir
        let newFD = open(target, O_EVTONLY)
        if newFD < 0 { return }
        fd = newFD
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: newFD, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        src.setEventHandler { [weak self] in
            self?.schedule()
            if let self, self.fd == newFD { self.arm() }
        }
        source = src
        src.resume()
    }

    private func schedule() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.fireIfChanged() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private func fireIfChanged() {
        let m = Self.mtime(watchPath)
        if m != lastStamp {
            lastStamp = m
            onChange()
        }
    }
}

struct BoardView: View {
    @ObservedObject var model: BoardModel


    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.97))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.28), lineWidth: 1)
            if model.collapsed {
                capsule
            } else {
                expanded
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var capsule: some View {
        VStack(spacing: 0) {
            ZStack {
                if let toast = model.copiedToast {
                    Text("✓ \(toast)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(copiedGreenColor)
                } else {
                    capsuleLabel
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(DragHandle { model.toggleCollapse() })

            if !model.kouling.pinned.isEmpty {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)
                HStack(spacing: 5) {
                    ForEach(model.kouling.pinned) { entry in
                        hotPillView(entry, useDragHandle: true)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var capsuleLabel: Text {
        let late = lateTint
        var text = Text("拍摄中 \(model.count("doing"))")
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.primary)
        text = text + Text(" · ")
            .font(.system(size: 13))
            .foregroundColor(.primary)
        text = text + Text("筹备中 \(model.count("todo"))")
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.primary)
        let paused = model.count("paused")
        if paused > 0 {
            text = text + Text(" · 停机 \(paused)")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.primary)
        }
        let lateCount = model.items.filter { isOverdue($0) }.count
        if lateCount > 0 {
            text = text + Text(" · 延期 \(lateCount)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(late)
        }
        return text
    }

    var expanded: some View {
        VStack(spacing: 0) {
            topBar
            if let err = model.errorText {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .background(Color.red.opacity(0.85))
            }
            quickField
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.kouling.isConfigured {
                        koulingSection
                    }
                    ForEach(boardGroups, id: \.self) { status in
                        group(status)
                    }
                }
                .padding(.bottom, 10)
            }
        }
    }

    /// 顶栏除「⋯」以外整块是拖动把手：按住拖挪窗口，点一下收起。
    var topBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("进度")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.primary)
                Spacer()
            }
            .padding(.leading, 14)
            .padding(.top, 11)
            .padding(.bottom, 8)
            .overlay(DragHandle { model.toggleCollapse() })
            Menu {
                Button(model.pinOnTop ? "改成贴在桌面" : "改成一直在最上面") {
                    model.pinOnTop.toggle()
                    model.savePrefs()
                    model.window?.setPinned(model.pinOnTop)
                }
                Button(launchAgentInstalled() ? "✓ 开机自动打开" : "开机自动打开") {
                    appDelegate.toggleLaunchAgent()
                }
                Divider()
                Button("退出") { NSApp.terminate(nil) }
            } label: {
                Text("⋯")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28)
            .padding(.leading, 8)
            .padding(.trailing, 14)
            .padding(.top, 11)
            .padding(.bottom, 8)
        }
    }

    var quickField: some View {
        AppTextField(
            text: model.quickText,
            placeholder: "记一件事的大概，回车",
            onEdit: { model.quickText = $0 },
            onCommit: { value in
                model.addQuick(value)
                model.quickText = ""
            },
            commitOnBlur: false
        )
        .frame(height: 18)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    var lateColor: Color { lateTint }
    var todayColor: Color { adaptive(light: (0.72, 0.53, 0.04), dark: (0.96, 0.77, 0.26)) }
    var barColor: Color { adaptive(light: (0.18, 0.49, 0.96), dark: (0.35, 0.64, 1.0)) }
    var amberTextColor: Color { adaptive(light: (0.70, 0.36, 0.0), dark: (1.0, 0.77, 0.42)) }
    var amberFillColor: Color { adaptive(light: (0.88, 0.48, 0.0), dark: (0.96, 0.65, 0.14)).opacity(0.16) }
    var amberBorderColor: Color { adaptive(light: (0.88, 0.48, 0.0), dark: (0.96, 0.65, 0.14)).opacity(0.42) }
    var copiedGreenColor: Color { adaptive(light: (0.11, 0.55, 0.29), dark: (0.38, 0.84, 0.56)) }

    @ViewBuilder
    var koulingSection: some View {
        let isFolded = model.folded.contains("kouling")
        VStack(alignment: .leading, spacing: 0) {
            // 模块标题行
            HStack(spacing: 6) {
                Text(isFolded ? "›" : "⌄")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondary.opacity(0.7))
                    .frame(width: 10, alignment: .leading)
                Text("口令")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                Text("\(model.kouling.totalAvailableCount)")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondary.opacity(0.7))
                Spacer()
                if let toast = model.copiedToast {
                    Text("✓ \(toast)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(copiedGreenColor)
                        .lineLimit(1)
                } else {
                    Text(isFolded ? "点开查全表" : "再点收起")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary.opacity(0.7))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 5)
            .contentShape(Rectangle())
            .overlay(FirstClickArea { model.toggleFold("kouling") })

            // 无论收起还是展开都常驻露出的 4 个防忘口令
            if !model.kouling.pinned.isEmpty {
                HStack(spacing: 5) {
                    ForEach(model.kouling.pinned) { entry in
                        hotPillView(entry, useDragHandle: false)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 9)
            }

            // 展开态：过滤框 + 分组列表 + 暂未安装折叠组
            if !isFolded {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)

                if let kErr = model.kouling.errorText {
                    Text(kErr)
                        .font(.system(size: 11))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.82))
                }

                AppTextField(
                    text: model.koulingSearch,
                    placeholder: "搜口令或用途（Esc 清空）",
                    onEdit: { model.updateKoulingSearch($0) },
                    onCommit: { _ in },
                    commitOnBlur: false,
                    onCancel: { model.updateKoulingSearch("") }
                )
                .frame(height: 17)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.065)))
                .padding(.horizontal, 12)
                .padding(.top, 7)
                .padding(.bottom, 5)

                let groups = model.filteredKoulingGroups()
                if groups.isEmpty && model.kouling.errorText == nil {
                    Text("没有匹配的口令")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                } else {
                    ForEach(groups) { grp in
                        koulingGroupView(grp)
                    }
                }

                if model.koulingSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.kouling.uninstalled.isEmpty {
                    uninstalledGroupView
                }
            }
        }
        .background(Color.primary.opacity(0.02))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
        }
    }

    func hotPillView(_ entry: KoulingEntry, useDragHandle: Bool) -> some View {
        let isPrimary = (entry.id == model.kouling.pinned.first?.id)
        return HStack(spacing: 4) {
            if isPrimary {
                Circle()
                    .fill(Color(red: 0.96, green: 0.65, blue: 0.14))
                    .frame(width: 5, height: 5)
            }
            Text(entry.word)
                .font(.system(size: 12, weight: isPrimary ? .semibold : .medium))
                .foregroundStyle(isPrimary ? amberTextColor : Color.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isPrimary ? amberFillColor : Color.primary.opacity(0.075))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isPrimary ? amberBorderColor : Color.clear, lineWidth: 1)
        )
        .overlay {
            if useDragHandle {
                DragHandle { model.copyKouling(entry.word) }
            } else {
                FirstClickArea { model.copyKouling(entry.word) }
            }
        }
    }

    @ViewBuilder
    func koulingGroupView(_ grp: KoulingGroup) -> some View {
        let styleGalleryPath = grp.entries.compactMap { $0.galleryHTMLPath }.first
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text("\(grp.title) · \(grp.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(0.8))
                Spacer()
                if let gPath = styleGalleryPath {
                    Text("看图图鉴 ↗")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(barColor)
                        .padding(.vertical, 2)
                        .overlay(FirstClickArea { model.openLocalHTML(gPath) })
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 7)
            .padding(.bottom, 3)

            ForEach(grp.entries) { entry in
                if entry.isStyleGrid {
                    styleGridView(entry)
                } else {
                    koulingRowView(entry)
                }
            }
        }
    }

    func styleGridView(_ entry: KoulingEntry) -> some View {
        let chips = entry.subChips
        let rowCount = (chips.count + 1) / 2
        return VStack(spacing: 5) {
            ForEach(0..<rowCount, id: \.self) { r in
                HStack(spacing: 5) {
                    styleChipCell(chips[r * 2])
                    if r * 2 + 1 < chips.count {
                        styleChipCell(chips[r * 2 + 1])
                    } else {
                        Spacer().frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 3)
        .padding(.bottom, 8)
    }

    func styleChipCell(_ chip: KoulingSubChip) -> some View {
        HStack(spacing: 4) {
            Text(chip.word)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            Spacer(minLength: 2)
            if !chip.hint.isEmpty {
                Text(chip.hint)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
        .overlay(FirstClickArea { model.copyKouling(chip.word) })
    }

    func koulingRowView(_ entry: KoulingEntry) -> some View {
        let isOpen = (model.expandedKoulingID == entry.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                HStack(spacing: 5) {
                    Text(entry.word)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .fixedSize()
                    if entry.exactOnly {
                        Text("须喊原词")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(barColor)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(barColor.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .fixedSize()
                    }
                    Spacer(minLength: 4)
                    if entry.subChips.isEmpty {
                        Text(entry.shortSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .overlay(FirstClickArea { model.copyKouling(entry.word) })

                // 同行独立可用子口令
                ForEach(entry.subChips) { sub in
                    Text(sub.word)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.08)))
                        .fixedSize()
                        .overlay(FirstClickArea { model.copyKouling(sub.word) })
                }

                Text(isOpen ? "⌃" : "⌄")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary.opacity(0.75))
                    .frame(width: 22, height: 26)
                    .contentShape(Rectangle())
                    .overlay(FirstClickArea { model.toggleKoulingDetail(entry.id) })
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)

            if isOpen {
                Text(entry.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.055)))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 7)
            }
        }
        .background(isOpen ? Color.primary.opacity(0.03) : Color.clear)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
        }
    }

    var uninstalledGroupView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(model.uninstalledFolded ? "›" : "⌄")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary.opacity(0.65))
                    .frame(width: 10, alignment: .leading)
                Text("暂未安装")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(0.75))
                Text("\(model.kouling.uninstalled.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary.opacity(0.65))
                Spacer()
                Text(model.uninstalledFolded ? "默认收起" : "点此收起")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.secondary.opacity(0.65))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .overlay(FirstClickArea { model.toggleUninstalledFold() })

            if !model.uninstalledFolded {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(model.kouling.uninstalled) { item in
                        HStack(spacing: 6) {
                            Text(item.word)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondary)
                            Text("· \(item.shortSummary)")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondary.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 9)
            }
        }
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
        }
    }

    @ViewBuilder
    func group(_ status: String) -> some View {
        let rows = model.groupRows(status)
        let isFolded = model.folded.contains(status)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(isFolded ? "›" : "⌄")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondary.opacity(0.7))
                    .frame(width: 10, alignment: .leading)
                Text(statusLabel(status))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                Text("\(rows.count)")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondary.opacity(0.7))
                if status == "done" && !isFolded {
                    Text("最近 7 天")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary.opacity(0.7))
                }
                Spacer()
                if isFolded {
                    Text("已收起")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary.opacity(0.7))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, isFolded ? 8 : 4)
            .contentShape(Rectangle())
            .onTapGesture { model.toggleFold(status) }
            if !isFolded {
                ForEach(rows, id: \.id) { item in
                    row(item)
                }
            }
        }
    }

    func row(_ item: Item) -> some View {
        let open = model.expandedID == item.id
        let isDone = item.status == "done"
        let title = item.title.isEmpty ? "（无标题）" : item.title
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(isDone ? "✓ " + title : title)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if isDone {
                        if let day = doneShort(item) {
                            Text(day)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondary.opacity(0.7))
                                .monospacedDigit()
                                .fixedSize()
                        }
                    } else if let tag = rowTag(item) {
                        tagView(tag.text, kind: tag.kind)
                    }
                    if open {
                        Text("⌃")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary.opacity(0.7))
                    }
                }
                if !isDone, let pct = stepPercent(item) {
                    HStack(spacing: 8) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.09))
                                Capsule().fill(barColor).frame(width: max(4, geo.size.width * CGFloat(pct) / 100))
                            }
                        }
                        .frame(height: 4)
                        Text("\(pct)%")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 36, alignment: .trailing)
                            .lineLimit(1)
                            .monospacedDigit()
                    }
                    .padding(.top, 7)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture { model.openRow(item.id) }
            if open {
                if isDone {
                    doneDetail(item)
                } else {
                    detail(item)
                }
            }
        }
        .background(open ? Color.primary.opacity(0.035) : Color.clear)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
        }
    }

    func tagView(_ text: String, kind: String) -> some View {
        let color: Color = kind == "late" ? lateColor : (kind == "today" ? todayColor : Color.secondary.opacity(0.85))
        return Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .fixedSize()
    }

    func detail(_ item: Item) -> some View {
        let done = item.steps.filter { $0.done }.count
        return VStack(alignment: .leading, spacing: 0) {
            if item.status == "paused" {
                detailLabel("为什么停机")
                detailValue(item.pauseReason.isEmpty ? "—" : item.pauseReason)
            }
            detailLabel("下一步")
            detailValue(item.next.isEmpty ? "—" : item.next)
            if !item.steps.isEmpty {
                detailLabel("阶段 \(done)/\(item.steps.count)")
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(item.steps.enumerated()), id: \.offset) { _, step in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(step.done ? "✓" : "○")
                                .font(.system(size: 12.5))
                                .foregroundStyle(step.done ? barColor : Color.secondary.opacity(0.7))
                                .frame(width: 14, alignment: .leading)
                            Text(step.text)
                                .font(.system(size: 12.5))
                                .foregroundStyle(step.done ? Color.secondary : Color.primary)
                        }
                    }
                }
            }
            if let short = dueShort(item) {
                detailLabel("截止 \(short)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 杀青的点开只看做到哪。
    func doneDetail(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            detailLabel("做到哪")
            detailValue(item.progress.isEmpty ? "—" : item.progress)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func detailLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.secondary.opacity(0.75))
            .padding(.top, 9)
            .padding(.bottom, 3)
    }

    func detailValue(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(Color.primary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 深浅两套颜色（照界面稿），跟随系统外观。
func adaptive(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
    Color(nsColor: NSColor(name: nil) { ap in
        let c = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
    })
}

let lateTint = adaptive(light: (0.78, 0.39, 0.31), dark: (0.95, 0.61, 0.56))

/// 盖在顶栏、收起后的小条上：按住拖动就挪窗口，没拖动的点一下算点击。
struct DragHandle: NSViewRepresentable {
    var onClick: () -> Void

    func makeNSView(context: Context) -> DragHandleView {
        let v = DragHandleView()
        v.onClick = onClick
        return v
    }

    func updateNSView(_ v: DragHandleView, context: Context) {
        v.onClick = onClick
    }
}

final class DragHandleView: NSView {
    var onClick: (() -> Void)?
    private var startMouse = NSPoint.zero
    private var startOrigin = NSPoint.zero
    private var moved = false

    // 窗口不在前台时第一下也要管用；挪窗口自己来，不交给系统。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startOrigin = window?.frame.origin ?? .zero
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let w = window else { return }
        let p = NSEvent.mouseLocation
        let dx = p.x - startMouse.x
        let dy = p.y - startMouse.y
        if !moved && abs(dx) < 3 && abs(dy) < 3 { return }
        moved = true
        w.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        if moved {
            if let w = window as? PanelWindow {
                w.setFrame(w.fitOnScreen(w.frame), display: true)
            }
        } else {
            onClick?()
        }
    }
}

struct FirstClickArea: NSViewRepresentable {
    var onClick: () -> Void

    func makeNSView(context: Context) -> FirstClickView {
        let v = FirstClickView()
        v.onClick = onClick
        return v
    }

    func updateNSView(_ v: FirstClickView, context: Context) {
        v.onClick = onClick
    }
}

/// 窗口处于非激活后台时第一下点击即生效，不抢当前前台应用键盘焦点，且保留外层 ScrollView 滚轮能力。
final class FirstClickView: NSView {
    var onClick: (() -> Void)?
    private var startMouse = NSPoint.zero
    private var moved = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        if !moved && (abs(p.x - startMouse.x) >= 4 || abs(p.y - startMouse.y) >= 4) {
            moved = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard !moved else { return }
        let local = convert(event.locationInWindow, from: nil)
        if bounds.contains(local) {
            onClick?()
        }
    }
}

struct AppTextField: NSViewRepresentable {
    var text: String
    var placeholder: String
    var onEdit: (String) -> Void
    var onCommit: (String) -> Void
    var commitOnBlur: Bool
    var onCancel: (() -> Void)? = nil

    func makeCoordinator() -> Coord { Coord(self) }

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField()
        f.isBordered = false
        f.isBezeled = false
        f.drawsBackground = false
        f.font = .systemFont(ofSize: 12.5)
        f.textColor = NSColor.labelColor
        f.focusRingType = .none
        f.placeholderString = placeholder
        f.delegate = context.coordinator
        f.stringValue = text
        f.cell?.sendsActionOnEndEditing = false
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        // 正在编辑时不改内容、不挪光标。
        if f.currentEditor() != nil { return }
        if f.stringValue != text { f.stringValue = text }
        if f.placeholderString != placeholder { f.placeholderString = placeholder }
    }

    final class Coord: NSObject, NSTextFieldDelegate {
        var parent: AppTextField
        init(_ parent: AppTextField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            parent.onEdit(f.stringValue)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard parent.commitOnBlur, let f = obj.object as? NSTextField else { return }
            parent.onCommit(f.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onCommit((control as? NSTextField)?.stringValue ?? "")
                textView.window?.makeFirstResponder(nil)
                textView.window?.resignKey()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                (control as? NSTextField)?.stringValue = ""
                parent.onCancel?()
                textView.window?.makeFirstResponder(nil)
                textView.window?.resignKey()
                return true
            }
            return false
        }
    }
}

// MARK: - 开机启动（菜单用；install.sh 也会装同一份）

func launchAgentURL() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
}

func installedAppURL() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Applications/进度备忘录.app")
}

func launchAgentInstalled() -> Bool {
    FileManager.default.fileExists(atPath: launchAgentURL().path)
}

func installLaunchAgent() throws {
    let dir = launchAgentURL().deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let app = installedAppURL().path
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>Label</key><string>\(launchAgentLabel)</string>
      <key>RunAtLoad</key><true/>
      <key>ProgramArguments</key>
      <array>
        <string>/usr/bin/open</string>
        <string>-a</string>
        <string>\(app)</string>
      </array>
    </dict>
    </plist>
    """
    try plist.write(to: launchAgentURL(), atomically: true, encoding: .utf8)
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    proc.arguments = ["bootstrap", "gui/\(getuid())", launchAgentURL().path]
    try? proc.run()
    proc.waitUntilExit()
}

func uninstallLaunchAgent() throws {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    proc.arguments = ["bootout", "gui/\(getuid())/\(launchAgentLabel)"]
    try? proc.run()
    proc.waitUntilExit()
    if FileManager.default.fileExists(atPath: launchAgentURL().path) {
        try FileManager.default.removeItem(at: launchAgentURL())
    }
}
