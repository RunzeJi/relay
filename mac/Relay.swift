import SwiftUI

@main struct RelayApp: App {
    @StateObject var m = Library()
    private let verify = ["--demo", "--snapshots", "--verify-skills", "--skills", "--from-claude"]
        .allSatisfy { CommandLine.arguments.contains($0) }
    @State private var started = false
    // Menu commands stay reachable while a sheet or alert is open, so gate them explicitly.
    private var locked: Bool { m.blocking || m.confirm || m.askFolder || m.guide || m.touring || m.error != nil }
    var body: some Scene {
        Window("Relay", id: "library") {
            RelayWorkspace()
            .frame(minWidth: 950, minHeight: 640)
            .id(m.language)
            .disabled(m.filtersLocked)
            .sheet(isPresented: $m.confirm, onDismiss: { m.batch = nil }) {
                Group { if m.batch != nil { BatchReview() } else { Review() } }.environmentObject(m)
            }
            .background {
                // A separate host, so the tour never competes with the review sheet.
                Color.clear.sheet(isPresented: $m.guide, onDismiss: {
                    if !CommandLine.arguments.contains("--demo") { UserDefaults.standard.set(true, forKey: Welcome.key) }
                }) { Welcome().environmentObject(m) }
            }
            .background {
                Color.clear.sheet(isPresented: $m.askFolder) { MissingFolder().environmentObject(m) }
            }
            .alert(L("操作未完成"), isPresented: Binding(get: { m.error != nil }, set: { if !$0 { m.error = nil } })) {
                Button(L("好")) { m.error = nil }
            } message: { Text(m.error ?? "") }
            .environmentObject(m)
            .environment(\.locale, Locale(identifier: Strings.lang))
            .onAppear {
                guard !started else { return }
                started = true
                m.applyTheme()
                if verify {
                    Task { await verifySkillViews() }
                } else {
                    m.refresh()
                    NSApp.activate(ignoringOtherApps: true)
                    if !CommandLine.arguments.contains("--demo") && Welcome.due(.standard) { m.openGuide() }
                }
            }
        }.windowStyle(.hiddenTitleBar).defaultSize(width: 1160, height: 765)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(m.skill ? L("打开 Skills…") : L("打开文件…")) { m.openFile() }
                    .keyboardShortcut("o").disabled(locked || m.demo)
                Button(L("重新加载")) { m.rescan() }.keyboardShortcut("r").disabled(locked)
            }
            CommandGroup(replacing: .help) {
                Button(L("Relay 导览")) { m.openGuide() }.disabled(m.confirm || m.touring || m.error != nil)
            }
            CommandGroup(after: .textEditing) {
                Button(L("搜索")) { m.searchRequests += 1 }.keyboardShortcut("f").disabled(locked)
            }
            if CommandLine.arguments.contains("--demo"), CommandLine.arguments.contains("--snapshots") {
                CommandMenu("Demo") {
                    Button("Save Demo Window") { capture() }
                        .keyboardShortcut("9", modifiers: [.command, .shift])
                        .disabled(!m.demo || m.busy)
                }
            }
        }
        Settings {
            RelaySettings()
                .environmentObject(m)
                .environment(\.locale, Locale(identifier: Strings.lang))
        }
    }

    // Exercise the release binary with temporary data. The mouse test writes only inside the demo library.
    @MainActor private func verifySkillViews() async {
        @MainActor func settle() async {
            for _ in 0..<160 where m.busy || m.indexing { try? await Task.sleep(nanoseconds: 50_000_000) }
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard m.demo, !m.busy, m.error == nil else { exit(2) }
        }
        @MainActor func snapshot(_ name: String) throws {
            guard m.demo, let view = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width >= 900 })?.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
            print("OK", name, m.current?.status ?? "none")
        }
        @MainActor func click(_ w: NSWindow, right: CGFloat, y: CGFloat) async {
            guard m.demo, m.libraryHome == m.sandbox.path else { exit(38) }
            let bounds = w.contentView!.bounds
            let point = w.contentView!.convert(NSPoint(x: bounds.width-right, y: w.contentView!.isFlipped ? y : bounds.height-y), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                NSApp.postEvent(e, atStart: false)
            }
            try? await Task.sleep(nanoseconds: 280_000_000)
            await settle()
        }
        @MainActor func checkSheet(_ name: String) async throws {
            m.review()
            await settle()
            guard m.confirm, m.destination.hasPrefix(m.sandbox.path + "/"),
                  !FileManager.default.fileExists(atPath: m.destination),
                  let view = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent != nil })?.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(16) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
            m.confirm = false
            await settle()
            guard !FileManager.default.fileExists(atPath: m.destination) else { exit(17) }
            print("Review and cancel OK", name, m.from, m.to)
        }
        do {
            m.theme = "dark"
            if CommandLine.arguments.contains("--verify-docs") {
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(110) }
                let english = CommandLine.arguments.contains("--english")
                let lang = english ? "en" : "zh"
                m.setLanguage(english ? "en" : "zh-Hans")
                m.skill = false
                m.source = "claude"
                try m.seed()
                print("Output", m.sandbox.path)
                window.setContentSize(NSSize(width: 1220, height: 788))
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                m.refresh()
                await settle()
                window.makeFirstResponder(nil)
                guard let first = m.current, m.preview?.messages?.count == 4 else { exit(111) }
                // Stop a pending selection before it can replace the reader.
                m.select(first, settling: true)
                m.stopReading()
                await settle()
                guard !m.loading && m.preview == nil else { exit(118) }
                m.select(first)
                await settle()
                guard m.preview?.messages?.count == 4 else { exit(119) }
                for theme in ["dark", "light"] {
                    m.theme = theme
                    await settle()
                    try snapshot("sessions-\(lang)-\(theme)")
                }
                m.switchMode(true)
                await settle()
                m.changePair("codex", "claude")
                await settle()
                guard m.current?.title == "release-notes", m.preview?.needsRiskReview == true else { exit(112) }
                for entry in m.matches.filter({ m.canChoose($0) }).prefix(3) { m.toggleChosen(entry) }
                guard m.chosen.count == 3 else { exit(113) }
                window.makeFirstResponder(nil)
                for theme in ["dark", "light"] {
                    m.theme = theme
                    await settle()
                    try snapshot("skills-\(lang)-\(theme)")
                }
                m.clearChosen()
                m.review()
                await settle()
                guard m.confirm, !m.accept, m.destination.hasPrefix(m.sandbox.path + "/") else { exit(114) }
                m.apply()
                guard m.confirm, !FileManager.default.fileExists(atPath: m.destination) else { exit(115) }
                guard let view = window.attachedSheet?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(116) }
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent("risk-\(lang).png"))
                m.accept = true
                m.apply()
                await settle()
                guard m.result?.saved == m.destination else { exit(117) }
                print("Documentation and risk gate OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-targets") {
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(78) }
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(79) } }
                m.setLanguage("zh-Hans")
                try m.seed()
                print("Output", m.sandbox.path)
                let folder = m.sandbox.appendingPathComponent(".claude/skills/weekly-report")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try "# Weekly report".write(to: folder.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                @MainActor func confirmTarget(_ name: String) async throws {
                    need(m.possible && m.transferTitle.hasSuffix(m.to))
                    try snapshot(name)
                    await click(window, right: 134, y: 27)
                    need(m.confirm && m.filtersLocked && m.destination.hasPrefix(m.root(m.target) + "/"))
                    guard let sheet = window.attachedSheet, let view = sheet.contentView,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(80) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(name + "-review.png"))
                    m.confirm = false
                    await settle()
                    need(!FileManager.default.fileExists(atPath: m.destination))
                }
                window.setContentSize(NSSize(width: 950, height: 680))
                m.skill = false
                m.source = "codex"
                m.refresh()
                await settle()
                for (target, y) in [("codex", 246), ("claude", 306)] {
                    await click(window, right: 845, y: CGFloat(y))
                    need(m.target == target && m.transferTitle == "导入会话到 " + m.to)
                    try await confirmTarget("session-" + target)
                }
                m.switchMode(true)
                await settle()
                m.changePair("codex", "claude")
                await settle()
                try await confirmTarget("skills-claude")
                window.setContentSize(NSSize(width: 1200, height: 730))
                await settle()
                await click(window, right: 600, y: 26)
                need(m.source == "claude" && m.target == "codex" && m.transferTitle == "复制此 Skill 到 Codex")
                m.select(m.entries.first { $0.title == "weekly-report" }!)
                await settle()
                try await confirmTarget("skills-codex")
                window.setContentSize(NSSize(width: 950, height: 680))
                m.theme = "light"
                m.setLanguage("en")
                await settle()
                for client in Harness.all {
                    m.changePair(client.id == "codex" ? "claude" : "codex", client.id)
                    await settle()
                    // The default release-notes fixture lives in shared .agents.
                    // Choose a private source for destinations that already see it.
                    if client.id == "codex" || !m.possible {
                        if m.current?.status == "shared" { try snapshot("shared-" + client.id) }
                        let title = client.id == "codex" ? "weekly-report" : "api-design"
                        guard let item = m.entries.first(where: { $0.title == title && $0.status == "ready" }) else { exit(81) }
                        m.select(item)
                        await settle()
                    }
                    need(m.transferTitle == "Copy Skill to " + client.name)
                    try await confirmTarget("skills-en-" + client.id)
                }
                m.switchMode(false)
                await settle()
                need(m.transferTitle == "Import Session to Claude Code")
                try await confirmTarget("session-en-claude")
                print("All target labels and click confirmations OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-filters") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(75) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(76) }
                let dir = m.sandbox
                print("Output", dir.path)
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                window.setContentSize(NSSize(width: 1210, height: 950))
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                m.refresh()
                await settle()
                need(m.current == nil && !m.possible && m.matches.count == 10)
                @MainActor func panel() -> NSWindow? {
                    NSApp.windows.first { $0.isVisible && $0.frame.width > 330 && $0.frame.width < 460 && $0.frame.height > 200 }
                }
                @MainActor func openFilters(_ name: String) async throws -> NSWindow {
                    await click(window, right: window.contentView!.bounds.width - 65, y: 169)
                    guard let popover = panel(), let content = popover.contentView,
                          let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                        print("No visible filter panel", name); exit(77)
                    }
                    content.cacheDisplay(in: content.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name + "-menu.png"))
                    try snapshot(name)
                    // A SwiftUI popover is a second NSWindow. Capture only these
                    // two demo views at their actual relative screen positions.
                    if let base = window.contentView,
                       let backing = base.bitmapImageRepForCachingDisplay(in: base.bounds) {
                        base.cacheDisplay(in: base.bounds, to: backing)
                        let frame = window.convertToScreen(base.convert(base.bounds, to: nil))
                        let popup = popover.convertToScreen(content.convert(content.bounds, to: nil))
                        let union = frame.union(popup)
                        let combined = NSImage(size: union.size)
                        combined.lockFocus()
                        backing.draw(in: frame.offsetBy(dx: -union.minX, dy: -union.minY))
                        rep.draw(in: popup.offsetBy(dx: -union.minX, dy: -union.minY))
                        combined.unlockFocus()
                        let both = NSBitmapImageRep(data: combined.tiffRepresentation!)!
                        try both.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name + "-open.png"))
                    }
                    return popover
                }
                // Keep the same library read lock active across mouse down/up, regardless of disk speed.
                m.perform(readingSessions: true) {
                    try await Task.sleep(nanoseconds: 1_400_000_000)
                    try await m.loadIndex(keeping: nil)
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
                need(m.blocking && m.current == nil)
                try snapshot("reading")
                await click(window, right: 1145, y: 169)
                need(panel() != nil)
                if let popover = panel() { await click(popover, right: 45, y: popover.contentView!.bounds.height - 27) }
                let initial = try await openFilters("unselected")
                need(m.current == nil)
                await click(initial, right: 45, y: 25)
                await click(initial, right: 55, y: 58)
                need(m.sourceFilter == "opencode" && m.noMatches)
                await click(initial, right: 150, y: 58)
                need(m.sourceFilter == "claude" && m.matches.count == 5)
                await click(initial, right: 55, y: 96)
                need(m.sessionFilter == "blocked" && m.noMatches)
                await click(initial, right: 45, y: initial.contentView!.bounds.height - 27)
                let empty = try await openFilters("zero")
                await click(empty, right: 45, y: 25)
                need(!m.sessionFiltered && m.current == nil && m.matches.count == 10)
                await click(empty, right: 45, y: empty.contentView!.bounds.height - 27)
                await click(window, right: 1110, y: 248)
                need(m.current != nil && m.possible)
                // The first click on a window in the background only activates it.
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                try? await Task.sleep(nanoseconds: 300_000_000)
                await click(window, right: 1110, y: 870)
                need(m.current == nil && m.preview == nil && !m.possible)
                let deselected = try await openFilters("deselected")
                await click(deselected, right: 239, y: 172)
                need(m.recordTypes.contains(.subagent))
                await click(deselected, right: 45, y: 25)
                need(m.recordTypes == RecordType.defaults)
                await click(deselected, right: 45, y: deselected.contentView!.bounds.height - 27)
                m.query = "no-such-title"
                await settle()
                need(m.noMatches)
                let search = try await openFilters("search")
                await click(search, right: 45, y: 25)
                // Resetting filters keeps the search text, which has its own clear button.
                need(m.query == "no-such-title" && m.noMatches)
                m.query = ""
                need(m.matches.count == 10)
                await click(search, right: 45, y: search.contentView!.bounds.height - 27)
                await click(window, right: 1020, y: 87)
                need(m.skill)
                await click(window, right: 1145, y: 87)
                need(!m.skill && m.current == nil)
                let back = try await openFilters("returned")
                await click(back, right: 150, y: 58)
                need(m.sourceFilter == "claude" && m.matches.count == 5)
                await click(back, right: 45, y: 25)
                await click(back, right: 45, y: back.contentView!.bounds.height - 27)
                m.select(m.matches[0])
                need(m.loading && !m.filtersLocked)
                m.clearSessionSelection()
                await settle()
                need(m.preview == nil && m.current == nil)
                m.perform { try await Task.sleep(nanoseconds: 200_000_000) }
                need(m.filtersLocked)
                await settle()
                window.setContentSize(NSSize(width: 950, height: 680))
                m.theme = "light"
                m.setLanguage("en")
                await settle()
                let narrow = try await openFilters("narrow")
                await click(narrow, right: 150, y: 58)
                need(m.sourceFilter == "claude")
                await click(narrow, right: 45, y: 25)
                need(m.sourceFilter == "all")
                await click(narrow, right: 45, y: narrow.contentView!.bounds.height - 27)
                need(m.current == nil && !m.possible)
                print("No selection, changing filters, zero results and reset OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-threads") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(70) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(71) }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                print("Output", m.sandbox.path)
                let root = m.sandbox.appendingPathComponent(".codex")
                let dir = root.appendingPathComponent("sessions/2026/12/01")
                let ids = (0...10).map { _ in UUID().uuidString.lowercased() }
                var index = Data()
                func thread(_ n: Int, _ parent: Int?, _ title: String, _ name: String, _ role: String, _ body: String) throws {
                    var meta: [String: Any] = ["id": ids[n], "session_id": ids[0], "cwd": "/demo/Aurora", "source": "vscode"]
                    if let parent {
                        let info: [String: Any] = ["parent_thread_id": ids[parent], "agent_nickname": name,
                            "agent_role": role, "depth": n == 3 ? 2 : 1, "agent_path": "/root/" + name]
                        meta["source"] = ["subagent": ["thread_spawn": info]]
                    }
                    var data = try JSONSerialization.data(withJSONObject: ["type":"session_meta","payload":meta])
                    for (i, text) in [title, body].enumerated() {
                        let row: [String: Any] = ["type":"response_item", "timestamp":String(format:"2026-12-26T08:%02d:00Z", 45 - n*3 + i),
                            "payload":["type":"message","role": i == 0 ? "user" : "assistant", "content":text]]
                        data.append(10)
                        data.append(try JSONSerialization.data(withJSONObject: row))
                    }
                    try data.write(to: dir.appendingPathComponent("rollout-" + ids[n] + ".jsonl"))
                    index.append(try JSONSerialization.data(withJSONObject: ["id":ids[n], "thread_name":title]))
                    index.append(10)
                }
                try thread(0, nil, "整理离线搜索方案", "", "", "已整理索引方案和测试计划。")
                try thread(1, 0, "检查索引更新逻辑", "Atlas", "explorer", "索引应在文件变动后增量更新，避免每次打开时重复扫描。")
                try thread(2, 0, "补充边界测试", "Mira", "worker", "新增了空目录和重复文件名测试。")
                try thread(3, 1, "核对缓存失效条件", "Pico", "reviewer", "文件大小或修改时间变化后，旧缓存需要失效。")
                try thread(4, 9, "检查旧索引格式", "Nova", "", "No parent in this library.")
                try thread(5, 6, "Cycle A", "Alpha", "", "A")
                try thread(6, 5, "Cycle B", "Beta", "", "B")
                try FileManager.default.copyItem(at: dir.appendingPathComponent("rollout-" + ids[0] + ".jsonl"), to: dir.appendingPathComponent("rollout-copy.jsonl"))
                try index.write(to: root.appendingPathComponent("session_index.jsonl"))
                window.setContentSize(NSSize(width: 1320, height: 810))
                m.refresh()
                await settle()
                need(m.entries.count == 17 && m.matches.count == 11 && m.matches.allSatisfy { $0.record != .subagent })
                let primary = m.matches[0]
                need(primary.identity?.exactID == ids[0] && primary.childCount == 2)
                m.select(primary)
                await settle()
                try snapshot("threads-default")
                await click(window, right: 1255, y: 169)
                guard let panel = NSApp.windows.first(where: {
                    $0.isVisible && $0.frame.width > 330 && $0.frame.width < 460 && $0.frame.height > 200
                }), let content = panel.contentView, let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { exit(74) }
                content.cacheDisplay(in: content.bounds, to: image)
                try image.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent("threads-default-menu.png"))
                await click(panel, right: content.bounds.width - 145, y: 172)
                need(m.recordTypes == [.main, .unknown, .subagent] && m.matches.count == 17)
                await click(panel, right: content.bounds.width - 24, y: 198)
                need(m.recordTypes == Set(RecordType.allCases))
                await click(panel, right: 45, y: 25)
                need(m.recordTypes == RecordType.defaults)
                await click(panel, right: 45, y: content.bounds.height - 27)
                await click(window, right: 1267, y: 240)
                need(m.current?.id == primary.id)
                need(m.matches.count == 13 && m.matches[1].childCount == 1)
                m.toggleChildren(m.matches[1])
                need(m.matches.count == 14 && m.matches[2].indent == 2)
                await click(window, right: 1190, y: 310)
                need(m.current?.identity?.exactID == ids[1] && m.possible)
                try snapshot("threads-expanded")
                m.toggleChildren(primary)
                need(m.matches.count == 11 && m.current?.id == primary.id && !m.hiddenSession)
                await settle()
                m.recordTypes = [.subagent]
                m.sourceFilter = "codex"
                m.sessionFilter = "ready"
                need(m.matches.count == 6 && Set(m.matches.map(\.id)).count == 6)
                for item in m.matches { m.toggleChildren(item) }
                need(m.matches.count == 6 && Set(m.matches.map(\.id)).count == 6)
                m.query = "reviewer"
                need(m.matches.count == 1 && m.matches[0].identity?.exactID == ids[3])
                m.query = "Nova"
                need(m.matches.count == 1 && m.matches[0].identity?.exactID == ids[4])
                m.query = ""
                m.sourceFilter = "claude"
                need(m.noMatches)
                m.sourceFilter = "codex"
                m.newestFirst = false
                m.recordTypes = []
                need(m.noMatches)
                m.recordTypes = [.subagent]
                need(m.matches.first?.identity?.exactID == ids[6])
                m.newestFirst = true
                m.select(m.matches[2])
                await settle()
                m.theme = "light"
                m.setLanguage("en")
                window.setContentSize(NSSize(width: 950, height: 680))
                await settle()
                try snapshot("threads-only")
                await click(window, right: 885, y: 169)
                guard let menu = NSApp.windows.first(where: {
                    $0.isVisible && $0.frame.width > 330 && $0.frame.width < 460 && $0.frame.height > 200
                })?.contentView, let rep = menu.bitmapImageRepForCachingDisplay(in: menu.bounds) else { exit(72) }
                menu.cacheDisplay(in: menu.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent("threads-menu.png"))
                await click(window, right: 300, y: 90)
                m.resetSessionFilters()
                need(m.recordTypes == [.main, .unknown] && m.matches.count == 11)
                m.select(primary)
                await settle()
                m.toggleChildren(primary)
                m.review()
                await settle()
                need(m.confirm && m.destination.hasPrefix(m.sandbox.path + "/.claude/"))
                m.apply()
                await settle()
                guard let saved = m.result?.saved else { exit(73) }
                m.rescan()
                await settle()
                need(m.entries.count == 18)
                m.select(m.entries.first { $0.path == saved }!)
                await settle()
                need(m.preview?.messages?.map(\.text) == ["整理离线搜索方案", "已整理索引方案和测试计划。"])
                print("Thread filtering, real disclosure, hierarchy, cycles and single-file transfer OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-navigation") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(82) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(83) }
                @MainActor func press(_ code: UInt16, repeating: Bool = false) async {
                    let arrow = String(UnicodeScalar([123: NSLeftArrowFunctionKey, 124: NSRightArrowFunctionKey, 125: NSDownArrowFunctionKey][code] ?? NSUpArrowFunctionKey)!)
                    let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: repeating, keyCode: code)!
                    NSApp.postEvent(e, atStart: false)
                    try? await Task.sleep(nanoseconds: 90_000_000)
                }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                print("Output", m.sandbox.path)
                let dir = m.sandbox.appendingPathComponent(".codex/sessions/2026/12/01")
                let ids = (0...12).map { _ in UUID().uuidString.lowercased() }
                for n in ids.indices {
                    var meta: [String: Any] = ["id": ids[n], "cwd": "/demo/Aurora", "source": "vscode"]
                    if n > 0 {
                        meta["source"] = ["subagent": ["thread_spawn": ["parent_thread_id": ids[n == 12 ? 1 : 0], "agent_nickname": "Task \(n)", "depth": 1]]]
                    }
                    let rows: [[String: Any]] = [["type":"session_meta","payload":meta],
                        ["type":"response_item","timestamp":String(format:"2026-12-26T08:%02d:00Z", 50-n),"payload":["type":"message","role":"user","content":"整理测试计划 \(n)"]]]
                    let text = try rows.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n")
                    try text.write(to: dir.appendingPathComponent("rollout-" + ids[n] + ".jsonl"), atomically: true, encoding: .utf8)
                }
                window.setContentSize(NSSize(width: 1160, height: 765))
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                m.refresh()
                await settle()
                // Nothing selected: no direction is shown, and the first Down picks the first row.
                m.clearSessionSelection()
                await settle()
                try snapshot("nav-empty")
                need(m.current == nil && m.matchCount == 11 && m.matches.count == 11)
                await press(125)
                await settle()
                let parent = m.matches[0]
                need(m.current?.id == parent.id && parent.childCount == 11 && m.possible)
                m.toggleChildren(parent)
                need(m.matches.count == 16 && m.matchCount == 11 && m.matches[5].more?.first?.count == 6)
                // A nested group ends inside the first group without moving the outer button.
                m.toggleChildren(m.matches[1])
                need(m.matches.count == 17 && m.matches[6].more?.first?.parent == parent.id && m.matchCount == 11)
                await settle()
                try snapshot("nav-tasks")
                m.toggleChildren(m.matches[1])
                m.revealTasks(parent.id)
                need(m.matches.count == 22 && m.matches.allSatisfy { $0.more == nil } && m.matchCount == 11)
                m.toggleChildren(parent)
                m.toggleChildren(parent)
                need(m.matches.count == 16)
                m.toggleChildren(parent)
                // Right opens, Left returns to the parent and then closes. Neither loses the selection.
                await press(124)
                need(m.matches.count == 16 && m.current?.id == parent.id)
                await press(125)
                await settle()
                need(m.current?.record == .subagent)
                await press(123)
                await settle()
                need(m.current?.id == parent.id && m.matches.count == 16)
                await press(123)
                need(m.current?.id == parent.id && m.matches.count == 11)
                // Held keys select every row but read only the last one.
                for _ in 0..<4 { await press(125, repeating: true) }
                need(m.current?.id == m.matches[4].id)
                await settle()
                need(m.current?.id == m.matches[4].id && m.preview?.messages?.isEmpty == false)
                for _ in 0..<20 { await press(125, repeating: true) }
                await settle()
                need(m.current?.id == m.matches.last?.id)
                try snapshot("nav-last")
                await press(126)
                await settle()
                need(m.current?.id == m.matches[9].id)
                // Changing the project inside the review makes a new plan. A failure closes the sheet and explains.
                let other = m.sandbox.appendingPathComponent("Compass")
                try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
                m.select(parent)
                await settle()
                m.review()
                await settle()
                let first = m.destination
                need(m.confirm && first.contains("Aurora"))
                await press(125)
                need(m.current?.id == parent.id)
                m.changeReviewedProject(other.path)
                await settle()
                need(m.confirm && m.project == other.path && m.destination != first && m.destination.contains("Compass"))
                guard let sheet = window.attachedSheet?.contentView, let rep = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds) else { exit(84) }
                sheet.cacheDisplay(in: sheet.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent("nav-review.png"))
                m.apply()
                await settle()
                need(m.result?.saved == m.destination && m.result?.resume?.contains("Compass") == true)
                need(FileManager.default.fileExists(atPath: m.destination) && !FileManager.default.fileExists(atPath: first))
                try snapshot("nav-receipt")
                m.result = nil
                m.review()
                await settle()
                let blocked = m.sandbox.appendingPathComponent(String(repeating: "long", count: 55))
                try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
                m.changeReviewedProject(blocked.path)
                while m.busy { try? await Task.sleep(nanoseconds: 50_000_000) }
                try? await Task.sleep(nanoseconds: 700_000_000)
                need(!m.confirm && m.error != nil && window.attachedSheet != nil)
                m.error = nil
                await settle()
                // A Skill without extra files uses the full width. Arrow keys work here as well.
                m.switchMode(true)
                await settle()
                m.changePair("claude", "codex")
                await settle()
                guard let plain = m.entries.first(where: { !$0.managed }) else { exit(85) }
                m.select(plain)
                await settle()
                try snapshot("nav-skill")
                let before = m.current?.id
                await press(125)
                await settle()
                need(m.current?.id != before)
                print("Keyboard, task batches, stable counts, project change, receipt and failure alert OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-batch") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(86) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(87) }
                let fm = FileManager.default
                @MainActor func sheet(_ name: String) throws -> NSWindow {
                    guard let sheet = window.attachedSheet, let view = sheet.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(88) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(name + ".png"))
                    return sheet
                }
                m.setLanguage("zh-Hans")
                m.source = "codex"
                try m.seed()
                print("Output", m.sandbox.path)
                window.setContentSize(NSSize(width: 1160, height: 765))
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                m.changePair("codex", "claude")
                await settle()
                let ready = m.matches.filter { $0.status == "ready" }
                guard ready.count == 5, let row = m.matches.firstIndex(where: { $0.id == ready[0].id }) else { print(ready.count); exit(89) }
                need(m.chosen.isEmpty && m.transferTitle == "复制此 Skill 到 Claude Code")
                // A real click on the box checks the row without changing what is being read.
                let reading = m.current?.id
                await click(window, right: 1160 - 30, y: 214 + CGFloat(row) * 40)
                need(m.chosen.map(\.id) == [ready[0].id] && m.current?.id == reading)
                if let exists = m.matches.first(where: { $0.status == "exists" }) { m.toggleChosen(exists); need(m.chosen.count == 1) }
                m.toggleChosen(ready[2], range: true)
                need(m.chosen.count == 3 && m.transferTitle == "复制选中的 3 个到 Claude Code")
                m.query = ready[4].title
                m.chooseAll()
                m.query = ""
                need(m.chosen.count == 4 && m.canChooseMore)
                m.chooseAll()
                need(m.chosen.count == 5 && !m.canChooseMore)
                // Correcting the destination keeps every check. Items that are not needed there come back later.
                m.query = "e"
                m.changePair("codex", "opencode")
                await settle()
                need(m.query == "e" && m.checked.count == 5 && m.chosen.count == 3 && m.unavailableChoices == 2)
                m.query = ""
                try snapshot("batch-target-changed")
                m.changePair("codex", "claude")
                await settle()
                need(m.chosen.count == 5 && m.unavailableChoices == 0)
                await settle()
                try snapshot("batch-selected")
                // Cancel writes nothing and keeps the selection.
                await click(window, right: 134, y: 27)
                need(m.confirm && m.batch?.ready == 5)
                m.confirm = false
                await settle()
                need(m.batch == nil && m.chosen.count == 5 && ready.allSatisfy { !fm.fileExists(atPath: m.root("claude") + "/" + $0.title) })
                // After the review one source changes and one destination appears. Both must be refused, the rest copied.
                m.review()
                await settle()
                let edited = URL(fileURLWithPath: ready[1].path).appendingPathComponent("SKILL.md")
                try Data("# Changed after review".utf8).write(to: edited)
                let taken = URL(fileURLWithPath: m.root("claude")).appendingPathComponent(ready[3].title)
                try fm.createDirectory(at: taken, withIntermediateDirectories: true)
                try Data("mine".utf8).write(to: taken.appendingPathComponent("SKILL.md"))
                need(m.batch?.risky == true && m.batch?.canApply == false)
                m.applyBatch()
                need(m.batch?.phase == .review)
                m.batch?.accept = true
                let review = try sheet("batch-review")
                await click(review, right: 75, y: review.contentView!.bounds.height - 41)
                await settle()
                guard let states = m.batch?.items.map(\.state) else { exit(90) }
                need(m.confirm && m.batch?.phase == .done && m.batch?.copied == 3)
                for i in [1, 3] { if case .failed = states[i] {} else { need(false) } }
                need(try String(contentsOf: taken.appendingPathComponent("SKILL.md"), encoding: .utf8) == "mine")
                for i in [0, 2, 4] {
                    need(fm.contentsEqual(atPath: ready[i].path, andPath: m.root("claude") + "/" + ready[i].title))
                }
                need(!fm.fileExists(atPath: m.root("claude") + "/" + ready[1].title))
                let done = try sheet("batch-done")
                await click(done, right: 55, y: done.contentView!.bounds.height - 41)
                need(!m.confirm && m.batch == nil && m.chosen.map(\.id) == [ready[1].id] && m.unavailableChoices == 1)
                m.toggleChosen(m.entries.first { $0.id == ready[3].id }!)
                need(m.unavailableChoices == 0)
                // The one that changed can be copied straight away after a new review.
                m.review()
                await settle()
                if m.batch?.risky == true { m.batch?.accept = true }
                m.applyBatch()
                await settle()
                need(m.batch?.copied == 1 && fm.contentsEqual(atPath: ready[1].path, andPath: m.root("claude") + "/" + ready[1].title))
                m.confirm = false
                await settle()
                need(m.chosen.isEmpty)
                // Two folders that declare one name: only the first is copied. Stop keeps finished work.
                for n in 1...6 {
                    let folder = m.sandbox.appendingPathComponent(".codex/skills/batch-\(n)")
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    try Data("---\nname: \(n == 2 ? "batch-1" : "batch-\(n)")\n---\n# Batch".utf8).write(to: folder.appendingPathComponent("SKILL.md"))
                }
                m.rescan()
                await settle()
                m.chooseAll()
                need(m.chosen.count == 6)
                m.theme = "light"
                m.setLanguage("en")
                window.setContentSize(NSSize(width: 950, height: 680))
                await settle()
                need(m.transferTitle == "Copy 6 Selected to Claude Code")
                try snapshot("batch-small-en")
                m.review()
                await settle()
                need(m.batch?.ready == 5)
                _ = try sheet("batch-review-en")
                m.applyBatch()
                m.batch?.stopping = true
                await settle()
                need(m.batch?.phase == .done && m.batch!.copied < 5 && m.batch!.copied + m.batch!.ready == 5)
                m.confirm = false
                await settle()
                m.changePair("claude", "codex")
                await settle()
                need(m.checked.isEmpty && m.transferTitle.hasPrefix("Copy Skill to"))
                print("Batch selection, review, cancel, partial failure, retry, duplicate names and stop OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-voice") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(92) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(93) }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                print("Output", m.sandbox.path)
                let request = "先把标题完全匹配的结果排在最前面，然后测试一下断网的情况。"
                let raw = "<realtime_delegation>\n  <source>transcript_tail_flush</source>\n  <input>\(request)</input>\n  <transcript_delta>user: 我想改一下搜索结果的顺序。\nassistant: 好的，你想怎么排？\nuser: \(request)</transcript_delta>\n</realtime_delegation>"
                need(VoiceNote(raw)?.transcript.count == 3 && VoiceNote(raw)?.request == request)
                for other in ["plain", "<input>x</input>", "Explain <realtime_delegation> tags", "<realtime_delegation>x</realtime_delegation>",
                              "<realtime_delegation><input></input></realtime_delegation>", raw + " more"] { need(VoiceNote(other) == nil) }
                var rows: [[String: Any]] = [["type":"session_meta","payload":["cwd":"/demo/Aurora","source":"vscode"]]]
                func message(_ role: String, _ content: Any, _ minute: Int) {
                    rows.append(["type":"response_item","timestamp":"2026-12-26T09:0\(minute):00Z","payload":["type":"message","role":role,"content":content]])
                }
                message("user", raw, 1)
                for (role, text) in [("user", "我想改一下搜索结果的顺序。"), ("assistant", "好的，你想怎么排？"), ("user", request)] {
                    rows.append(["type":"realtime_item","payload":["type":"transcript_segment","role":role,"text":text]])
                }
                message("assistant", "已调整排序，断网时也能正常返回结果。", 2)
                message("user", [["type":"input_text","text":"再看一下这张截图。"], ["type":"input_image","image_url":"data:"]], 3)
                message("assistant", "截图里的顺序是对的。", 4)
                for _ in 0..<12 { rows.append(["type":"response_item","payload":["type":"function_call","name":"shell"]]) }
                let file = m.sandbox.appendingPathComponent(".codex/sessions/2026/12/01/rollout-voice.jsonl")
                let body = try rows.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n")
                try body.write(to: file, atomically: true, encoding: .utf8)
                window.setContentSize(NSSize(width: 1160, height: 765))
                m.refresh()
                await settle()
                m.select(m.entries.first { $0.path == file.path }!)
                await settle()
                need(m.current?.title == request && m.preview?.messages?.first?.text == raw && m.preview?.partial == false)
                need(m.preview?.omitted?["media"] == 1 && m.preview?.omitted?["tool"] == 12 && m.preview?.omitted?["voice"] == nil)
                try snapshot("voice-collapsed")
                m.toggleTranscript(0)
                await settle()
                try snapshot("voice-expanded")
                // The link opens the summary, which is a separate window.
                await click(window, right: 1160 - 256 - 180, y: 160)
                guard let panel = NSApp.windows.first(where: { $0.isVisible && $0 !== window && $0.frame.width > 300 && $0.frame.width < 360 })?.contentView,
                      let rep = panel.bitmapImageRepForCachingDisplay(in: panel.bounds) else { print(NSApp.windows.map { $0.frame }); exit(94) }
                panel.cacheDisplay(in: panel.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent("voice-summary.png"))
                await click(window, right: 300, y: 90)
                m.theme = "light"
                m.setLanguage("en")
                window.setContentSize(NSSize(width: 950, height: 680))
                await settle()
                m.toggleTranscript(0)
                await settle()
                try snapshot("voice-small-en")
                // The converted session keeps the original text and is shown the same way.
                m.review()
                await settle()
                m.apply()
                await settle()
                guard let saved = m.result?.saved else { exit(95) }
                m.rescan()
                await settle()
                m.select(m.entries.first { $0.path == saved }!)
                await settle()
                need(m.preview?.messages?.first?.text == raw && m.preview?.messages?.first?.voice?.transcript.count == 3 && m.current?.title == request)
                print("Voice parsing, transcript, summary, titles and unchanged transfer OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-folder") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line, m.error ?? ""); exit(120) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(121) }
                let fm = FileManager.default
                @MainActor func sheet(_ name: String) throws {
                    guard let view = window.attachedSheet?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(122) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(name + ".png"))
                }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "claude"
                try m.seed()
                print("Output", m.sandbox.path)
                // A reply that starts with its reasoning, and one without a recorded folder.
                let file = m.sandbox.appendingPathComponent(".claude/projects/demo/rollout-1.jsonl")
                let reply: [String: Any] = ["type": "assistant", "cwd": "/demo/Compass", "timestamp": "2026-12-01T10:05:00Z", "message": ["role": "assistant", "content":
                    "<think>先看目录结构，再读 `package.json`。\n\n- 是否有 requirements.txt\n- 是否有 Cargo.toml</think>\n\n这是一个 **Swift** 项目。"]]
                try (Data(contentsOf: file) + JSONSerialization.data(withJSONObject: reply) + Data("\n".utf8)).write(to: file)
                let bare = m.sandbox.appendingPathComponent(".claude/projects/demo/rollout-2.jsonl")
                try Data(String(contentsOf: bare, encoding: .utf8).replacingOccurrences(of: "\"cwd\":", with: "\"old\":").utf8).write(to: bare)
                window.setContentSize(NSSize(width: 1160, height: 765))
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                m.refresh()
                await settle()
                m.select(m.entries.first { $0.path == file.path }!)
                await settle()
                let last = m.preview!.messages!.count - 1
                need(m.preview?.messages?[last].text == "这是一个 **Swift** 项目。" && m.preview?.messages?[last].thinking?.hasPrefix("先看") == true)
                need(!m.folderMissing && m.expandedThoughts.isEmpty)
                try snapshot("thinking-closed")
                m.toggleThought(last)
                await settle()
                try snapshot("thinking-open")
                // The original folder is gone. Explain, allow cancelling, then continue with another folder.
                let aurora = m.sandbox.appendingPathComponent("Aurora"), compass = m.sandbox.appendingPathComponent("Compass")
                try fm.moveItem(at: aurora, to: m.sandbox.appendingPathComponent("Away"))
                try fm.createDirectory(at: compass, withIntermediateDirectories: false)
                m.toggleThought(last)
                m.review()
                await settle()
                need(m.askFolder && !m.confirm && m.folderMissing && m.filtersLocked)
                try sheet("folder-missing")
                try snapshot("folder-header")
                m.review()
                need(!m.confirm)
                m.askFolder = false
                await settle()
                need(!m.confirm && window.attachedSheet == nil && m.current?.path == file.path)
                m.select(m.entries.first { $0.path == bare.path }!)
                await settle()
                m.review()
                await settle()
                need(m.askFolder && m.preview?.cwd?.isEmpty != false)
                m.setLanguage("en")
                await settle()
                m.askFolder = true
                await settle()
                try sheet("folder-unknown-en")
                m.askFolder = false
                await settle()
                m.setLanguage("zh-Hans")
                await settle()
                m.select(m.entries.first { $0.path == file.path }!)
                await settle()
                m.useProject(compass.path)
                m.review()
                await settle()
                need(m.confirm && !m.askFolder && m.project == compass.path)
                m.apply()
                await settle()
                need(m.result?.sid != nil)
                let written = try String(contentsOf: URL(fileURLWithPath: m.result!.saved!), encoding: .utf8)
                need(!written.contains("先看目录"))
                m.theme = "light"
                window.setContentSize(NSSize(width: 950, height: 680))
                await settle()
                try snapshot("folder-small")
                print("Reasoning blocks, original folder, explanation, cancel and import OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-opencode") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line, m.error ?? ""); exit(110) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(111) }
                let fm = FileManager.default
                @MainActor func sheet(_ name: String) throws {
                    guard let view = window.attachedSheet?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(112) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(name + ".png"))
                }
                @MainActor func popover(_ name: String) async throws {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard let view = NSApp.windows.first(where: { $0.isVisible && String(describing: type(of: $0)).contains("Popover") })?.contentView,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(113) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(name + ".png"))
                }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                print("Output", m.sandbox.path)
                // A stand-in command, so the test neither needs nor touches the real client.
                let script = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("tests/fake_opencode.py")
                let bin = m.sandbox.appendingPathComponent(".opencode/bin")
                try fm.createDirectory(at: bin, withIntermediateDirectories: true)
                let tool = bin.appendingPathComponent("opencode")
                try fm.copyItem(at: script, to: tool)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
                let database = m.sandbox.appendingPathComponent(".local/share/opencode/opencode.db").path
                let seeding = Process()
                seeding.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                seeding.arguments = ["-B", script.path, "seed", database, m.sandbox.appendingPathComponent("Aurora").path]
                try seeding.run()
                seeding.waitUntilExit()
                need(seeding.terminationStatus == 0)
                window.setContentSize(NSSize(width: 1160, height: 765))
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                m.refresh()
                await settle()
                m.clearSessionSelection()
                need(m.installations.first { $0.id == "opencode" }?.state == "installed")
                let own = m.entries.filter { $0.client == "opencode" }
                need(own.count == 2 && m.matches.count == 11 && own.allSatisfy { $0.date > 0 })
                guard let parent = m.matches.first(where: { $0.client == "opencode" }) else { exit(114) }
                need(parent.title == "给搜索加上模糊匹配" && parent.section == "Aurora" && parent.childCount == 1 && parent.status == "ready")
                m.toggleChildren(parent)
                need(m.matches.count == 12)
                // OpenCode to Claude Code by default, then to Codex.
                m.select(parent)
                await settle()
                let talk = m.preview!.messages!.map { $0.role + $0.text }
                need(talk.count == 4 && m.target == "claude" && m.transferTitle == "导入会话到 Claude Code" && m.routeChoices == ["codex", "claude"])
                try snapshot("opencode-session")
                m.openedPicker = "target"
                try await popover("opencode-targets")
                m.openedPicker = nil
                m.setSessionTarget("opencode")
                need(m.target == "claude")
                for client in ["claude", "codex"] {
                    m.setSessionTarget(client)
                    need(m.target == client)
                    m.review()
                    await settle()
                    need(m.confirm && m.destination.hasPrefix(m.sandbox.path + "/." + client))
                    if client == "codex" { try sheet("opencode-review") }
                    m.apply()
                    await settle()
                    need(m.result?.sid != nil && m.result?.resume?.contains(client) == true)
                    let saved = m.result!.saved!
                    m.rescan()
                    await settle()
                    m.select(m.entries.first { $0.path == saved }!)
                    await settle()
                    need(m.preview?.messages?.map { $0.role + $0.text } == talk && m.source == client)
                    m.select(m.entries.first { $0.id == parent.id }!)
                    await settle()
                }
                // One Codex session into OpenCode, read back from its database.
                m.select(m.entries.first { $0.client == "codex" && $0.path.hasSuffix("rollout-0.jsonl") }!)
                await settle()
                let original = m.preview!.messages!.map { $0.role + $0.text }
                m.setSessionTarget("opencode")
                need(m.transferTitle == "导入会话到 OpenCode")
                m.review()
                await settle()
                need(m.confirm && m.destination.hasPrefix(database + "/ses_"))
                try sheet("opencode-import")
                m.apply()
                await settle()
                need(m.result?.resume?.contains("opencode --session ses_") == true)
                try snapshot("opencode-receipt")
                let landed = m.result!.saved!
                m.rescan()
                await settle()
                m.select(m.entries.first { $0.path == landed }!)
                await settle()
                need(m.preview?.messages?.map { $0.role + $0.text } == original && m.current?.title == "优化搜索结果的排序")
                // Two sources can share a destination. Only a client that is not among them is offered.
                m.clearSessionSelection()
                let picks = ["codex", "claude"].map { c in m.matches.first { $0.client == c && $0.path.hasSuffix("rollout-1.jsonl") }! }
                picks.forEach { m.toggleChosen($0) }
                need(m.routeSources == ["codex", "claude"] && m.routeTarget == nil && m.routeChoices == ["opencode"] && m.transferTitle == "导入选中的 2 个会话")
                await settle()
                try snapshot("opencode-mixed")
                m.setSessionTarget("opencode")
                need(m.transferTitle == "导入选中的 2 个到 OpenCode")
                m.toggleChosen(m.entries.first { $0.id == parent.id }!)
                need(m.routeChoices.isEmpty)
                m.toggleChosen(m.entries.first { $0.id == parent.id }!)
                m.review()
                await settle()
                need(m.batch?.ready == 2)
                m.applyBatch()
                await settle()
                try sheet("opencode-batch")
                need(m.batch?.copied == 2 && m.batch!.items.allSatisfy { $0.target == "opencode" && $0.resume?.contains("ses_") == true })
                m.confirm = false
                await settle()
                need(m.entries.filter { $0.client == "opencode" }.count == 5)
                // A missing command and a damaged database are explained and hide nothing else.
                try fm.removeItem(at: tool)
                m.select(m.entries.first { $0.id == picks[0].id }!)
                await settle()
                m.review()
                for _ in 0..<60 where m.busy { try? await Task.sleep(nanoseconds: 50_000_000) }
                need(!m.confirm && m.error?.contains("没有找到 OpenCode") == true)
                m.error = nil
                try Data("damaged".utf8).write(to: URL(fileURLWithPath: database))
                m.rescan()
                for _ in 0..<60 where m.busy { try? await Task.sleep(nanoseconds: 50_000_000) }
                need(m.error?.contains("OpenCode") == true && m.entries.count == 12)
                m.error = nil
                m.theme = "light"
                m.setLanguage("en")
                window.setContentSize(NSSize(width: 950, height: 680))
                await settle()
                try snapshot("opencode-small-en")
                print("OpenCode library, tasks, three-way targets, import, readback, batch and errors OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-multi") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(96) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(97) }
                let fm = FileManager.default
                @MainActor func sheet(_ name: String) throws -> NSWindow {
                    guard let sheet = window.attachedSheet, let view = sheet.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(98) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(name + ".png"))
                    return sheet
                }
                func files() -> Set<String> {
                    Set([".codex/sessions", ".claude/projects"].flatMap { base in
                        (fm.enumerator(atPath: m.sandbox.appendingPathComponent(base).path)?.compactMap { $0 as? String } ?? [])
                            .filter { $0.hasSuffix(".jsonl") }.map { base + "/" + $0 } })
                }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                print("Output", m.sandbox.path)
                // One session with a damaged line needs an explicit confirmation.
                let damaged = m.sandbox.appendingPathComponent(".codex/sessions/2026/12/01/rollout-1.jsonl")
                try (Data(contentsOf: damaged) + Data("broken\n".utf8)).write(to: damaged)
                window.setContentSize(NSSize(width: 1160, height: 765))
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                m.refresh()
                await settle()
                m.clearSessionSelection()
                await settle()
                let start = files()
                let rows = m.matches
                need(rows.count == 10 && m.chosen.isEmpty)
                // A real click checks the first row and opens nothing.
                await click(window, right: 1160 - 28, y: 250)
                need(m.chosen.map(\.id) == [rows[0].id] && m.current == nil)
                need(m.transferTitle == "导入选中的 1 个到 " + (rows[0].client == "codex" ? "Claude Code" : "Codex"))
                m.clearChosen()
                let claude = rows.filter { $0.client == "claude" }, codex = rows.filter { $0.client == "codex" }
                for item in [claude[0], claude[1], codex[0]] { m.toggleChosen(item) }
                m.toggleChosen(codex.first { $0.path == damaged.path }!)
                need(m.chosen.count == 4 && m.routeTarget == nil && m.transferTitle == "导入选中的 4 个会话")
                // Checks survive filters, the other page and a reload.
                m.sourceFilter = "claude"
                m.switchMode(true)
                await settle()
                need(m.chosen.isEmpty)
                m.switchMode(false)
                await settle()
                m.sourceFilter = "all"
                m.rescan()
                await settle()
                need(m.chosen.count == 4)
                try snapshot("multi-selected")
                await click(window, right: 134, y: 27)
                need(m.confirm && m.batch?.ready == 4 && m.batch?.partial == 1 && m.batch?.canApply == false)
                m.applyBatch()
                need(m.batch?.phase == .review)
                _ = try sheet("multi-review")
                m.confirm = false
                await settle()
                need(files() == start && m.chosen.count == 4 && m.batch == nil)
                // Without the original project nothing is ready until one is chosen.
                let aurora = m.sandbox.appendingPathComponent("Aurora"), away = m.sandbox.appendingPathComponent("Away")
                let compass = m.sandbox.appendingPathComponent("Compass")
                try fm.createDirectory(at: compass, withIntermediateDirectories: false)
                try fm.moveItem(at: aurora, to: away)
                m.review()
                await settle()
                need(m.batch?.homeless.count == 4 && m.batch?.ready == 0 && m.batch?.canApply == false)
                _ = try sheet("multi-no-project")
                m.setBatchProject(Array(m.batch!.homeless.dropLast()), compass.path)
                await settle()
                need(m.batch?.ready == 3 && m.batch?.homeless.count == 1)
                m.setBatchProject(m.batch!.homeless, compass.path)
                await settle()
                need(m.batch?.ready == 4 && m.batch!.items.allSatisfy { $0.project == compass.path })
                try fm.moveItem(at: away, to: aurora)
                // One source changes after the review. The other three are imported and read back intact.
                m.batch?.accept = true
                let items = m.batch!.items
                guard let grown = items.firstIndex(where: { !$0.partial }) else { exit(99) }
                let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: items[grown].entry.path))
                try handle.seekToEnd()
                try handle.write(contentsOf: Data("\n".utf8))
                try handle.close()
                let review = window.attachedSheet!
                await settle()
                await click(review, right: 75, y: review.contentView!.bounds.height - 41)
                await settle()
                guard let done = m.batch, done.phase == .done else { exit(100) }
                need(done.copied == 3 && files().subtracting(start).count == 3 && start.isSubset(of: files()))
                if case .failed = done.items[grown].state {} else { need(false) }
                need(done.items.filter { $0.state == .copied }.allSatisfy { $0.resume?.contains("Compass") == true })
                need(Set(done.items.compactMap(\.resume)).count == 3)
                _ = try sheet("multi-done")
                m.confirm = false
                await settle()
                need(m.chosen.map(\.id) == [items[grown].id])
                for (n, item) in done.items.enumerated() where n != grown {
                    m.select(m.entries.first { $0.id == item.id }!)
                    await settle()
                    let original = m.preview!.messages!.map { $0.role + $0.text }
                    guard let copy = m.entries.first(where: { $0.path == item.destination }) else { exit(101) }
                    need(copy.client != item.entry.client)
                    m.select(copy)
                    await settle()
                    need(m.preview?.messages?.map { $0.role + $0.text } == original)
                }
                // The changed one works after a fresh review.
                m.review()
                await settle()
                need(m.batch?.ready == 1)
                m.applyBatch()
                await settle()
                need(m.batch?.copied == 1 && files().subtracting(start).count == 4)
                m.confirm = false
                await settle()
                need(m.chosen.isEmpty && m.checked.isEmpty)
                m.theme = "light"
                m.setLanguage("en")
                window.setContentSize(NSSize(width: 950, height: 680))
                m.sourceFilter = "codex"
                await settle()
                m.chooseAll()
                need(m.chosen.count == 7 && m.routeSources == ["codex"] && m.transferTitle == "Import 7 Selected to Claude Code")
                await settle()
                try snapshot("multi-small-en")
                m.review()
                await settle()
                _ = try sheet("multi-review-en")
                m.batch?.accept = true
                m.applyBatch()
                m.batch?.stopping = true
                await settle()
                need(m.batch?.phase == .done && m.batch!.copied < 7 && m.batch!.copied + m.batch!.ready == 7)
                m.confirm = false
                await settle()
                print("Mixed directions, checks, projects, omissions, partial failure, readback and stop OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-guide") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(102) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(103) }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                print("Output", m.sandbox.path)
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                m.refresh()
                await settle()
                // Leaving a forced appearance must follow the system again in every window.
                let system = NSAppearance.Name(UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? NSAppearance.Name.darkAqua.rawValue : NSAppearance.Name.aqua.rawValue)
                func shown(_ w: NSWindow) -> NSAppearance.Name? { w.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) }
                let comma = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43)!
                need(NSApp.mainMenu?.performKeyEquivalent(with: comma) == true)
                await settle()
                guard let settings = NSApp.windows.first(where: { $0.isVisible && abs($0.frame.width - 544) < 5 }) else { exit(104) }
                for (theme, expected) in [("light", NSAppearance.Name.aqua), ("system", system), ("dark", .darkAqua), ("system", system), ("light", .aqua), ("system", system)] {
                    m.theme = theme
                    await settle()
                    print("Theme", theme, shown(window)?.rawValue ?? "-", shown(settings)?.rawValue ?? "-")
                    need(shown(window) == expected && shown(settings) == expected)
                }
                settings.close()
                await settle()
                let shots = FileManager.default.temporaryDirectory.appendingPathComponent("Relay-tour-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: false)
                print("Shots", shots.path)
                let name = "local.rah.Relay.guide-test", defaults = UserDefaults(suiteName: name)!
                defaults.removePersistentDomain(forName: name)
                need(Welcome.due(defaults))
                defaults.set(true, forKey: Welcome.key)
                need(!Welcome.due(defaults))
                defaults.removePersistentDomain(forName: name)
                @MainActor func save(_ view: NSView?, _ name: String) throws {
                    guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(105) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: shots.appendingPathComponent(name + ".png"))
                }
                // Wait for a stage and, in the main window, for its target.
                @MainActor func reach(_ stage: TourStage, _ line: Int = #line) async {
                    let sheet = [.confirm, .confirmCopy, .copied].contains(stage)
                    for _ in 0..<160 {
                        if m.tourStage == stage && !m.busy && (sheet ? window.attachedSheet != nil : stage == .finish || !m.tourTargets.isEmpty) { break }
                        try? await Task.sleep(nanoseconds: 50_000_000)
                    }
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    if m.tourStage != stage { print("Stage", String(describing: m.tourStage), "expected", stage) }
                    need(m.tourStage == stage, line)
                }
                @MainActor func hit(_ rect: CGRect) async {
                    await click(window, right: window.contentView!.bounds.width - rect.midX, y: rect.midY)
                }
                // With a throwaway home folder, also check that the tour returns from the demo to the real library.
                let real = NSHomeDirectory().contains("/relay-tour-home")
                let list = real ? [("dark", "zh-Hans", 1160, false)] : [("dark", "zh-Hans", 1160, true), ("light", "en", 950, true)]
                for (theme, language, width, practice) in list {
                    m.theme = theme
                    m.setLanguage(language)
                    window.setContentSize(NSSize(width: width, height: width == 950 ? 640 : 765))
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    if !practice {
                        m.toggleDemo()
                        while m.busy { try? await Task.sleep(nanoseconds: 50_000_000) }
                        need(!m.demo && m.entries.isEmpty)
                    }
                    m.openGuide()
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    try save(window.attachedSheet?.contentView, "tour-\(language)-0")
                    let splash = window.attachedSheet!
                    m.startTour()
                    await reach(.pick)
                    need(!m.guide && !splash.isVisible && m.demo && m.touring && m.current == nil && m.chosen.isEmpty)
                    try save(window.contentView, "tour-\(language)-1")
                    // Clicks outside the highlighted control do nothing.
                    need(language != "en" || m.matches.allSatisfy { $0.title.allSatisfy(\.isASCII) })
                    let row = m.tourTargets[0]
                    await hit(row.offsetBy(dx: 0, dy: row.height * 2))
                    await click(window, right: CGFloat(width) - 160, y: 87)
                    need(m.tourStage == .pick && m.current == nil && !m.skill)
                    await hit(row)
                    await reach(.bring)
                    try save(window.contentView, "tour-\(language)-2")
                    await hit(m.tourTargets[0])
                    await reach(.confirm)
                    // Cancelling returns to the previous step.
                    m.confirm = false
                    await reach(.bring)
                    await hit(m.tourTargets[0])
                    await reach(.confirm)
                    try save(window.attachedSheet?.contentView, "tour-\(language)-3")
                    await click(window.attachedSheet!, right: 65, y: window.attachedSheet!.contentView!.bounds.height - 41)
                    await reach(.resume)
                    try save(window.contentView, "tour-\(language)-4")
                    // Same effect as the button, without touching the clipboard of whoever runs this test.
                    m.tourCopiedCommand()
                    await reach(.openSkills)
                    try save(window.contentView, "tour-\(language)-5")
                    await hit(m.tourTargets[0])
                    await reach(.check)
                    need(m.skill && m.tourTargets.count == 3)
                    try save(window.contentView, "tour-\(language)-6")
                    let boxes = m.tourTargets
                    // The box and the row itself both count here.
                    await click(window, right: CGFloat(width) - 30, y: boxes[0].midY)
                    need(m.chosen.count == 1)
                    need(m.tourStage == .check)
                    await hit(boxes[1])
                    await reach(.copy)
                    try save(window.contentView, "tour-\(language)-7")
                    await hit(m.tourTargets[0])
                    await reach(.confirmCopy)
                    try save(window.attachedSheet?.contentView, "tour-\(language)-8")
                    await click(window.attachedSheet!, right: 75, y: window.attachedSheet!.contentView!.bounds.height - 41)
                    await reach(.copied)
                    try save(window.attachedSheet?.contentView, "tour-\(language)-9")
                    await click(window.attachedSheet!, right: 55, y: window.attachedSheet!.contentView!.bounds.height - 41)
                    await reach(.finish)
                    try save(window.contentView, "tour-\(language)-10")
                    m.endTour()
                    while m.touring || m.busy { try? await Task.sleep(nanoseconds: 50_000_000) }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    need(m.demo == practice && !m.skill && m.tourStage == nil && m.result == nil && m.checked.isEmpty && m.error == nil)
                    if !practice { need(m.entries.isEmpty && !FileManager.default.fileExists(atPath: m.sandbox.path)) }
                }
                if real { print("Tour returns to the real library OK"); exit(0) }
                // Leaving halfway restores the page, the checks and the search that were there before.
                m.refresh()
                await settle()
                m.toggleChosen(m.matches[1])
                m.query = m.matches[1].title
                let kept = m.checked
                m.startTour()
                await reach(.pick)
                m.endTour()
                while m.touring || m.busy { try? await Task.sleep(nanoseconds: 50_000_000) }
                need(m.checked == kept && !m.query.isEmpty && !m.skill)
                print("Appearance reset, splash, guided tour, blocked clicks, cancel, exit and restore OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-approvals") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(64) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(62) }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                print("Output", m.sandbox.path)
                let dir = m.sandbox.appendingPathComponent(".codex/sessions/2026/12/01")
                func json(_ value: Any) throws -> String {
                    String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
                }
                func message(_ role: String, _ value: [String: Any], _ minute: Int) throws -> [String: Any] {
                    var blocks: [[String:String]] = []
                    if role == "user" {
                        blocks = [["type":"input_text", "text":"SYNTHETIC_CONTEXT"], ["type":"input_text","text":"Planned action JSON:"]]
                    }
                    blocks.append(["type": role == "user" ? "input_text" : "output_text", "text":try json(value)])
                    return ["type":"response_item", "timestamp":String(format:"2026-12-23T08:%02d:10Z", minute),
                            "payload":["role":role, "type":"message", "content":blocks]]
                }
                let meta: [String: Any] = ["type":"session_meta","payload":["source":["subagent":["other":"guardian"]],"cwd":"/demo/Aurora"]]
                let rows: [[String:Any]] = try [
                    meta,
                    message("user", ["command":"swift test --filter SearchTests"], 1),
                    message("assistant", ["outcome":"pending-v2"], 1),
                    message("user", ["tool":"shell","description":"在临时工作区生成发布预览","arguments":json(["command":"swift run Preview --output ./build/preview"])], 2),
                    message("assistant", ["result":json(["outcome":"deny","risk_level":"medium","rationale":"输出目录不在当前允许的写入范围内。"])], 2),
                    message("user", ["tool":"shell","justification":"检查本地索引文件的结构","command":["python3","scripts/check_index.py","--project","Aurora","--format","summary"]], 3),
                    message("assistant", ["outcome":"allow","risk_level":"low","rationale":"操作仅读取项目文件，不会写入数据或访问网络。"], 3)
                ]
                try (rows.map { try json($0) }.joined(separator:"\n") + "\n").write(to: dir.appendingPathComponent("rollout-approval.jsonl"), atomically: true, encoding: .utf8)
                try (json(meta) + "\n" + json(message("user", ["command":String(repeating:"sample ", count:100)], 4))).write(to: dir.appendingPathComponent("rollout-incomplete.jsonl"), atomically:true, encoding:.utf8)
                let ordinary = #"{"type":"response_item","payload":{"type":"message","role":"user","content":"Guardian Review"}}"#
                try ordinary.write(to: dir.appendingPathComponent("rollout-same.jsonl"), atomically:true, encoding:.utf8)
                window.setContentSize(NSSize(width: 1220, height: 810))
                m.refresh()
                await settle()
                need(m.entries.count == 13 && m.matches.count == 11 && !m.matches.contains { $0.approval == true })
                m.query = "Guardian Review"
                need(m.matches.count == 1 && m.matches[0].title == "Guardian Review")
                m.recordTypes.insert(.approval)
                need(m.matches.count == 3)
                m.recordTypes = [.approval]
                m.sourceFilter = "claude"
                need(m.noMatches)
                m.sourceFilter = "codex"
                m.sessionFilter = "ready"
                need(m.noMatches)
                m.sessionFilter = "blocked"
                need(m.matches.count == 2)
                m.newestFirst = false
                need(m.matches.first?.path.hasSuffix("rollout-approval.jsonl") == true)
                need(m.matches[0].displayTitle == "检查本地索引文件的结构" && m.matches[1].displayTitle.hasPrefix("sample sample"))
                m.query = ""
                m.select(m.matches[0])
                await settle()
                need(m.viewingApproval && !m.possible && m.preview?.messages == nil && m.preview?.approvals?.count == 3)
                need(m.preview?.approvals?.last?.risk == "low" && m.preview?.approvals?[1].outcome == "deny")
                m.review()
                need(!m.confirm && m.destination.isEmpty)
                try snapshot("approvals-dark")
                await click(window, right: 1155, y: 169)
                guard let menu = NSApp.windows.first(where: {
                    $0.isVisible && $0.frame.width > 330 && $0.frame.width < 460 && $0.frame.height > 200
                })?.contentView, let rep = menu.bitmapImageRepForCachingDisplay(in: menu.bounds) else {
                    print("filter window missing", NSApp.windows.map { $0.frame.size })
                    exit(65)
                }
                menu.cacheDisplay(in: menu.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent("approval-menu.png"))
                await click(window, right: 400, y: 90)
                m.theme = "light"
                m.setLanguage("en")
                window.setContentSize(NSSize(width: 950, height: 680))
                await settle()
                try snapshot("approvals-small")
                m.select(m.matches[1])
                await settle()
                need(m.preview?.approvals?.first?.outcome == nil)
                try snapshot("approvals-missing")
                m.resetSessionFilters()
                need(m.hiddenSession && !m.possible)
                m.select(m.matches.first { $0.title == "Guardian Review" }!)
                await settle()
                need(m.possible && m.source == "codex" && !m.viewingApproval)
                try snapshot("approvals-ordinary")
                print("Guardian classification, filter intersections, read-only cards and ordinary names OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-settings") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED", line); exit(61) } }
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(62) }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                print("Output", m.sandbox.path)
                let fm = FileManager.default
                let alt = m.sandbox.appendingPathComponent("Codex Home")
                let dest = m.sandbox.appendingPathComponent("Claude Home")
                try fm.copyItem(at: m.sandbox.appendingPathComponent(".codex"), to: alt)
                try fm.createDirectory(at: dest, withIntermediateDirectories: false)
                try Data("invalid\n".utf8).write(to: alt.appendingPathComponent("sessions/2026/12/01/rollout-damaged.jsonl"))
                window.setContentSize(NSSize(width: 1160, height: 765))
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                m.refresh()
                await settle()
                @MainActor func checkChrome() {
                    for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                        guard let button = window.standardWindowButton(kind) else { exit(66) }
                        need(!button.isHiddenOrHasHiddenAncestor && button.convert(button.bounds, to: nil).maxX <= 82)
                    }
                    guard let view = window.contentView else { exit(67) }
                    let point = NSPoint(x: 125, y: view.isFlipped ? 27 : view.bounds.height - 27)
                    let hit = view.hitTest(view.convert(point, to: view.superview))
                    print("Drag hit", String(describing: hit), "controls visible")
                    need(hit is ToolbarDragArea.Handle)
                }
                checkChrome()
                need(m.matches.count == 10)
                m.sourceFilter = "claude"
                m.sessionFilter = "ready"
                m.newestFirst = false
                m.query = "优化搜索"
                need(m.matches.count == 1 && m.hiddenSession && !m.possible)
                m.select(m.matches[0])
                await settle()
                need(m.source == "claude" && m.target == "codex" && m.possible)
                try snapshot("filter-claude")
                m.sessionFilter = "blocked"
                await settle()
                need(m.noMatches && m.hiddenSession && !m.possible)
                try snapshot("filter-empty")
                m.resetSessionFilters()
                need(m.matches.count == 2 && !m.newestFirst && m.query == "优化搜索")
                m.query = ""
                m.newestFirst = true
                need(m.matches.count == 10)
                m.select(m.matches.first { $0.client == "codex" }!)
                m.setLibrary("codex", path: alt.path)
                need(m.current == nil && m.preview == nil && m.destination.isEmpty)
                await settle()
                need(m.entries.count == 11 && m.entries.filter { $0.client == "codex" }.allSatisfy { $0.path.hasPrefix(alt.path + "/") })
                m.sourceFilter = "codex"
                m.sessionFilter = "blocked"
                need(m.matches.count == 1 && m.matches[0].title == "rollout-damaged")
                m.resetSessionFilters()
                m.setLibrary("claude", path: dest.path)
                await settle()
                need(m.entries.count == 6 && m.possible)
                m.review()
                await settle()
                need(m.confirm && m.destination.hasPrefix(dest.path + "/projects/") && m.project == m.sandbox.appendingPathComponent("Aurora").path)
                m.setLibrary("claude", path: nil)
                need(m.roots["claude"] == dest.path)
                m.confirm = false
                await settle()
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43)!
                need(NSApp.mainMenu?.performKeyEquivalent(with: event) == true)
                await settle()
                guard let settings = NSApp.windows.first(where: { $0.isVisible && abs($0.frame.width - 544) < 5 }),
                      let view = settings.contentView else { print("no settings", NSApp.windows.map { $0.frame.size }); exit(63) }
                @MainActor func captureSettings(_ name: String) throws {
                    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(name + ".png"))
                }
                try captureSettings("settings-dark")
                m.setLanguage("en")
                m.theme = "light"
                await settle()
                try captureSettings("settings-light")
                settings.close()
                window.setContentSize(NSSize(width: 950, height: 660))
                m.sourceFilter = "codex"
                m.sessionFilter = "ready"
                await settle()
                need(m.matches.count == 5)
                try snapshot("filter-small")
                m.resetSessionFilters()
                m.switchMode(true)
                await settle()
                if m.source != "codex" { m.changePair("codex", "claude"); await settle() }
                need(m.root("codex") == alt.path + "/skills" && m.root("claude") == dest.path + "/skills")
                need(m.entries.contains { $0.path.hasPrefix(alt.path + "/skills/") })
                need(!m.entries.contains { $0.path.hasPrefix(m.sandbox.path + "/.codex/skills/") })
                checkChrome()
                try snapshot("skills-small")
                m.setLibrary("codex", path: nil)
                await settle()
                need(m.root("codex") == m.sandbox.path + "/.codex/skills" && !m.entries.contains { $0.path.hasPrefix(alt.path) })
                m.setLibrary("claude", path: nil)
                await settle()
                m.switchMode(false)
                await settle()
                need(m.entries.count == 10 && m.roots.isEmpty && m.destination.isEmpty)
                print("Settings shortcut, filters, paths, sheet lock, Skills and reset OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-hover") {
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }),
                      let view = window.contentView else { exit(41) }
                m.setLanguage("zh-Hans")
                m.switchMode(false)
                await settle()
                window.acceptsMouseMovedEvents = true
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                print("Output", m.sandbox.path)
                for width in [1350, 950] {
                    window.setContentSize(NSSize(width: width, height: 700))
                    m.theme = width == 950 ? "light" : "dark"
                    m.changePair(width == 950 ? "claude" : "codex", width == 950 ? "codex" : "claude")
                    await settle()
                    guard let entry = m.entries.first(where: { $0.client == m.source && $0.path.hasSuffix("rollout-0.jsonl") }) else { exit(42) }
                    m.select(entry)
                    await settle()
                    for (name,x,y) in [("default", 100, 110), ("user", width-135, 183),
                                       ("assistant", Int(Double(width)*0.22)+93, 245), ("exit", 100, 110)] {
                        let point = view.convert(NSPoint(x: CGFloat(x), y: view.isFlipped ? CGFloat(y) : view.bounds.height-CGFloat(y)), to: nil)
                        let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
                        NSApp.postEvent(event, atStart: false)
                        await settle()
                        try snapshot("preview-\(width)-\(name)")
                    }
                }
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-mixed") {
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                let root = m.sandbox.appendingPathComponent(".codex/sessions/2026/12/01")
                let markdown = """
                ## 本地索引
                **按消息时间排序**，使用 `lastMessage`。查看 [Swift 文档](https://swift.org/documentation/)。
                - 保留原始文本
                - 跳过内部事件
                ~~~swift
                func titles(_ rows: [Session]) -> [String] {
                    rows.sorted { $0.lastMessage > $1.lastMessage }.map { $0.title } // Keep the full line, including indentation and comments, inside the code block.
                }
                ~~~
                """
                var data = Data()
                for (i, text) in ["请整理会话索引，并给我一个示例。", markdown].enumerated() {
                    let row: [String: Any] = ["type": "response_item", "timestamp": "2026-12-20T12:0\(i):00Z",
                        "cwd": "/demo/Aurora", "payload": ["type": "message", "role": i == 0 ? "user" : "assistant", "content": text]]
                    data.append(try JSONSerialization.data(withJSONObject: row))
                    data.append(10)
                }
                data.append(Data("invalid\n".utf8))
                try data.write(to: root.appendingPathComponent("rollout-markdown.jsonl"))
                try Data("invalid\n".utf8).write(to: root.appendingPathComponent("rollout-damaged.jsonl"))
                m.refresh()
                await settle()
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }),
                      m.matches.count == 12, let first = m.matches.first, first.status == "warning",
                      let second = m.matches.first(where: { $0.client == "claude" }) else { exit(51) }
                print("Output", m.sandbox.path)
                window.setContentSize(NSSize(width: 1210, height: 790))
                await settle()
                await click(window, right: 1100, y: 306)
                guard m.current?.id == second.id, m.source == "claude", m.target == "codex", m.possible else { exit(52) }
                try snapshot("mixed-claude")
                await click(window, right: 1100, y: 245)
                guard m.current?.id == first.id, m.source == "codex" else { exit(59) }
                m.select(second); m.select(first)
                await settle()
                guard m.source == "codex", m.target == "claude", m.preview?.partial == true, m.possible,
                      m.preview?.messages?.last?.text == markdown else { exit(53) }
                m.toggleMessage(1)
                await settle()
                try snapshot("mixed-markdown")
                m.sessionFilter = "ready"
                guard m.matches.count == 11 else { exit(54) }
                m.query = "会话索引"
                guard m.matches.map(\.id) == [first.id] else { exit(55) }
                m.query = ""
                m.newestFirst = false
                guard m.matches.last?.id == first.id else { exit(56) }
                window.setContentSize(NSSize(width: 950, height: 660))
                m.theme = "light"
                m.setLanguage("en")
                await settle()
                try snapshot("mixed-small")
                m.sessionFilter = "blocked"
                guard m.matches.count == 1, let damaged = m.matches.first, damaged.date == 0 else { exit(57) }
                m.select(damaged)
                await settle()
                guard !m.possible else { exit(58) }
                try snapshot("mixed-blocked")
                guard MessageMarkdown.web(URL(string: "https://swift.org/documentation/")!),
                      ["javascript:alert(1)", "file:///tmp/x", "data:text/plain,hi", "https://name@host.example/"].allSatisfy({
                          !MessageMarkdown.web(URL(string: $0)!)
                      }) else { exit(60) }
                print("Mixed search, eligibility, sort, direction, selection and Markdown OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-clicks") {
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                let file = m.sandbox.appendingPathComponent(".codex/sessions/2026/12/01/rollout-0.jsonl")
                var data = try Data(contentsOf: file)
                let long = String(repeating: "离线索引测试🌲", count: 20000)
                let event: [String: Any] = ["type":"event_msg", "payload":["type":"user_message", "message":long]]
                data.append(try JSONSerialization.data(withJSONObject: event))
                data.append(Data("\ninvalid\n".utf8))
                try data.write(to: file)
                m.refresh()
                await settle()
                print(m.sandbox.path)
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(30) }
                try snapshot("before")
                for step in 0...2 {
                    if step == 1 {
                        let export = m.sandbox.appendingPathComponent("export.jsonl")
                        m.result = try await m.request("export", output: export.path)
                        await settle()
                    }
                    await click(window, right: 124, y: step == 0 ? 17 : 27)
                    guard let sheet = window.attachedSheet, m.confirm, m.destination.hasPrefix(m.sandbox.path + "/"),
                          !FileManager.default.fileExists(atPath: m.destination) else { exit(31) }
                    let view = sheet.contentView!
                    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent("review-\(step).png"))
                    let path = m.destination
                    let h = view.bounds.height
                    if step == 1 {
                        await click(sheet, right: view.bounds.width-32, y: h-80)
                        guard m.accept else { exit(32) }
                    }
                    await click(sheet, right: step == 0 ? 122 : 65, y: h-41)
                    guard !m.confirm, window.attachedSheet == nil else { exit(33) }
                    if step == 0 {
                        guard !FileManager.default.fileExists(atPath: path) else { exit(34) }
                        continue
                    }
                    guard m.result?.saved == path else { exit(35) }
                    try snapshot("success-\(step)")
                    let texts = m.preview!.messages!.map(\.text)
                    m.changePair(m.target, m.source)
                    await settle()
                    guard let entry = m.entries.first(where: { $0.path == path }) else { exit(36) }
                    m.select(entry)
                    await settle()
                    guard texts == m.preview?.messages?.map(\.text), texts.last == long else { exit(37) }
                }
                print("Mouse cancel, partial import, reverse and readback OK")
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-flow") {
                func need(_ ok: Bool, _ line: Int = #line) { if !ok { print("FAILED line", line); exit(40) } }
                m.setLanguage("zh-Hans")
                m.skill = false
                m.source = "codex"
                try m.seed()
                m.refresh()
                await settle()
                // The newest click wins even while an earlier preview is still loading.
                let rows = m.entries
                m.select(rows[0]); m.select(rows[2]); m.select(rows[1])
                need(!m.blocking && m.loading)
                await settle()
                need(m.current?.id == rows[1].id && m.preview?.messages?.first?.text == rows[1].title)
                // A session that grows after its preview is reloaded, then planned.
                let before = m.preview!.messages!.count
                let file = try FileHandle(forWritingTo: URL(fileURLWithPath: rows[1].path))
                try file.seekToEnd()
                try file.write(contentsOf: Data("{\"type\":\"response_item\",\"payload\":{\"type\":\"message\",\"role\":\"user\",\"content\":\"new\"}}\n".utf8))
                try file.close()
                m.review()
                await settle()
                need(m.confirm && m.preview?.messages?.count == before + 1)
                m.confirm = false
                await settle()
                // Opening a file from the other client follows its format and survives a reload.
                let outside = m.sandbox.appendingPathComponent("outside.jsonl")
                try Data("{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"opened by hand\"}}\n".utf8).write(to: outside)
                m.open(outside)
                await settle()
                need(m.source == "claude" && m.current?.path == outside.path && m.possible)
                m.query = "outside"
                m.rescan()
                await settle()
                need(m.query == "outside" && m.current?.path == outside.path && m.possible)
                try snapshot("flow-opened")
                // Missing file: a readable error and a retry state, not an unrelated empty page.
                m.query = ""
                try FileManager.default.removeItem(at: outside)
                m.select(m.current!)
                while m.busy { try? await Task.sleep(nanoseconds: 50_000_000) }
                need(m.error != nil && m.unreadable)
                m.error = nil
                await settle()
                try snapshot("flow-unreadable")
                let page = m.sandbox.appendingPathComponent(".claude/skills/markdown-sample")
                try FileManager.default.createDirectory(at: page, withIntermediateDirectories: true)
                try Data("""
                # Sample

                See **the guide** at [Docs](https://example.com/docs) and `code`.

                > Quoted note
                > second line

                - First
                  - Nested item
                    1. Deeper

                ````markdown
                ```
                inner
                ```
                ````

                After the fence.
                """.utf8).write(to: page.appendingPathComponent("SKILL.md"))
                m.switchMode(true)
                await settle()
                need(m.source == "claude" || m.source == "codex")
                if m.source != "claude" { m.changePair("claude", "codex"); await settle() }
                m.select(m.entries.first { $0.title == "markdown-sample" }!)
                await settle()
                try snapshot("flow-markdown")
                m.filter = "ready"
                await settle()
                need(m.current?.title == "markdown-sample")
                m.switchMode(false)
                await settle()
                m.switchMode(true)
                await settle()
                need(m.current?.title == "markdown-sample")
                m.filter = "blocked"
                await settle()
                need(m.noMatches && !m.possible)
                try snapshot("flow-filter")
                m.filter = "exists"
                await settle()
                need(m.current?.status == "exists" && m.preview?.block != nil)
                try snapshot("flow-exists")
                print("Flow OK")
                print("Output", m.sandbox.path)
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-messages") {
                try m.seed()
                let id = UUID().uuidString.lowercased()
                let root = m.sandbox.appendingPathComponent(".codex")
                let file = root.appendingPathComponent("sessions/2026/12/01/rollout-\(id).jsonl")
                let heading = "Aurora 搜索排序与离线索引"
                let user = "我们正在重新设计文档搜索。请把标题完全匹配的结果放在最前面，其次按关键词覆盖率排序。如果分数相同，优先显示最近打开的文档。搜索需要在断网时正常工作，切换项目时不能混用索引。请同时考虑中文、英文和包含空格的文件名。最后给出一组便于复查的例子，覆盖空查询、重复标题、超长输入以及首次打开还没有本地索引的情况。暂时不要改动现有数据。"
                let assistant = """
                建议先查当前项目的本地索引，再依次比较三个字段。

                1. 标题是否完全匹配
                2. 命中的关键词比例
                3. 上次打开的时间

                示例排序规则
                results.sorted {
                    ($0.exact, $0.coverage, $0.lastOpened) >
                    ($1.exact, $1.coverage, $1.lastOpened)
                }
                """
                let texts = [user, assistant, "如果索引还没建好呢？", "先显示最近打开的文档，并提示索引正在建立。"]
                let meta: [String: Any] = ["type": "session_meta", "payload": ["id": id, "cwd": "/demo/Aurora"]]
                var body = try JSONSerialization.data(withJSONObject: meta)
                for (i, text) in texts.enumerated() {
                    let row: [String: Any] = ["type": "response_item", "timestamp": "2026-12-01T10:0\(i):00Z",
                        "payload": ["type": "message", "role": i % 2 == 0 ? "user" : "assistant", "content": text]]
                    body.append(10)
                    body.append(try JSONSerialization.data(withJSONObject: row))
                }
                try body.write(to: file, options: .withoutOverwriting)
                let names = try ["Old label", heading].map { label in
                    try JSONSerialization.data(withJSONObject: ["id": id, "thread_name": label])
                }
                try Data((names[0] + Data([10]) + names[1])).write(to: root.appendingPathComponent("session_index.jsonl"), options: .withoutOverwriting)
                m.setLanguage("zh-Hans")
                m.switchMode(false)
                await settle()
                guard let sample = m.entries.first(where: { $0.path == file.path }), sample.title == heading,
                      let other = m.entries.first(where: { $0.path != file.path }) else { exit(32) }
                m.query = "离线索引"
                guard m.matches.map(\.id) == [sample.id] else { exit(33) }
                m.query = ""
                m.select(sample)
                await settle()
                guard let messages = m.preview?.messages, messages.map(\.text) == texts,
                      messages.map({ $0.excerpt != nil }) == [true, true, false, false],
                      Message.collapsedText(String(repeating: "A", count: 320)) == nil,
                      Message.collapsedText(String(repeating: "A", count: 100000))?.count == 202,
                      Message.collapsedText(String(repeating: "字", count: 160)) == nil,
                      Message.collapsedText(String(repeating: "字", count: 161))?.count == 102,
                      Message.collapsedText("1\n2\n3\n4\n5\n6") == nil,
                      Message.collapsedText("1\n2\n3\n4\n5\n6\n7") != nil else { exit(34) }
                try snapshot("messages-collapsed")
                m.toggleMessage(2)
                m.toggleMessage(1)
                await settle()
                guard m.expandedMessages == [1] else { exit(35) }
                try snapshot("messages-expanded")
                m.toggleMessage(0)
                guard m.expandedMessages == [0, 1] else { exit(36) }
                m.toggleMessage(1)
                guard m.expandedMessages == [0] else { exit(37) }
                m.theme = "light"
                m.setLanguage("en")
                await settle()
                try snapshot("messages-user-en")
                m.select(other)
                await settle()
                guard m.expandedMessages.isEmpty else { exit(38) }
                m.select(sample)
                await settle()
                guard m.expandedMessages.isEmpty && m.preview?.messages?.map(\.text) == texts else { exit(39) }
                m.setLanguage("zh-Hans")
                await settle()
                m.switchMode(true)
                await settle()
                try snapshot("messages-skills-zh")
                print("Per-message folding, language, title matching and search OK")
                print("Output", m.sandbox.path)
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-sessions") {
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(25) }
                try m.seed()
                let file = m.sandbox.appendingPathComponent(".claude/projects/demo/01234567-89ab-4cde-8fab-0123456789ab.jsonl")
                try Data("""
                {"type":"user","cwd":"/demo/Aurora","message":{"role":"user","content":[{"type":"image"}]}}
                {incomplete
                """.utf8).write(to: file, options: .withoutOverwriting)
                m.setLanguage("zh-Hans")
                window.setContentSize(NSSize(width: 1500, height: 1030))
                m.refresh()
                await settle()
                try snapshot("sessions-skills")
                m.switchMode(false)
                await settle()
                m.changePair("claude", "codex")
                await settle()
                guard let empty = m.entries.first(where: { $0.path == file.path }),
                      let normal = m.entries.first(where: { $0.client == m.source && $0.path.hasSuffix("rollout-0.jsonl") }) else { exit(26) }
                m.select(empty)
                await settle()
                guard m.preview?.messages?.isEmpty == true && m.preview?.partial == true && !m.possible else { exit(27) }
                m.review()
                guard !m.confirm, m.error != nil else { exit(28) }
                m.error = nil
                try snapshot("sessions-empty")
                m.select(normal)
                await settle()
                guard m.preview?.messages?.count == 4 && m.possible else { exit(29) }
                try snapshot("sessions-normal")
                m.query = "no-such-session"
                await settle()
                guard m.noMatches && !m.possible else { exit(30) }
                try snapshot("sessions-search")
                m.query = ""
                for n in 1...2 {
                    m.switchMode(true)
                    await settle()
                    try snapshot("sessions-skills-\(n)")
                    m.switchMode(false)
                    await settle()
                    guard m.source == "claude", m.target == "codex" else { exit(31) }
                    m.select(normal)
                    await settle()
                    try snapshot("sessions-return-\(n)")
                }
                window.setContentSize(NSSize(width: 950, height: 640))
                m.theme = "light"
                m.setLanguage("en")
                await settle()
                try snapshot("sessions-normal-small")
                m.select(empty)
                await settle()
                try snapshot("sessions-empty-small")
                m.switchMode(true)
                await settle()
                try snapshot("sessions-skills-small")
                print("Output", m.sandbox.path)
                exit(0)
            }
            if CommandLine.arguments.contains("--verify-layout") {
                // The normal demo has shared .agents skills. Use a private-only fixture
                // so an undetected Pi really has no entries, as on a clean machine.
                let folder = m.sandbox.appendingPathComponent(".codex/skills/layout-demo")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("# Layout demo\n\nA local skill for testing window geometry.".utf8)
                    .write(to: folder.appendingPathComponent("SKILL.md"), options: .withoutOverwriting)
                m.setLanguage("zh-Hans")
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 900 }) else { exit(18) }
                window.setContentSize(NSSize(width: 1500, height: 1030))
                m.changePair("codex", "claude")
                await settle()
                guard m.entries.count == 1 && m.possible else { exit(19) }
                try snapshot("layout-start")
                m.changePair("pi", "codex")
                await settle()
                guard m.entries.isEmpty && m.current == nil && m.clientState("pi")?.state == "missing" else { exit(20) }
                try snapshot("layout-pi")
                for width in [950, 1160, 1500] {
                    window.setContentSize(NSSize(width: width, height: width == 1500 ? 1030 : 700))
                    await settle()
                    try snapshot("layout-pi-\(width)")
                }
                m.changePair("codex", "claude")
                await settle()
                guard m.entries.count == 1 && m.possible else { exit(21) }
                try snapshot("layout-return")
                m.query = "no-such-skill"
                await settle()
                guard m.noMatches && !m.possible else { exit(22) }
                try snapshot("layout-search")
                m.query = ""
                await settle()
                guard m.matches.count == 1 && m.possible else { exit(23) }
                try snapshot("layout-cleared")
                print("Output", m.sandbox.path)
                exit(0)
            }
            m.setLanguage("en")
            m.refresh()
            await settle()
            if CommandLine.arguments.contains("--verify-review") {
                m.changePair("codex", "claude")
                await settle()
                try await checkSheet("relay-121-skill")
                m.switchMode(false)
                await settle()
                m.changePair("claude", "codex")
                await settle()
                try await checkSheet("relay-121-session-en")
                m.theme = "light"
                m.setLanguage("zh-Hans")
                await settle()
                m.changePair("codex", "claude")
                await settle()
                try await checkSheet("relay-121-session-zh")
                print("Output", m.sandbox.path)
                exit(0)
            }
            guard let builtIn = m.entries.first(where: { $0.origin == "anthropic" }) else { exit(4) }
            m.select(builtIn)
            m.refresh()
            await settle()
            guard m.current?.id == builtIn.id, !m.possible, m.preview?.block == nil else { exit(5) }
            try snapshot("relay-12-builtin-en")
            m.query = "built-in-browser"
            guard let example = m.matches.first, example.origin == "anthropic-example" else { exit(6) }
            m.select(example)
            m.query = ""
            await settle()
            m.refresh()
            await settle()
            guard m.current?.id == example.id, !m.possible, m.preview?.block == nil else { exit(10) }
            try snapshot("relay-12-example-en")
            m.changePair("codex", "claude")
            await settle()
            guard m.possible else { exit(7) }
            if let sample = m.entries.first(where: { $0.title == "release-notes" }) {
                m.select(sample)
                await settle()
                try snapshot("relay-12-reader")
                guard m.installations.count == 6 else { exit(12) }
                for theme in ["dark", "light"] {
                    m.theme = theme
                    await settle()
                    m.openedPicker = "target"
                    await settle()
                    if let menu = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 300 && $0.frame.width < 520 && $0.frame.height > 300 })?.contentView,
                       let rep = menu.bitmapImageRepForCachingDisplay(in: menu.bounds) {
                        menu.cacheDisplay(in: menu.bounds, to: rep)
                        try rep.representation(using: .png, properties: [:])!.write(to: m.sandbox.appendingPathComponent(theme == "dark" ? "relay-12-clients.png" : "relay-12-clients-light.png"), options: .withoutOverwriting)
                    }
                    m.openedPicker = nil
                    await settle()
                }
                m.theme = "dark"
                m.readFile("references/style.md")
                await settle()
                guard m.filePreview?.doc != nil else { exit(11) }
                try snapshot("relay-12-attachment")
                m.resetDocument()
                m.raw = true
                m.relatedVisible = false
                await settle()
                try snapshot("relay-12-source")
                m.relatedVisible = true
                m.raw = false
                m.changePair("codex", "opencode")
                await settle()
                guard m.preview?.status == "shared" && !m.possible else { exit(13) }
                m.theme = "light"
                m.setLanguage("zh-Hans")
                await settle()
                try snapshot("relay-12-light")
                m.theme = "dark"
                m.setLanguage("en")
                await settle()
            }
            m.changePair("claude", "codex")
            await settle()
            if let existing = m.entries.first(where: { $0.status == "exists" }) {
                m.select(existing)
                await settle()
                guard m.preview?.status == "exists", !m.possible else { exit(8) }
                try snapshot("relay-12-existing-en")
            }
            m.select(builtIn)
            m.theme = "light"
            m.setLanguage("zh-Hans")
            await settle()
            try snapshot("relay-12-builtin-zh")
            m.changePair("pi", "antigravity")
            await settle()
            m.switchMode(false)
            await settle()
            guard !m.skill && m.source == "codex" && m.target == "claude" && m.preview?.messages?.count == 4 else { exit(14) }
            m.switchMode(true)
            await settle()
            guard m.skill && m.source == "pi" && m.target == "antigravity" else { exit(15) }
            print("Session and skill pair isolation OK")
            print("Output", m.sandbox.path)
            exit(0)
        } catch { print(error); exit(9) }
    }

    // Test-only command. Cache just this app’s demo surface, never the desktop.
    @MainActor private func capture() {
        guard m.demo, let window = NSApp.mainWindow, let view = window.contentView,
              let base = Bundle.main.bundleURL.deletingLastPathComponent() as URL?,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let section = m.skill ? (m.current?.status == "managed" ? "managed" : "discovery") : "chat"
        let state = m.result != nil ? "-saved" : m.preview?.block != nil ? "-blocked" : ""
        let name = "\(section)-\(Strings.lang)-\(m.theme)\(state).png"
        let output = base.appendingPathComponent("screenshots").appendingPathComponent(name)
        do { try rep.representation(using: .png, properties: [:])?.write(to: output, options: .withoutOverwriting) }
        catch { m.error = error.localizedDescription }
    }
}
