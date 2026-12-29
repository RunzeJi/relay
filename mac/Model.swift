import SwiftUI
import UniformTypeIdentifiers

enum RecordType: String, Decodable, CaseIterable, Hashable {
    case main, subagent, approval, unknown
    static let defaults: Set<RecordType> = [.main, .unknown]
    var label: String {
        switch self {
        case .main: return L("主会话")
        case .subagent: return L("子任务")
        case .approval: return L("自动审批")
        case .unknown: return L("未标明类型")
        }
    }
}

struct ThreadIdentity: Decodable {
    var recordType: RecordType?
    var exactID, parentID, agentName, agentRole, agentPath: String?
    var agentDepth: Int?
}

struct MoreTasks: Decodable, Identifiable {
    let parent: String
    let count, indent: Int
    var id: String { parent }
}

struct Entry: Decodable, Identifiable {
    let path, title, section: String
    var date: Double
    var client, revision: String?
    var status, logical, origin, threadID: String?
    var duplicate, approval: Bool?
    var identity: ThreadIdentity?
    var indent, childCount: Int?
    var more: [MoreTasks]?
    var record: RecordType {
        if approval == true { return .approval }
        if client == "claude" { return .main }
        return identity?.recordType ?? .unknown
    }
    var agentLabel: String {
        let name = identity?.agentName ?? ""
        let role = identity?.agentRole ?? ""
        return [taskWord, role, name == title ? "" : name].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private var taskWord: String { Strings.lang == "en" ? "Subtask" : L("子任务") }
    // The list already marks a task with an arrow and indentation, so its role and name come first.
    var agentCaption: String {
        let word = taskWord + " · "
        return agentLabel.hasPrefix(word) ? String(agentLabel.dropFirst(word.count)) : agentLabel
    }
    var displayTitle: String { approval == true && title.isEmpty ? L("自动审批记录") : title }
    var managed: Bool {
        status == "managed" || path.isEmpty || path.lowercased().hasPrefix("managed:") || path.contains("/managed:/")
    }
    var id: String { managed ? "cloud:" + title : (client.map { $0 + ":" } ?? "") + path }
    var kind: String {
        if !managed { return L("独立 Skill") }
        if origin == "cursor" || origin == "anthropic" { return L("内置 Skill") }
        if origin == "anthropic-example" { return L("官方示例") }
        return L("账户同步")
    }
}

struct Message: Decodable {
    let role, text, timestamp: String
    let line: Int
    let excerpt: String?
    let voice: VoiceNote?
    let thinking: String?

    private enum CodingKeys: CodingKey { case role, text, timestamp, line, thinking }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        role = try fields.decode(String.self, forKey: .role)
        text = try fields.decode(String.self, forKey: .text)
        timestamp = try fields.decode(String.self, forKey: .timestamp)
        line = try fields.decode(Int.self, forKey: .line)
        let thought = try fields.decodeIfPresent(String.self, forKey: .thinking) ?? ""
        thinking = thought.isEmpty ? nil : thought
        voice = role == "user" ? VoiceNote(text) : nil
        excerpt = Self.collapsedText(voice?.request ?? text)
    }

    // Bound the scan to a short prefix. Swift Character boundaries preserve composed
    // characters and emoji. Non-ASCII characters use a conservative double width.
    static func collapsedText(_ text: String) -> String? {
        var units = 0, lines = 1
        var cut: String.Index?
        var i = text.startIndex
        while i != text.endIndex {
            let c = text[i]
            units += c == "\t" ? 4 : c.isASCII ? 1 : 2
            if c.isNewline { lines += 1 }
            if cut == nil && (units > 200 || lines > 4) { cut = i }
            if units > 320 || lines > 6 {
                let prefix = text[..<(cut ?? i)].trimmingCharacters(in: .whitespacesAndNewlines)
                return prefix.isEmpty ? "…" : prefix + " …"
            }
            text.formIndex(after: &i)
        }
        return nil
    }
}

struct Resource: Decodable {
    let path: String
    let bytes: Int64
}

struct Location: Decodable {
    let client, path, status: String
    let count, synced, skipped: Int
}

struct Harness: Decodable, Identifiable {
    let id, name, symbol, env: String
    let roots: [String]
    static let all = try! JSONDecoder().decode([Harness].self, from:
        Data(contentsOf: Bundle.main.url(forResource: "clients", withExtension: "json")!))
    static let sessions = ["codex", "claude", "opencode"]
    static func spec(_ id: String) -> Harness { all.first { $0.id == id }! }
}

struct Installation: Decodable, Identifiable {
    let id, state, evidence: String
    var label: String {
        switch state {
        case "installed": return L("已安装")
        case "data": return L("仅数据目录")
        case "uncertain": return L("待确认")
        default: return L("未检出")
        }
    }
}

struct SessionSummary: Decodable {
    let path, client, revision, status: String
    let date: Double
    var id: String { client + ":" + path }
}

struct Reply: Decodable {
    var identity: ThreadIdentity?
    var approvals: [Approval]?
    var summaries: [SessionSummary]?
    var date: Double?
    var clients: [Installation]?
    var browseToken, revision: String?
    var risks: [String: [String]]?
    var needsRiskReview: Bool { risks?.isEmpty == false }
    var truncated, binary: Bool?
    var plannedAt: String?
    var skillProtocol: Int?
    var status: String?
    var locations: [Location]?
    var entries: [Entry]?
    var messages: [Message]?
    var omitted: [String: Int]?
    var resources: [Resource]?
    var warning, source, token, block, doc, destination, saved, resume, sid, error: String?
    var cwd: String?
    var stale: Bool?
    var partial: Bool?
    var tools, media, redacted: Int?
}

// A single local converter per request. Only reads can be interrupted by the
// reader; a write always owns its staging cleanup and exclusive publication.
private final class Converter: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var stopped = false

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopped = true
        if process.isRunning { process.terminate() }
    }

    private func start() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { throw CancellationError() }
        try process.run()
    }

    func call(_ input: Data, readOnly: Bool) throws -> Reply {
        let read = Pipe(), write = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        let resources = Bundle.main.resourceURL!
        process.currentDirectoryURL = resources
        process.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "HOME": NSHomeDirectory()]
        process.arguments = ["-B", "-E", "-s", "-S", resources.appendingPathComponent("desktop.py").path]
        process.standardInput = write
        process.standardOutput = read
        process.standardError = FileHandle.nullDevice
        signal(SIGPIPE, SIG_IGN)
        try start()
        let timeout = DispatchWorkItem { [weak self] in self?.stop() }
        if readOnly { DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: timeout) }
        defer {
            timeout.cancel()
            try? write.fileHandleForWriting.close()
            try? read.fileHandleForReading.close()
            if process.isRunning { stop() }
            process.waitUntilExit()
        }
        try write.fileHandleForWriting.write(contentsOf: input)
        try write.fileHandleForWriting.close()
        var output = Data()
        while let chunk = try read.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            guard output.count + chunk.count <= 64 * 1024 * 1024 else {
                throw NSError(domain: "Relay", code: 8, userInfo: [NSLocalizedDescriptionKey: L("预览数据超过 64 MiB，请选择较小的文件。")])
            }
            output.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "Relay", code: 1, userInfo: [NSLocalizedDescriptionKey:
                process.terminationReason == .uncaughtSignal ? L("本地读取超时或中止，请重新加载。") :
                L("本地转换器启动失败，请检查 /usr/bin/python3 和应用内的资源文件。")])
        }
        return try JSONDecoder().decode(Reply.self, from: output)
    }
}

@MainActor final class Library: ObservableObject {
    @Published var language = Strings.preference
    @Published var theme = CommandLine.arguments.contains("--demo") ? "system" : UserDefaults.standard.string(forKey: "RelayTheme") ?? "system" {
        didSet {
            if !CommandLine.arguments.contains("--demo") { UserDefaults.standard.set(theme, forKey: "RelayTheme") }
            applyTheme()
        }
    }
    // SwiftUI keeps the last forced scheme when preferredColorScheme returns to nil on macOS.
    // The application appearance covers every window and really follows the system again.
    func applyTheme() {
        NSApplication.shared.appearance = theme == "system" ? nil : NSAppearance(named: theme == "light" ? .aqua : .darkAqua)
    }
    @Published var guide = false
    func openGuide() {
        guard !confirm, error == nil, tourPart == nil else { return }
        guide = true
    }

    // MARK: Guided tour. It runs in the demo library and then puts everything back.
    private enum TourPart { case sessions, skills, done }
    private struct Before {
        let demo, skill, newestFirst: Bool
        let source, query, filter, sourceFilter, sessionFilter, sessionSource: String
        let destination: String?, selected: String?, previousSession: String?, previousSkill: String?
        let pair: (String, String)?
        let roots: [String: String], types: Set<RecordType>, skills: Set<String>, sessions: Set<String>
    }
    @Published private var tourPart: TourPart?
    @Published private(set) var tourStarting = false
    private var before: Before?
    var tourTargets = [CGRect]()  // Read by the window self-test.
    var touring: Bool { tourPart != nil }
    var tourStage: TourStage? {
        switch tourPart {
        case nil: return nil
        case .sessions:
            if result?.sid != nil { return .resume }
            if confirm { return .confirm }
            return current == nil || preview == nil ? .pick : .bring
        case .skills:
            if !skill { return .openSkills }
            if confirm { return .confirmCopy }
            return chosen.count < 2 ? .check : .copy
        case .done: return confirm ? .copied : .finish
        }
    }
    func tourCopiedCommand() { if tourPart == .sessions { tourPart = .skills } }
    func isTourRow(_ item: Entry) -> Bool { tourStage == .pick && !busy && item.id == matches.first?.id }
    func isTourBox(_ item: Entry) -> Bool { tourStage == .check && !busy && matches.filter(canChoose).prefix(3).contains { $0.id == item.id } }

    func startTour() {
        guard !tourStarting, tourPart == nil else { return }
        tourStarting = true
        Task {
            // The first launch may still be reading the real library.
            while blocking { try? await Task.sleep(nanoseconds: 50_000_000) }
            tourStarting = false
            guide = false
            before = Before(demo: demo, skill: skill, newestFirst: newestFirst, source: source, query: query, filter: filter,
                            sourceFilter: sourceFilter, sessionFilter: sessionFilter, sessionSource: sessionSource,
                            destination: destinationClient, selected: current?.id, previousSession: previousSession, previousSkill: previousSkill,
                            pair: skillPair, roots: roots, types: recordTypes, skills: checkedSkills, sessions: checkedSessions)
            // Always start from fresh samples. This folder belongs to this process only.
            try? FileManager.default.removeItem(at: sandbox)
            tourPart = .sessions
            (checkedSkills, checkedSessions, roots, installations) = ([], [], [:], [])
            (demo, skill, source, destinationClient, skillPair) = (true, false, "codex", nil, ("codex", "claude"))
            (previousSession, previousSkill, sessionSource, newestFirst) = (nil, nil, "codex", true)
            resetSessionFilters()
            refresh()
        }
    }

    func endTour() {
        guard let old = before else { return }
        before = nil
        batch?.stopping = true
        confirm = false
        Task {
            while blocking { try? await Task.sleep(nanoseconds: 50_000_000) }
            batch = nil
            error = nil
            tourPart = nil
            if !old.demo { try? FileManager.default.removeItem(at: sandbox) }
            (checkedSkills, checkedSessions, roots, installations) = (old.skills, old.sessions, old.roots, [])
            (demo, skill, source, destinationClient, skillPair) = (old.demo, old.skill, old.source, old.destination, old.pair)
            (previousSession, previousSkill, sessionSource, newestFirst) = (old.previousSession, old.previousSkill, old.sessionSource, old.newestFirst)
            (query, filter, sourceFilter, sessionFilter, recordTypes) = (old.query, old.filter, old.sourceFilter, old.sessionFilter, old.types)
            refresh(keeping: old.selected, reset: false)
        }
    }
    func setLanguage(_ choice: String) {
        Strings.preference = choice
        language = choice
        if !CommandLine.arguments.contains("--demo") {
            UserDefaults.standard.set(choice, forKey: "RelayLanguage")
        }
        resetDocument()
        if current != nil && current?.managed != true {
            loadPreview()
        }
    }
    @Published var source = CommandLine.arguments.contains("--from-claude") ? "claude" : "codex"
    // Reopen the page used last. A first launch starts with sessions.
    @Published var skill = CommandLine.arguments.contains("--skills") || (!CommandLine.arguments.contains("--sessions") &&
        (CommandLine.arguments.contains("--demo") || UserDefaults.standard.string(forKey: "RelayPage") == "skills")) {
        didSet {
            if !CommandLine.arguments.contains("--demo") { UserDefaults.standard.set(skill ? "skills" : "sessions", forKey: "RelayPage") }
        }
    }
    @Published var locations = [Location]()
    @Published var filter = "all"
    @Published var entries = [Entry]()
    @Published var sessionFilter = "all"
    @Published var sourceFilter = "all"
    @Published var recordTypes = RecordType.defaults {
        didSet { if oldValue != recordTypes { collapseThreads() } }
    }
    @Published private(set) var expandedThreads = Set<String>()
    @Published private(set) var revealedThreads = Set<String>()
    private func collapseThreads() {
        expandedThreads.removeAll()
        revealedThreads.removeAll()
    }
    var sessionFiltered: Bool { sessionFilter != "all" || sourceFilter != "all" || recordTypes != RecordType.defaults }
    var viewingApproval: Bool {
        !skill && !hiddenSession && (current?.approval == true || preview?.approvals != nil)
    }
    // Only the filters. The search text and the sort order are separate controls.
    func resetSessionFilters() {
        sessionFilter = "all"
        recordTypes = RecordType.defaults
        sourceFilter = "all"
    }
    @Published var newestFirst = true
    @Published private(set) var indexing = false
    private var indexTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    func stopReading() {
        guard !blocking, !confirm else { return }
        if loading {
            ticket += 1
            previewTask?.cancel()
            loading = false
        } else if indexing {
            indexTask?.cancel()
            indexing = false
        }
    }
    private var cache = [String: SessionSummary]()

    // Only metadata survives a mode switch. Previews and writes always re-read the file.
    private func summarize() {
        var list = entries
        for i in list.indices {
            if list[i].status == nil, let hit = cache[list[i].id], hit.revision == list[i].revision {
                list[i].date = hit.date
                list[i].status = hit.status
            }
        }
        entries = list
        let positions = Dictionary(uniqueKeysWithValues: list.indices.map { (list[$0].id, $0) })
        let pending = list.filter { $0.status == nil && $0.client != nil }
        indexing = !pending.isEmpty
        guard indexing else { return }
        indexTask = Task {
            defer { if !Task.isCancelled { indexing = false } }
            for offset in stride(from: 0, to: pending.count, by: 12) {
                guard !Task.isCancelled else { return }
                let batch = pending[offset..<min(offset+12, pending.count)].filter { current?.id != $0.id || preview == nil }
                if batch.isEmpty { continue }
                do {
                    let reply = try await request("summaries", batch: batch)
                    guard !Task.isCancelled else { return }
                    var updated = entries
                    for info in reply.summaries ?? [] {
                        let index = positions[info.id].flatMap { updated.indices.contains($0) && updated[$0].id == info.id ? $0 : nil }
                        guard let i = index ?? updated.firstIndex(where: { $0.id == info.id }),
                              updated[i].status == nil else { continue }
                        updated[i].status = info.status
                        updated[i].date = info.date
                        if !info.revision.isEmpty { cache[info.id] = info }
                    }
                    entries = updated
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                    return
                }
            }
        }
    }
    @Published var current: Entry? {
        didSet { expandedMessages.removeAll(); expandedTranscripts.removeAll(); expandedThoughts.removeAll() }
    }
    @Published private(set) var expandedMessages = Set<Int>()

    @Published private(set) var expandedTranscripts = Set<Int>()
    func toggleTranscript(_ index: Int) {
        if !expandedTranscripts.insert(index).inserted { expandedTranscripts.remove(index) }
    }

    @Published private(set) var expandedThoughts = Set<Int>()
    func toggleThought(_ index: Int) {
        if !expandedThoughts.insert(index).inserted { expandedThoughts.remove(index) }
    }

    func toggleMessage(_ index: Int) {
        guard !skill, let messages = preview?.messages, messages.indices.contains(index),
              messages[index].excerpt != nil else { return }
        if !expandedMessages.insert(index).inserted { expandedMessages.remove(index) }
    }
    @Published var preview: Reply?
    @Published var result: Reply?
    @Published var query = ""
    // Sessions default to the folder they were recorded in. An explicit choice belongs to
    // that session only, so it can never silently carry over to an unrelated project.
    @Published private var sessionProjects = [String: String]()
    @Published var skillProject = ""
    var project: String {
        if demo {
            if !skill, let id = current?.id, let chosen = sessionProjects[id], chosen.hasPrefix(sandbox.path + "/") { return chosen }
            return sandbox.appendingPathComponent("Aurora").path
        }
        if skill { return skillProject }
        guard let current else { return "" }
        if let chosen = sessionProjects[current.id] { return chosen }
        guard let cwd = preview?.cwd, Self.isFolder(cwd) else { return "" }
        return cwd
    }
    static func isFolder(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return path.hasPrefix("/") && FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }
    // Blocking work locks the window. Loading a preview does not, and a newer selection replaces it.
    // Reading a session library still serializes model changes, but filters
    // only affect the displayed projection and can be edited during that read.
    private enum Activity { case readingSessions, exclusive }
    @Published private var activity: Activity?
    var blocking: Bool { activity != nil }
    var filtersLocked: Bool { activity == .exclusive || confirm || askFolder || error != nil }
    @Published private(set) var loading = false
    private var ticket = 0
    var busy: Bool { blocking || loading }
    @Published var searchRequests = 0
    private struct Opened { let skill: Bool; let source: String; var entry: Entry }
    private var opened = [Opened]()
    @Published var progress: String?
    @Published var error: String?
    @Published var confirm = false
    @Published var askFolder = false
    @Published var accept = false
    @Published var destination = ""
    private var sessionPlan: Reply?
    @Published var demo = CommandLine.arguments.contains("--demo")
    @Published private(set) var roots: [String: String] = [:]
    private let preferences = LibraryPreferences(defaults: .standard)

    init() {
        if !demo { roots = preferences.read() }
    }

    var settingsLocked: Bool { blocking || confirm || askFolder || error != nil }

    func baseDirectory(_ client: String) -> String {
        if client == LibraryPreferences.openCode {
            let data = demo ? nil : ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            return roots[client] ?? (data ?? libraryHome + "/.local/share") + "/opencode"
        }
        return roots[client] ?? (demo ? nil : configuredBase(client)) ?? (libraryHome + "/." + client)
    }

    func chooseLibrary(_ client: String) {
        guard !demo, !settingsLocked else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.prompt = L("选择目录")
        panel.message = client == LibraryPreferences.openCode ? "OpenCode · " + L("选择包含 opencode.db 的数据目录") :
            Harness.spec(client).name + " · " + L("选择客户端数据根目录，如 .codex 或 .claude")
        let start = baseDirectory(client)
        if Self.isFolder(start) { panel.directoryURL = URL(fileURLWithPath: start) }
        if panel.runModal() == .OK, let url = panel.url {
            setLibrary(client, path: url.standardizedFileURL.path)
        }
    }

    func setLibrary(_ client: String, path: String?) {
        guard LibraryPreferences.saved.contains(client), !settingsLocked, roots[client] != path else { return }
        if let path {
            guard Self.isFolder(path), !demo || path.hasPrefix(sandbox.path + "/") else { return }
        }
        roots[client] = path
        // A previous Skills-only override must not win over a newly chosen base.
        roots[client + ".skills"] = nil
        if !demo { preferences.save(roots) }
        opened.removeAll { $0.source == client.components(separatedBy: ".")[0] }
        sessionProjects.removeAll()
        collapseThreads()
        previousSession = nil
        previousSkill = nil
        sessionPlan = nil
        destination = ""
        accept = false
        resetDocument()
        current = nil
        installations = []
        refresh(reset: false)
    }

    func resetSkillDirectories() {
        guard skill, !settingsLocked else { return }
        roots = roots.filter { !$0.key.hasSuffix(".skills") }
        current = nil
        rescan()
    }
    let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("Relay-" + UUID().uuidString)
    @Published var destinationClient: String?
    @Published var installations: [Installation] = []
    @Published var relatedVisible = true
    @Published var openedPicker: String?
    @Published var raw = false
    @Published var selectedFile: String?
    @Published var filePreview: Reply?
    private var sessionSource = "codex"
    private var previousSession: String?
    private var previousSkill: String?
    private var skillPair: (String, String)?
    var target: String { skill ? destinationClient ?? Self.defaultTarget(source) : sessionTarget(source) }

    // MARK: Where sessions go. Each source remembers its own destination.
    static func defaultTarget(_ source: String) -> String { source == "claude" ? "codex" : "claude" }
    @Published private var sessionTargets = UserDefaults.standard.dictionary(forKey: "RelaySessionTargets") as? [String: String] ?? [:]
    @Published private var demoTargets = [String: String]()
    func sessionTarget(_ source: String) -> String {
        if let choice = (demo ? demoTargets : sessionTargets)[source], choice != source, Harness.sessions.contains(choice) { return choice }
        return Self.defaultTarget(source)
    }
    // The checked sessions, or the one being read.
    var routeSources: [String] {
        let used = Set(chosen.compactMap(\.client))
        return used.isEmpty ? [source] : Harness.sessions.filter(used.contains)
    }
    var routeTarget: String? {
        let targets = Set(routeSources.map(sessionTarget))
        return targets.count == 1 ? targets.first : nil
    }
    var routeChoices: [String] { Harness.sessions.filter { !routeSources.contains($0) } }
    func setSessionTarget(_ client: String) {
        guard !skill, !blocking, !confirm, routeChoices.contains(client) else { return }
        for source in routeSources {
            if demo { demoTargets[source] = client } else { sessionTargets[source] = client }
        }
        if !demo { UserDefaults.standard.set(sessionTargets, forKey: "RelaySessionTargets") }
    }
    var files: [Resource] { (preview?.resources ?? []).filter { $0.path != "SKILL.md" } }
    var availableClients: [Installation] {
        if skill { return installations }
        return routeChoices.map { id in
            clientState(id) ?? Installation(id: id, state: "missing", evidence: "")
        }
    }

    func clientState(_ id: String) -> Installation? { installations.first { $0.id == id } }

    func switchMode(_ skills: Bool) {
        guard skill != skills, !blocking else { return }
        if skills {
            sessionSource = source
            previousSession = current?.id
            let pair = skillPair ?? (source, target)
            source = pair.0
            destinationClient = pair.1
        } else {
            skillPair = (source, target)
            previousSkill = current?.id
            source = sessionSource
            destinationClient = nil
        }
        skill = skills
        refresh(keeping: skill ? previousSkill : previousSession)
    }

    func changePair(_ from: String, _ to: String) {
        guard !blocking && from != to else { return }
        if !skill {
            guard Harness.sessions.contains(from), Harness.sessions.contains(to) else { return }
            if demo { demoTargets[from] = to } else { sessionTargets[from] = to }
        }
        // Correcting only the destination keeps the checked Skills, search and filter.
        let sameSource = skill && source == from
        source = from
        destinationClient = skill ? to : nil
        if skill && !sameSource { checked.removeAll() }
        refresh(reset: !sameSource)
    }

    func resetDocument() {
        selectedFile = nil
        filePreview = nil
        raw = false
    }

    func readFile(_ path: String) {
        guard !blocking, files.contains(where: { $0.path == path }) else { return }
        load { try await self.request("resource", output: path) } done: { file in
            self.raw = false
            self.filePreview = file
            self.selectedFile = path
        }
    }
    var from: String { Harness.spec(source).name }
    var to: String { Harness.spec(target).name }
    var transferTitle: String {
        if skill {
            if !chosen.isEmpty { return L("复制选中的 ") + String(chosen.count) + L(" 个到 ") + to }
            return L("复制此 Skill 到 ") + to
        }
        if !chosen.isEmpty {
            guard let client = routeTarget else { return L("导入选中的 ") + String(chosen.count) + L(" 个会话") }
            return L("导入选中的 ") + String(chosen.count) + L(" 个到 ") + Harness.spec(client).name
        }
        guard current != nil, !hiddenSession else { return L("导入会话") }
        return L("导入会话到 ") + to
    }
    var matches: [Entry] {
        let filtered = entries.filter(accepts)
        if skill { return filtered }
        let sorted = filtered.sorted { a, b in
            if a.date == b.date { return a.id < b.id }
            if a.date == 0 || b.date == 0 { return b.date == 0 }
            return newestFirst ? a.date > b.date : a.date < b.date
        }
        return SessionTree.rows(sorted, types: recordTypes, expanded: expandedThreads, revealed: revealedThreads,
                                limited: query.isEmpty && !recordTypes.contains(.subagent))
    }
    // Expanding tasks changes the rows on screen, not how many sessions match.
    var matchCount: Int { entries.filter { (skill || recordTypes.contains($0.record)) && accepts($0) }.count }
    func revealTasks(_ parent: String) {
        guard !skill, !blocking, !confirm else { return }
        revealedThreads.insert(parent)
    }
    func toggleChildren(_ parent: Entry) {
        guard !skill, !blocking, !confirm else { return }
        if !expandedThreads.insert(parent.id).inserted {
            expandedThreads.remove(parent.id)
            revealedThreads.remove(parent.id)
            // Like Finder, collapsing around the selection moves it to the parent.
            if current?.record == .subagent && hiddenSession { select(parent) }
        }
    }
    private func accepts(_ item: Entry) -> Bool {
        if !skill && sourceFilter != "all" && item.client != sourceFilter { return false }
        if !skill && sessionFilter != "all" {
            guard let status = item.status else { return false }
            if (sessionFilter == "ready") != (status == "ready" || status == "warning") { return false }
        }
        if skill && filter != "all" && item.status != filter { return false }
        guard !query.isEmpty else { return true }
        let metadata = [item.logical, item.threadID, item.client, item.identity?.agentRole,
                        item.identity?.agentName, item.identity?.agentPath, item.identity?.parentID]
        let fields = [item.displayTitle, item.section, item.path, item.approval == true ? "Guardian Review Auto Approve 自动审批记录" : item.record == .subagent ? "Subagent 子代理 子任务" : ""]
        return (fields + metadata.compactMap { $0 }).contains { $0.localizedCaseInsensitiveContains(query) }
    }
    var hiddenSession: Bool {
        guard !skill, let current, !confirm else { return false }
        if current.record == .subagent && !recordTypes.contains(.subagent) {
            return !matches.contains { $0.id == current.id }
        }
        guard recordTypes.contains(current.record) else { return true }
        return !accepts(entries.first { $0.id == current.id } ?? current)
    }
    var unreadable: Bool { current != nil && preview == nil && !busy }
    var noMatches: Bool {
        !blocking && (!query.isEmpty || (skill ? filter != "all" : sessionFiltered)) &&
            !entries.contains { (skill || recordTypes.contains($0.record)) && accepts($0) }
    }

    var possible: Bool {
        guard !noMatches, !hiddenSession else { return false }
        guard let preview, current?.managed != true, preview.block == nil else { return false }
        if skill { return current != nil && preview.status == "ready" && preview.token != nil && preview.destination != nil }
        return preview.source == source && !(preview.messages ?? []).isEmpty
    }

    var libraryHome: String { demo ? sandbox.path : NSHomeDirectory() }

    func shortPath(_ path: String) -> String {
        var path = path
        if demo {
            path = path.replacingOccurrences(of: sandbox.path, with: "~")
            if path.hasPrefix("/demo/") { path = "~" + path.dropFirst(5) }
        }
        if !demo && path.hasPrefix(NSHomeDirectory() + "/") {
            path = "~" + path.dropFirst(NSHomeDirectory().count)
        }
        return path
    }

    func total(_ client: String) -> Int {
        locations.filter { $0.client == client }.reduce(0) { $0 + $1.count + $1.synced }
    }

    func otherRoots() -> [String: [String]] {
        guard skill else { return [:] }
        var paths = [String: [String]]()
        for spec in Harness.all {
            let client = spec.id
            let env = demo ? nil : configuredBase(client)
            paths[client] = [roots[client] ?? env].compactMap { base in
                guard let base, base.hasPrefix("/") else { return nil }
                return base + "/skills"
            }
            if let custom = roots[client + ".skills"] { paths[client, default: []].append(custom) }
        }
        return paths
    }

    func configuredBase(_ client: String) -> String? {
        let env = ProcessInfo.processInfo.environment
        if let path = env[Harness.spec(client).env], path.hasPrefix("/") { return path }
        if client == "opencode", let base = env["XDG_CONFIG_HOME"], base.hasPrefix("/") {
            return base + "/opencode"
        }
        return nil
    }

    func root(_ client: String) -> String {
        if client == "opencode" && !skill { return baseDirectory(LibraryPreferences.openCode) }
        if LibraryPreferences.clients.contains(client) {
            if skill, let custom = roots[client + ".skills"] { return custom }
            return baseDirectory(client) + (skill ? "/skills" : "")
        }
        let key = client + (skill ? ".skills" : "")
        if let path = roots[key], !demo { return path }
        if !demo, let custom = roots[client] ?? configuredBase(client) {
            return custom + (skill ? "/skills" : "")
        }
        return libraryHome + "/" + (skill ? Harness.spec(client).roots[0] : "." + client)
    }

    func request(_ action: String, output: String = "", batch: [Entry] = [],
                 job: BatchItem? = nil) async throws -> Reply {
        // A batch item carries its own direction, project, reviewed token and destination.
        let subject = job?.entry ?? current
        let source = job?.entry.client ?? self.source
        let target = skill ? self.target : job?.target ?? sessionTarget(source)
        let accepted = job.map { $0.partial && batchAccept } ?? accept
        if skill && action != "index" && subject?.managed != false {
            if action == "preview" { return Reply(status: "managed") }
            throw NSError(domain: "Relay", code: 3, userInfo: [NSLocalizedDescriptionKey: L("客户端管理，不参与复制")])
        }
        let detect = action == "index" && installations.isEmpty
        let search = !demo && (detect || !skill && target == "opencode") ? (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":") + ["/opt/homebrew/bin", "/usr/local/bin"] : []
        var requestData: [String: Any] = [
            "detect": detect, "search": search, "demo": demo, "targetClient": target, "relative": output,
            "skillProtocol": 2, "status": subject?.status ?? "", "action": action, "skill": skill, "source": source, "root": root(source), "language": Strings.lang,
            "libraryHome": libraryHome, "additional": otherRoots(),
            "target": root(target), "project": job?.project ?? project, "path": subject?.path ?? "",
            "token": job?.token ?? (action == "resource" ? preview?.browseToken : preview?.token) ?? "", "output": output, "accept": accepted
        ]
        if skill { requestData["customBases"] = LibraryPreferences.clients.filter { roots[$0] != nil } }
        if (action == "plan" || action == "apply"), let custom = roots[!skill && target == "opencode" ? LibraryPreferences.openCode : target], !Self.isFolder(custom) {
            throw NSError(domain: "Relay", code: 7, userInfo: [NSLocalizedDescriptionKey: L("目标根目录不可用，请在设置中重新选择。")])
        }
        if action == "index" && !skill {
            requestData["combined"] = true
            requestData["roots"] = Dictionary(uniqueKeysWithValues: Harness.sessions.map { ($0, root($0)) })
        }
        // A name made from the file name says nothing, so let the converter pick the first request.
        if !skill, let subject, !subject.path.contains(subject.title) { requestData["title"] = subject.title }
        if action == "preview" && !skill && subject?.client == nil { requestData["detectSource"] = true }
        if action == "summaries" {
            requestData["items"] = batch.map { ["path": $0.path, "client": $0.client!] }
        }
        if action == "apply" {
            requestData["acceptRisk"] = skill && (job == nil ? accept : batchAccept)
            requestData["approvedPath"] = job?.destination ?? destination
            requestData["plannedID"] = job != nil ? job?.sid : sessionPlan?.sid
            requestData["plannedAt"] = job != nil ? job?.plannedAt : sessionPlan?.plannedAt
        }
        let data = try JSONSerialization.data(withJSONObject: requestData)
        let converter = Converter()
        let readOnly = !["export", "handoff", "apply"].contains(action)
        let reply = try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await Task.detached { try converter.call(data, readOnly: readOnly) }.value
        }, onCancel: {
            if readOnly { converter.stop() }
        })
        try Task.checkCancellation()
        if let msg = reply.error {
            throw NSError(domain: "Relay", code: reply.stale == true ? Self.staleCode : 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        if skill && reply.skillProtocol != 2 {
            throw NSError(domain: "Relay", code: 4, userInfo: [NSLocalizedDescriptionKey: L("Relay 已更新，请退出旧窗口并重新打开新版应用。")])
        }
        return reply
    }

    func perform(_ label: String? = nil, readingSessions: Bool = false, _ work: @escaping @MainActor () async throws -> Void) {
        guard !blocking else { return }
        ticket += 1
        previewTask?.cancel()
        loading = false
        progress = label
        activity = readingSessions ? .readingSessions : .exclusive
        Task {
            defer { progress = nil; activity = nil }
            do { try await work() }
            catch { self.error = error.localizedDescription }
        }
    }

    private func load(after delay: UInt64 = 0, _ work: @escaping @MainActor () async throws -> Reply, done: @escaping @MainActor (Reply) -> Void) {
        guard !blocking else { return }
        ticket += 1
        let mine = ticket
        loading = true
        previewTask?.cancel()
        previewTask = Task {
            // While an arrow key is held down, only read the row it stops on.
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            guard mine == ticket else { return }
            do {
                let reply = try await work()
                guard mine == ticket else { return }
                done(reply)
            } catch {
                guard mine == ticket else { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    func loadPreview(after delay: UInt64 = 0) {
        load(after: delay) { try await self.request("preview") } done: { self.show($0) }
    }

    private func show(_ reply: Reply) {
        preview = reply
        if !skill, reply.approvals != nil, current?.approval != true {
            current?.approval = true
            if let i = entries.firstIndex(where: { $0.id == current?.id }) { entries[i].approval = true }
            recordTypes = [.approval]
        }
        if !skill, let current, let i = entries.firstIndex(where: { $0.id == current.id }),
           let token = reply.token, let status = reply.status {
            let info = SessionSummary(path: current.path, client: source, revision: reply.revision ?? token, status: status, date: reply.date ?? 0)
            cache[current.id] = info
            entries[i].revision = info.revision
            if info.date != 0 || reply.approvals == nil { entries[i].date = info.date }
            entries[i].status = status
        }
        // Folders opened by hand were never indexed, so their list status comes from the preview.
        guard skill, let path = current?.path, let i = opened.firstIndex(where: { $0.skill && $0.entry.path == path }) else { return }
        opened[i].entry.status = reply.status
        if let row = entries.firstIndex(where: { $0.path == path }) { entries[row].status = reply.status }
    }

    private static let staleCode = 5

    // A session that is still in use grows between preview and import. Reload it and try once more.
    private func retryingStale<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() }
        catch let error as NSError where !skill && error.code == Self.staleCode {
            show(try await request("preview"))
            return try await work()
        }
    }

    func loadIndex(keeping path: String?) async throws {
        let index = try await request("index")
        if let detected = index.clients { installations = detected }
        resetDocument()
        locations = index.locations ?? []
        entries = index.entries ?? []
        defer { checked.formIntersection(entries.filter { !$0.managed && $0.approval != true }.map(\.id)) }
        for item in opened where demo == item.entry.path.hasPrefix(sandbox.path + "/") && item.skill == skill && (!skill || item.source == source)
            && !entries.contains(where: { $0.path == item.entry.path })
            && FileManager.default.fileExists(atPath: item.entry.path) {
            entries.insert(item.entry, at: 0)
        }
        if let path, let match = entries.first(where: { $0.id == path }) {
            current = match
        } else {
            if demo && skill && source == "codex" {
                current = entries.first { $0.title == "release-notes" && $0.status == "ready" } ?? entries.first
            } else if demo && !skill && tourPart == nil && !CommandLine.arguments.contains("--verify-filters") {
                current = entries.first { $0.client == source && $0.path.hasSuffix("rollout-0.jsonl") }
                    ?? entries.first { $0.client == source }
            } else {
                current = skill ? entries.first : nil
            }
        }
        if !skill, let client = current?.client { source = client }
        if let warning = index.warning, !confirm { error = warning }
        defer { if !skill { summarize() } }
        preview = nil
        if current?.managed == true { preview = Reply() }
        else if current != nil { show(try await request("preview")) }
    }

    func rescan() {
        installations = []
        refresh(keeping: current?.id, reset: false)
    }

    func refresh(keeping selection: String? = nil, reset: Bool = true) {
        guard !blocking else { return }
        indexTask?.cancel()
        indexing = false
        let path = selection ?? (skill ? current?.id : nil)
        locations = []
        current = nil
        preview = nil
        result = nil
        entries = []
        if reset { filter = "all"; query = "" }
        perform(readingSessions: !skill) {
            if self.demo && !FileManager.default.fileExists(atPath: self.sandbox.path) {
                try self.seed()
            }
            try await self.loadIndex(keeping: path)
        }
    }

    func clearSessionSelection() {
        guard !skill, !blocking, !confirm else { return }
        // Invalidate any earlier preview before it can restore the selection.
        ticket += 1
        previewTask?.cancel()
        loading = false
        current = nil
        previousSession = nil
        preview = nil
        result = nil
        sessionPlan = nil
        destination = ""
        accept = false
    }

    // Bumped only by the keyboard so that clicks never move the list under the pointer.
    @Published private(set) var scrollRequests = 0

    @discardableResult func moveSelection(_ step: Int, repeating: Bool = false) -> Bool {
        guard !blocking, !confirm, !askFolder, !guide, !touring, error == nil, openedPicker == nil else { return false }
        let rows = matches
        guard !rows.isEmpty else { return false }
        let next: Int
        if let i = rows.firstIndex(where: { $0.id == current?.id }) { next = min(max(i + step, 0), rows.count - 1) }
        else { next = step > 0 ? 0 : rows.count - 1 }
        if rows[next].id != current?.id { select(rows[next], settling: repeating) }
        scrollRequests += 1
        return true
    }

    // Right opens a session's tasks. Left closes them, or returns from a task to its parent.
    func stepTree(_ open: Bool) -> Bool {
        guard !skill, !blocking, !confirm, !touring, error == nil else { return false }
        let rows = matches
        guard let i = rows.firstIndex(where: { $0.id == current?.id }) else { return false }
        let row = rows[i], expanded = expandedThreads.contains(row.id) && (row.childCount ?? 0) > 0
        if open {
            guard (row.childCount ?? 0) > 0, !expanded else { return false }
            toggleChildren(row)
        } else if expanded { toggleChildren(row) }
        else if let depth = row.indent, depth > 0, let parent = rows[..<i].last(where: { ($0.indent ?? 0) < depth }) {
            select(parent)
            scrollRequests += 1
        } else { return false }
        return true
    }

    func select(_ entry: Entry, settling: Bool = false) {
        guard !blocking, !confirm, skill == (entry.client == nil) else { return }
        resetDocument()
        if let client = entry.client { source = client }
        current = entry
        preview = nil
        result = nil
        if entry.managed { ticket += 1; previewTask?.cancel(); loading = false; preview = Reply(); return }
        loadPreview(after: settling ? 150_000_000 : 0)
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = skill
        panel.canChooseFiles = !skill
        panel.prompt = L("预览")
        panel.message = skill ? L("选择包含 SKILL.md 的独立 Skill 目录") : L("选择原生会话或 Relay 导出的 JSONL 文件")
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        guard !blocking else { return }
        filter = "all"
        if !skill { sourceFilter = "all"; sessionFilter = "all" }
        query = ""
        if let known = entries.first(where: { $0.path == url.path }) {
            if !skill { recordTypes = RecordType.defaults.contains(known.record) ? RecordType.defaults : [known.record] }
            select(known)
            return
        }
        let entry = Entry(path: url.path, title: url.lastPathComponent, section: L("手动打开"), date: 0)
        resetDocument()
        current = entry
        preview = nil
        result = nil
        perform(readingSessions: !skill) {
            let reply = try await self.request("preview")
            // Follow the format of the file instead of asking the user to swap direction by hand.
            let detected = !self.skill && Harness.sessions.contains(reply.source ?? "") ? reply.source! : self.source
            var openedEntry = entry
            if !self.skill {
                openedEntry.client = detected
                openedEntry.approval = reply.approvals != nil
                openedEntry.identity = reply.identity
                openedEntry.threadID = reply.identity?.exactID
                self.recordTypes = RecordType.defaults.contains(openedEntry.record) ? RecordType.defaults : [openedEntry.record]
                self.source = detected
            }
            self.opened.removeAll { $0.skill == self.skill && $0.entry.path == entry.path }
            self.opened.append(Opened(skill: self.skill, source: detected, entry: openedEntry))
            self.current = openedEntry
            self.entries.insert(openedEntry, at: 0)
            self.show(reply)
        }
    }

    func choose(_ client: String? = nil) {
        guard client == nil || skill else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = L("选择目录")
        panel.message = client == nil ? (project.isEmpty || validProject ? L("选择恢复会话时使用的本地工程目录") : L("原工程已不可用，请重新选择目标工程文件夹。")) :
            (skill ? L("选择 skills 根目录") : L("选择客户端数据根目录，如 .codex 或 .claude"))
        panel.showsHiddenFiles = client != nil
        let start = client.map { root($0) } ?? (validProject ? project : Self.nearestFolder(preview?.cwd ?? "/"))
        if Self.isFolder(start) { panel.directoryURL = URL(fileURLWithPath: start) }
        if panel.runModal() == .OK, let path = panel.url?.path {
            if let client {
                roots[client + ".skills"] = path
                rescan()
            } else if skill {
                skillProject = path
                refresh(keeping: current?.id, reset: false)
            } else if confirm { changeReviewedProject(path) }
            else { useProject(path) }
        }
    }

    func save(_ handoff: Bool) {
        guard !viewingApproval else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = exportName(handoff)
        panel.canCreateDirectories = true
        panel.message = L("请使用新文件名，Relay 不覆盖已有文件。") + " " + L("导出包含完整可见文本，可能含未遮盖的隐私信息，请在分享前检查。")
        if panel.runModal() == .OK, let url = panel.url {
            perform(L("正在导出…")) {
                self.result = try await self.request(handoff ? "handoff" : "export", output: url.path)
            }
        }
    }

    // Relay never overwrites, so suggest a name that is unlikely to be taken.
    func exportName(_ handoff: Bool) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        let title = (current?.title ?? "").components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines))
            .joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let name = [handoff ? L("历史记录") : L("会话"), String(title.prefix(40)).trimmingCharacters(in: .whitespaces), format.string(from: Date())]
        return name.filter { !$0.isEmpty }.joined(separator: "-") + (handoff ? ".md" : ".jsonl")
    }

    // An OpenCode session is a row in a database, so Finder can only show the database.
    static func reveal(_ paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }.map { FileManager.default.fileExists(atPath: $0.path) ? $0 : $0.deletingLastPathComponent() }
        NSWorkspace.shared.activateFileViewerSelecting(Array(Set(urls)))
    }

    var validProject: Bool { Self.isFolder(project) }
    // Sample sessions have made-up paths, so the demo looks at the folder it would really use.
    var folderMissing: Bool {
        guard !skill, let cwd = preview?.cwd, !cwd.isEmpty else { return false }
        return !Self.isFolder(demo ? project : cwd)
    }

    func useProject(_ path: String) {
        if !skill, let current, Self.isFolder(path) { sessionProjects[current.id] = path }
    }

    func chooseMissingFolder() {
        guard askFolder else { return }
        askFolder = false
        let before = current?.id
        Task {
            // Let the explanation close before the system panel takes over.
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !demo, current?.id == before else { return }
            choose()
            if validProject { review() }
        }
    }

    // Start as close to the lost folder as possible.
    private static func nearestFolder(_ path: String) -> String {
        var url = URL(fileURLWithPath: path)
        while url.path != "/" && !isFolder(url.path) { url.deleteLastPathComponent() }
        return url.path == "/" ? "" : url.path
    }

    func review() {
        guard !busy, !confirm, !askFolder else { return }
        if !chosen.isEmpty { reviewBatch(); return }
        guard !viewingApproval, result?.sid == nil else { return }
        batch = nil
        if !skill {
            guard current != nil, !noMatches, !hiddenSession, let preview else {
                error = L("请先在左侧选择一段会话，等预览加载完成后再导入。")
                return
            }
            guard preview.source == source else {
                error = L("文件格式与来源目录不符，请检查会话所在目录。")
                return
            }
            guard possible else {
                error = preview.block ?? L("没有可迁移文本，或文件与所选来源不符。可导出历史记录为 Markdown。")
                return
            }
            result = nil
            if !validProject {
                // A bare file panel would not say why it opened. Explain first.
                askFolder = true
                return
            }
        } else if !possible { return }
        accept = false
        sessionPlan = nil
        if skill {
            guard let path = preview?.destination else { return }
            destination = path
            confirm = true
        } else {
            preparePlan()
        }
    }

    private func preparePlan() {
        let reviewed = preview?.token
        sessionPlan = nil
        perform(L("正在准备导入…")) {
            do {
                let plan = try await self.retryingStale { try await self.request("plan") }
                guard let path = plan.destination, plan.sid != nil, plan.plannedAt != nil else {
                    throw NSError(domain: "Relay", code: 4, userInfo: [NSLocalizedDescriptionKey: L("Relay 已更新，请退出旧窗口并重新打开新版应用。")])
                }
                if self.preview?.token != reviewed { self.accept = false }
                self.sessionPlan = plan
                self.destination = path
                self.confirm = true
            } catch {
                // The alert belongs to the main window, which an open sheet would cover.
                if self.confirm {
                    self.confirm = false
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
                throw error
            }
        }
    }

    // The Claude Code path depends on the project, so a new choice always needs a new plan.
    func changeReviewedProject(_ path: String) {
        guard !skill, confirm, !blocking, let current, Self.isFolder(path), path != project else { return }
        sessionProjects[current.id] = path
        preparePlan()
    }

    func apply() {
        guard batch == nil, possible && !busy && confirm, !skill || preview?.needsRiskReview != true || accept, skill || (sessionPlan != nil && (preview?.partial != true || accept)) else { return }
        confirm = false
        perform(skill ? nil : L("正在导入会话…")) {
            let path = self.current?.id
            do {
                self.result = try await self.request("apply")
            } catch {
                if self.skill { try? await self.loadIndex(keeping: path) }
                else if (error as NSError).code == Self.staleCode {
                    self.show(try await self.request("preview"))
                    throw NSError(domain: "Relay", code: 6, userInfo: [NSLocalizedDescriptionKey:
                        L("这段会话刚有新内容，预览已更新。请核对后重新导入。")])
                }
                throw error
            }
            if self.skill {
                self.filter = "all"
                try await self.loadIndex(keeping: path)
            }
        }
    }

    // Rows checked for one transfer. Highlighting a row to read it is separate, and each page keeps its own checks.
    @Published private var checkedSkills = Set<String>()
    @Published private var checkedSessions = Set<String>()
    private(set) var checked: Set<String> {
        get { skill ? checkedSkills : checkedSessions }
        set { if skill { checkedSkills = newValue } else { checkedSessions = newValue } }
    }
    @Published var batch: Batch?
    private var batchAccept: Bool { batch?.accept == true }
    private var checkAnchor: String?
    func canChoose(_ item: Entry) -> Bool {
        guard !item.managed, item.approval != true, tourPart != .sessions else { return false }
        return item.status == "ready" || !skill && item.status == "warning"
    }
    // Checked, but not transferable now. Kept in case the destination or the file changes again.
    var unavailableChoices: Int { entries.filter { checked.contains($0.id) && $0.status != nil && !canChoose($0) }.count }
    var chosen: [Entry] { entries.filter { checked.contains($0.id) && canChoose($0) } }
    private var choosable: [Entry] { matches.filter(canChoose) }
    var canChooseMore: Bool { choosable.contains { !checked.contains($0.id) } }
    func chooseAll() { if !blocking && !confirm { checked.formUnion(choosable.map(\.id)) } }
    func clearChosen() { if !blocking && !confirm { checked.removeAll() } }

    func toggleChosen(_ item: Entry, range: Bool = false) {
        guard !blocking, !confirm else { return }
        guard canChoose(item) else { checked.remove(item.id); return }
        let rows = matches
        if range, let a = rows.firstIndex(where: { $0.id == checkAnchor ?? current?.id }), let b = rows.firstIndex(where: { $0.id == item.id }) {
            checked.formUnion(rows[min(a, b)...max(a, b)].filter(canChoose).map(\.id))
        } else if !checked.insert(item.id).inserted { checked.remove(item.id) }
        checkAnchor = item.id
    }

    // Re-read every chosen item now, so the review shows what will really be written.
    private func reviewBatch() {
        let picked = chosen, sessions = !skill
        result = nil
        batch = nil
        perform(sessions ? L("正在检查会话…") : L("正在检查 Skills…")) {
            var items = [BatchItem](), names = Set<String>()
            for (n, entry) in picked.enumerated() {
                self.progress = (sessions ? L("正在检查会话…") : L("正在检查 Skills…")) + " \(n + 1) / \(picked.count)"
                var item = BatchItem(entry: entry, target: sessions ? self.sessionTarget(entry.client!) : self.target)
                if sessions { await self.inspectSession(&item) } else { await self.inspectSkill(&item, names: &names) }
                items.append(item)
            }
            self.batch = Batch(sessions: sessions, items: items)
            self.confirm = true
        }
    }

    private func inspectSkill(_ item: inout BatchItem, names: inout Set<String>) async {
        do {
            let entry = item.entry
            let reply = try await request("preview", job: item)
            let keys = Set([URL(fileURLWithPath: entry.path).lastPathComponent, entry.logical ?? entry.title]
                .map { $0.precomposedStringWithCanonicalMapping.lowercased() })
            if reply.status != "ready" || reply.token == nil || reply.destination == nil {
                item.state = .skipped(reply.block ?? L("无法复制"))
            } else if !names.isDisjoint(with: keys) {
                item.state = .skipped(L("与选中的另一项同名，只复制前一项"))
            } else {
                names.formUnion(keys)
                item.token = reply.token!
                item.destination = reply.destination!
                item.files = reply.resources?.count ?? 0
                item.risks = reply.risks ?? [:]
            }
        } catch { item.state = .skipped(error.localizedDescription) }
    }

    private func inspectSession(_ item: inout BatchItem) async {
        do {
            let reply = try await request("preview", job: item)
            item.messages = reply.messages?.count ?? 0
            guard reply.source == item.entry.client, item.messages > 0, let token = reply.token else {
                item.messages = 0
                item.state = .skipped(L("没有可迁移的文本"))
                return
            }
            item.token = token
            item.partial = reply.partial == true
            item.lossy = item.partial || (reply.media ?? 0) + (reply.redacted ?? 0) > 0
            item.original = reply.cwd ?? ""
            if item.project.isEmpty {
                // The same rule as a single import: an explicit choice, then the original folder.
                let original = demo ? sandbox.appendingPathComponent("Aurora").path : reply.cwd ?? ""
                item.project = [sessionProjects[item.id], original].compactMap { $0 }.first(where: Self.isFolder) ?? ""
            }
        } catch { item.state = .skipped(error.localizedDescription); return }
        await planSession(&item)
    }

    private func planSession(_ item: inout BatchItem, retry: Bool = true) async {
        guard !item.project.isEmpty else { item.state = .needsProject; return }
        do {
            let plan = try await request("plan", job: item)
            guard let path = plan.destination, let sid = plan.sid, let time = plan.plannedAt else {
                item.state = .skipped(L("无法导入"))
                return
            }
            (item.destination, item.sid, item.plannedAt, item.state) = (path, sid, time, .ready)
        } catch let error as NSError where retry && error.code == Self.staleCode {
            // Still in use: read the new content once, then plan again.
            do {
                let reply = try await request("preview", job: item)
                item.token = reply.token ?? ""
                item.messages = reply.messages?.count ?? 0
                item.partial = reply.partial == true
            } catch { item.state = .skipped(error.localizedDescription); return }
            await planSession(&item, retry: false)
        } catch { item.state = .skipped(error.localizedDescription) }
    }

    func chooseBatchProject(_ ids: [String]) {
        guard !demo, !blocking, batch?.phase == .review else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = L("选择目录")
        panel.message = L("选择恢复会话时使用的本地工程目录")
        if let start = batch?.items.first(where: { ids.contains($0.id) })?.project, Self.isFolder(start) {
            panel.directoryURL = URL(fileURLWithPath: start)
        }
        if panel.runModal() == .OK, let path = panel.url?.path { setBatchProject(ids, path) }
    }

    func setBatchProject(_ ids: [String], _ path: String) {
        guard confirm, !blocking, batch?.phase == .review, batch?.sessions == true, Self.isFolder(path) else { return }
        perform {
            for i in self.batch!.items.indices where ids.contains(self.batch!.items[i].id) && self.batch!.items[i].messages > 0 {
                var item = self.batch!.items[i]
                self.sessionProjects[item.id] = path
                item.project = path
                await self.planSession(&item)
                self.batch!.items[i] = item
            }
        }
    }

    // Each item stands alone. A failure never undoes or hides the ones that worked.
    func applyBatch() {
        guard confirm, !busy, let plan = batch, plan.canApply, plan.sessions != skill else { return }
        batch?.phase = .copying
        perform {
            for i in self.batch!.items.indices where self.batch!.items[i].state == .ready {
                if self.batch!.stopping { break }
                do {
                    let reply = try await self.request("apply", job: self.batch!.items[i])
                    self.batch!.items[i].state = reply.saved != nil ? .copied : .failed(plan.sessions ? L("无法导入") : L("无法复制"))
                    self.batch!.items[i].resume = reply.resume
                    // Unchecking finished items keeps a retry from creating duplicates.
                    if reply.saved != nil { self.checked.remove(self.batch!.items[i].id) }
                } catch let error as NSError {
                    self.batch!.items[i].state = .failed(plan.sessions && error.code == Self.staleCode ?
                        L("这段会话刚有新内容，请重新导入这一项。") : error.localizedDescription)
                }
            }
            self.batch!.phase = .done
            if self.tourPart == .skills && self.batch!.copied > 0 { self.tourPart = .done }
            // The outcome is already on screen. A failed refresh must not replace it.
            try? await self.loadIndex(keeping: self.current?.id)
        }
    }

    func toggleDemo() {
        guard !blocking else { return }
        installations = []
        demo.toggle()
        roots = demo ? [:] : preferences.read()
        refresh()
    }

    func seed() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: sandbox, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(atPath: sandbox.appendingPathComponent("Aurora").path, withIntermediateDirectories: true)
        let samples = [
            ["优化搜索结果的排序", "先把标题完全匹配的项目放在最前，同分时按最近打开的时间排序。", "离线时也能用吗？", "可以。排序只依赖本地索引，断网测试已经通过。下一步再检查空查询。"],
            ["整理深色模式的配色", "已调整侧栏和工具栏的对比度。"],
            ["检查导出文件的命名", "文件名已加上日期，重复文件会提示冲突。"],
            ["补全快捷键说明", "已在帮助菜单中整理了常用操作。"],
            ["简化首次启动流程", "首次启动先展示本地项目。"]]
        for client in ["codex", "claude"] {
            let base = sandbox.appendingPathComponent("." + client)
            for (n, messages) in samples.enumerated() {
                let group = ["Aurora", "Compass", "Aurora", "Studio", "Compass"][n]
                let folder = base.appendingPathComponent(client == "codex" ? "sessions/2026/12/01" : "projects/demo")
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent("rollout-\(n).jsonl")
                var data = Data()
                for (i, sample) in messages.enumerated() {
                    let text = (touring || CommandLine.arguments.contains("--verify-docs")) ? L(sample) : sample  // Fixtures stay fixed. The tour speaks the reader's language.
                    let role = i % 2 == 0 ? "user" : "assistant"
                    let message: [String: Any] = ["type": "message", "role": role, "content": text]
                    var row: [String: Any] = ["cwd": "/demo/" + group, "timestamp": "2026-12-01T10:0\(i):00Z"]
                    if client == "codex" { row["type"] = "response_item"; row["payload"] = message }
                    else { row["type"] = role; row["message"] = message }
                    data.append(try JSONSerialization.data(withJSONObject: row))
                    data.append(10)
                }
                try data.write(to: url)
                try fm.setAttributes([.modificationDate: Date().addingTimeInterval(Double(-n * 84800))], ofItemAtPath: url.path)
            }
            let sampleRoots = client == "codex" ?
                [".codex/skills/api-design", ".agents/skills/code-review", ".codex/skills/shared-guide", ".codex/skills/design-audit", ".codex/skills/writing-guide",
                 "Aurora/.agents/skills/release-notes", "Aurora/.agents/skills/test-plan"] :
                [".claude/skills/shared-guide", ".claude/skills/test-plan", "Aurora/.claude/skills/weekly-review"]
            if client == "claude" {
                let sync = base.appendingPathComponent("skills/synced/demo")
                var items = [[String: String]]()
                for name in ["built-in-browser", "color-study", "report-tools"] {
                    let folder = sync.appendingPathComponent(name)
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    try Data("Demo".utf8).write(to: folder.appendingPathComponent("SKILL.md"))
                    items.append(["name": name, "source": name == "built-in-browser" ? "anthropic-example" : "anthropic"])
                }
                try JSONSerialization.data(withJSONObject: ["skills": items]).write(to: sync.appendingPathComponent("manifest.json"))
                if CommandLine.arguments.contains("--synced-only") { continue }
            }
            for path in sampleRoots {
                let folder = sandbox.appendingPathComponent(path)
                let name = folder.lastPathComponent
                if name == "release-notes" {
                    let files = [
                        "SKILL.md": """
                        ---
                        name: release-notes
                        description: Draft clear release notes from a list of changes.
                        ---

                        # Release notes

                        Turn recent commits into a concise changelog for your users.

                        ---

                        ## Workflow

                        1. Review commits for user-facing changes.
                        2. Group changes into clear, high-level themes.
                        3. Write a short summary in a friendly, direct tone.

                        ## Example

                        ~~~markdown
                        ## Release notes

                        ### 1.4.0
                        - Add PDF export for reports.
                        - Improve performance when loading large files.
                        - Fix a crash when closing the window.
                        ~~~

                        ## Before publishing

                        Check version numbers and links against the release branch. Ask the maintainer to confirm any breaking changes.
                        """,
                        "references/style.md": """
                        # Style guide

                        Lead with the change users will notice. Keep each item to one sentence.

                        ## Voice

                        - Prefer active verbs and specific nouns.
                        - Keep interface labels consistent with the product.
                        - Explain the effect of a fix in plain language.
                        """,
                        "references/examples.md": "# Examples\n\n- Save a report as a PDF.\n- Reopen recent files from the File menu.",
                        "scripts/collect.py": "# Demo source file. Preview only.\n\ndef collect(changes):\n    return [line.strip() for line in changes if line.strip()]\n",
                        "templates/notes.md": "# Release notes\n\n## Highlights\n\n## Fixes",
                        "LICENSE": "Example materials for local testing. No external assets are included."
                    ]
                    for (file, text) in files {
                        if touring && file.hasPrefix("scripts/") { continue }
                        let url = folder.appendingPathComponent(file)
                        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try text.write(to: url, atomically: true, encoding: .utf8)
                    }
                    continue
                }
                try fm.createDirectory(at: folder.appendingPathComponent("references"), withIntermediateDirectories: true)
                try "---\nname: \(name)\ndescription: 检查界面层级、键盘操作与明暗模式。\n---\n\n# 界面检查\n\n按操作顺序列出发现，并标明需要复测的步骤。\n".write(to: folder.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
                try "检查窗口大小与文字对比度。".write(to: folder.appendingPathComponent("references/checklist.md"), atomically: true, encoding: .utf8)
            }
        }
    }
}
