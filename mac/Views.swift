import SwiftUI

extension Color {
    static let ink = Color(nsColor: .labelColor)
    static let muted = Color(nsColor: .secondaryLabelColor)
    static let paper = Color(nsColor: .textBackgroundColor)
    static let accent = Color(nsColor: .systemBlue)
}

struct Client: View {
    let name: String
    var body: some View {
        HStack(spacing: 7) {
            AgentMark(id: Harness.all.first { $0.name == name }?.id ?? "codex")
            Text(name).fontWeight(.medium)
        }.fixedSize()
    }
}

// Selectable attributed text and horizontal code scrollers have their own tracking
// areas. Observe movement in window coordinates without taking clicks from them.
private struct BubblePointer: NSViewRepresentable {
    @Binding var inside: Bool

    final class Region: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var monitor: Any?
        private var active = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                guard let self else { return event }
                let over = event.window === self.window && self.bounds.intersection(self.visibleRect).contains(self.convert(event.locationInWindow, from: nil))
                if over != self.active {
                    self.active = over
                    self.changed(over)
                }
                return event
            }
        }
    }
    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) { view.changed = { inside = $0 } }
}

struct Bubble: View {
    let message: Message
    let client: String
    let expanded: Bool
    let toggle: () -> Void
    let transcript: Bool
    let toggleTranscript: () -> Void
    let thought: Bool
    let toggleThought: () -> Void
    var user: Bool { message.role == "user" }
    @State private var hovering = false

    var body: some View {
        let sent = Date.parse(message.timestamp)
        let role = user ? L("你") : client
        HStack(alignment: .top, spacing: 0) {
            if user { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 10) {
                if message.voice != nil { VoiceBadge() }
                if let thinking = message.thinking { ThinkingNote(text: thinking, expanded: thought, toggle: toggleThought) }
                let full = message.voice?.request ?? message.text
                if !full.isEmpty {
                    MessageMarkdown(value: expanded ? full : (message.excerpt ?? full))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if message.excerpt != nil {
                    Button(action: toggle) {
                        HStack(spacing: 5) {
                            Text(expanded ? L("收起") : L("展开"))
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }.font(.system(size: 13, weight: .medium)).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Color.codeBlue)
                        .accessibilityValue(expanded ? L("已展开") : L("已折叠"))
                }
                if let lines = message.voice?.transcript, !lines.isEmpty {
                    VoiceTranscript(lines: lines, expanded: transcript, toggle: toggleTranscript)
                }
            }.padding(.horizontal, 16).padding(.vertical, 13)
                .background(user ? Color.accent.opacity(0.125) : Color.gray.opacity(0.105),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contextMenu {
                    Button(L("复制原文")) { MessageMarkdown.copy(message.text) }
                }
                .background(BubblePointer(inside: $hovering))
                .onHover { hovering = $0 }
                .accessibilityAction(named: Text(L("复制原文"))) { MessageMarkdown.copy(message.text) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(verbatim: role))
                .accessibilityValue(Text(verbatim: sent?.formatted(date: .abbreviated, time: .shortened) ?? ""))
            // Keep the same trailing gutter even when a record has no valid timestamp.
            VStack(spacing: 1) {
                if let sent {
                    if !Calendar.current.isDateInToday(sent) {
                        Text(sent, format: .dateTime.month(.twoDigits).day(.twoDigits))
                    }
                    Text(sent, format: .dateTime.hour().minute())
                }
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: 58, height: 44, alignment: .center)
            .opacity(hovering ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
            if !user { Spacer(minLength: 40) }
        }
    }
}

extension Date {
    static func row(_ seconds: Double) -> String {
        let date = Date(timeIntervalSince1970: seconds)
        let style = Date.FormatStyle(locale: Locale(identifier: Strings.lang)).month(.twoDigits).day(.twoDigits)
        return date.formatted(Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? style : style.year())
    }

    static func parse(_ s: String) -> Date? {
        guard !s.isEmpty else { return nil }
        return try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: s.contains(".")))
    }
}

struct SessionRow: View {
    @EnvironmentObject var m: Library
    let item: Entry
    // As in Finder: every row keeps a gutter for the arrow, and each level is indented once more.
    // A list without any subtasks gives that space to the titles.
    let tree: Bool
    private var gutter: CGFloat { tree ? 20 : 2 }
    private static func inset(_ depth: Int) -> CGFloat { CGFloat(min(depth, 3)) * 15 }

    var body: some View {
        let selected = m.current?.id == item.id
        let inset = ChoiceBox.width + Self.inset(item.indent ?? 0)
        VStack(alignment: .leading, spacing: 1) {
            Button { ChoiceBox.click(item, m) { m.select(item) } } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        AgentMark(id: item.client ?? m.source, size: 17)
                        Text(verbatim: item.displayTitle).font(.system(size: 14, weight: selected ? .semibold : .medium))
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        if item.approval == true {
                            Image(systemName: "checkmark.shield.fill").help(L("自动审批"))
                        } else if item.status == "blocked" || item.status == "unreadable" {
                            Image(systemName: "nosign").help(item.status == "unreadable" ? L("无法读取，请重新加载") : L("不可迁移"))
                        }
                    }
                    HStack(spacing: 5) {
                        if item.record == .subagent {
                            Image(systemName: "arrow.turn.down.right").imageScale(.small)
                            Text(verbatim: item.agentCaption).lineLimit(1).help(item.agentLabel)
                        } else {
                            Image(systemName: item.record == .unknown ? "questionmark.circle" : "folder").imageScale(.small)
                                .help(item.record.label)
                            Text(verbatim: item.section).lineLimit(1).truncationMode(.middle)
                        }
                        if let count = item.childCount, count > 0 {
                            Text("· " + String(count) + (count == 1 && Strings.lang == "en" ? " subtask" : L(" 个子任务"))).lineLimit(1).fixedSize()
                        }
                        Spacer(minLength: 6)
                        if item.date > 0 {
                            HStack(spacing: 4) {
                                Text(Date.row(item.date))
                                if item.approval == true {
                                    Text(Date(timeIntervalSince1970: item.date), format: .dateTime.hour().minute())
                                }
                            }.monospacedDigit().fixedSize()
                        }
                    }.font(.system(size: 12)).foregroundStyle(selected ? Color.white.opacity(0.82) : Color.muted)
                }.padding(.leading, gutter + inset).padding(.trailing, 11).padding(.vertical, 10)
                    .foregroundStyle(selected ? Color.white : Color.ink)
                    .background(selected ? Color.selectionBlue : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(Text(verbatim: Harness.spec(item.client ?? m.source).name + " · " + item.displayTitle)).help(item.displayTitle + "\n" + item.path)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .overlay(alignment: .leading) { ChoiceBox(item: item) }
                .tourTarget(m.isTourRow(item))
                .overlay(alignment: .topLeading) {
                    if let count = item.childCount, count > 0 {
                        let expanded = m.expandedThreads.contains(item.id)
                        Button { m.toggleChildren(item) } label: {
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                                .foregroundStyle(selected ? Color.white : Color.muted)
                                .frame(width: gutter, height: 38).contentShape(Rectangle())
                        }.buttonStyle(.plain).padding(.leading, inset)
                            .help(expanded ? L("收起子任务") : L("展开子任务"))
                            .accessibilityLabel(Text(L("子任务") + " " + String(count)))
                            .accessibilityValue(expanded ? L("已展开") : L("已折叠"))
                    }
                }
            ForEach(item.more ?? []) { more in
                Button { m.revealTasks(more.parent) } label: {
                    Text(L("显示其余子任务") + " · " + String(more.count)).font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color.codeBlue)
                    .padding(.leading, ChoiceBox.width + gutter + Self.inset(more.indent))
            }
        }
    }
}

struct SessionDetail: View {
    @EnvironmentObject var m: Library
    let item: Entry
    let data: Reply
    @State private var report = false

    var body: some View {
        let messages = data.messages ?? []
        let source = Harness.all.first { $0.id == data.source } ?? Harness.spec(m.source)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    AgentMark(id: source.id, size: 26)
                    Text(verbatim: item.title).font(.system(size: 21, weight: .semibold)).lineLimit(1)
                        .truncationMode(.middle).help(item.title + "\n" + m.shortPath(item.path))
                }.accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: source.name + " · " + item.title))
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 7) {
                    if item.record == .subagent {
                        Image(systemName: "arrow.turn.down.right")
                        Text(verbatim: item.agentLabel).lineLimit(1).help(item.agentLabel)
                        if item.identity?.agentRole?.isEmpty != false {
                            Text(L("未记录角色")).fixedSize()
                        }
                        if let path = item.identity?.agentPath, !path.isEmpty {
                            Text(verbatim: path).lineLimit(1).truncationMode(.middle).help(path)
                        }
                    } else {
                        origin
                    }
                    Text("·")
                    Text(String(messages.count) + L(" 条可见消息")).fixedSize()
                }.font(.callout).foregroundStyle(.secondary)
            }.padding(.horizontal, 26).frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
            if warning {
                banner
                Divider()
            } else {
                Divider().padding(.horizontal, 22)
            }
            Group {
                if messages.isEmpty {
                    ContentUnavailableView(L("没有可迁移的文本"), systemImage: "text.bubble",
                        description: Text(L("可导出历史记录为 Markdown，核对非文本内容和未识别的记录。")))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            ForEach(messages.indices, id: \.self) { i in
                                Bubble(message: messages[i], client: source.name,
                                       expanded: m.expandedMessages.contains(i), toggle: { m.toggleMessage(i) },
                                       transcript: m.expandedTranscripts.contains(i), toggleTranscript: { m.toggleTranscript(i) },
                                       thought: m.expandedThoughts.contains(i), toggleThought: { m.toggleThought(i) })
                            }
                        }.padding(.horizontal, 28).padding(.vertical, 23)
                    }.id(item.id)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            if let result = m.result {
                Receipt(data: result).id(result.saved)
            } else {
                HStack(spacing: 12) {
                    compatibility
                    Spacer(minLength: 0)
                    Button { m.choose() } label: {
                        Label(!m.validProject ? L("选择目标工程…") : L("目标工程  ") + URL(fileURLWithPath: m.project).lastPathComponent,
                              systemImage: "folder")
                            .lineLimit(1).truncationMode(.middle)
                    }.disabled(m.demo).help(m.project).controlSize(.large)
                        .frame(maxWidth: 240, alignment: .trailing)
                }.padding(.horizontal, 22).frame(minHeight: 60).background(Color.fileSurface)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // The folder the session was recorded in, even when it no longer exists.
    @ViewBuilder private var origin: some View {
        if let cwd = data.cwd, !cwd.isEmpty {
            HStack(spacing: 7) {
                Image(systemName: m.folderMissing ? "folder.badge.questionmark" : "folder")
                Text(verbatim: m.shortPath(cwd)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                if m.folderMissing { Text(L("文件夹已不存在")).fixedSize() }
            }.foregroundStyle(m.folderMissing ? Color.orange : Color.muted)
                .help(L("会话原来的工程文件夹") + "\n" + m.shortPath(cwd))
        } else {
            Image(systemName: "folder")
            Text(verbatim: item.section).lineLimit(1).truncationMode(.middle)
        }
    }

    private var mismatch: Bool { data.source != m.source && data.source != "auto" }
    private var warning: Bool {
        mismatch || data.partial == true || (data.messages ?? []).isEmpty || (data.media ?? 0) + (data.redacted ?? 0) > 0
    }

    // Anything lost beyond the usual tools and attachments is stated before the messages, not below them.
    private var banner: some View {
        HStack(spacing: 0) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(.trailing, 9)
            Text(mismatch ? L("文件格式与来源目录不符，请检查会话所在目录。") : L("部分内容无法迁移，"))
                .fontWeight(.medium).lineLimit(2)
            details.fontWeight(.medium)
            Spacer(minLength: 0)
        }.font(.system(size: 13)).padding(.horizontal, 26).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
            .background(Color.orange.opacity(0.14))
            .accessibilityElement(children: .contain)
    }

    private var compatibility: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle").foregroundStyle(Color.muted)
            Text(L("仅迁移对话文字，不含工具调用和附件")).lineLimit(2)
            if !warning { details }
        }.font(.system(size: 13))
    }

    private var details: some View {
        Button(L("查看详情")) { report.toggle() }.buttonStyle(.link).fixedSize()
            .popover(isPresented: $report) {
                TransferSummary(messages: data.messages?.count ?? 0, omitted: data.omitted ?? [:])
            }
    }
}

struct Receipt: View {
    @EnvironmentObject var m: Library
    let data: Reply
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(data.sid != nil ? L("新会话已创建") : (m.skill ? L("Skill 已复制") : L("文件已导出")),
                  systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
            if data.resume != nil {
                Text(L("复制恢复命令，粘贴到终端运行，即可继续这段会话。")).foregroundStyle(.secondary)
            }
            Text(data.sid ?? m.shortPath(data.saved ?? "")).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            HStack {
                Button(L("在 Finder 中显示")) {
                    if let saved = data.saved { Library.reveal([saved]) }
                }
                Spacer()
                // Resuming is the next step after an import. Otherwise there is nothing left to do.
                if let cmd = data.resume {
                    Button(L("完成")) { m.result = nil }
                    Button(copied ? L("已复制") : L("复制恢复命令")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cmd, forType: .string)
                        copied = true
                        m.tourCopiedCommand()
                    }.help(cmd).buttonStyle(.borderedProminent).tourTarget(m.tourStage == .resume)
                } else {
                    Button(L("完成")) { m.result = nil }.buttonStyle(.borderedProminent)
                }
            }.disabled(m.blocking)
        }.padding(.horizontal, 29).padding(.vertical, 18)
    }
}

private struct TransferEndpoint: View {
    let label: String
    let client: String
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 12) {
                Text(label).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary).frame(minWidth: 54, alignment: .leading)
                Client(name: client)
            }
            Text(verbatim: path)
                .font(.system(size: 12, design: .monospaced)).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled).help(path)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(15)
    }
}

// Shown before the system file panel, so the user knows what is being asked and why.
struct MissingFolder: View {
    @EnvironmentObject var m: Library
    var body: some View {
        let cwd = m.preview?.cwd ?? ""
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 13) {
                Image(systemName: "folder.badge.questionmark").font(.system(size: 27)).foregroundStyle(.orange)
                Text(cwd.isEmpty ? L("为这段会话选择工程文件夹") : L("找不到原来的工程文件夹")).font(.title2.bold())
            }
            if !cwd.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("原来的位置")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    Text(verbatim: m.shortPath(cwd)).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.fileSurface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.gray.opacity(0.22)))
            }
            VStack(alignment: .leading, spacing: 9) {
                Text(cwd.isEmpty ? L("这段会话没有记录它在哪个文件夹里进行。") : L("它可能被移动、改名或删除了，也可能在没有连接的硬盘上。"))
                Text(verbatim: m.to + L(" 需要在一个文件夹里继续这段会话，之后的文件读写都会在那里进行。请选择项目现在的位置，或任意一个你想用的文件夹。"))
                Text(L("对话内容不受影响，选好后还会再让你确认一次。")).foregroundStyle(.secondary)
            }.lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("取消")) { m.askFolder = false }.keyboardShortcut(.cancelAction)
                Button(L("选择文件夹…")) { m.chooseMissingFolder() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.controlSize(.large)
        }.padding(25).frame(width: 500).background(Color(nsColor: .windowBackgroundColor))
    }
}

struct Review: View {
    @EnvironmentObject var m: Library

    private var routes: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                TransferEndpoint(label: L("来源"), client: m.from, path: m.demo ? m.shortPath(m.current?.path ?? "") : m.current?.path ?? "")
                Divider().padding(.horizontal, 15)
                TransferEndpoint(label: L("目标"), client: m.to, path: m.demo ? m.shortPath(m.destination) : m.destination)
                if !m.skill {
                    Divider().padding(.horizontal, 15)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 7) {
                            Label(L("在此工程中恢复"), systemImage: "folder").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(verbatim: m.demo ? m.shortPath(m.project) : m.project)
                                .font(.system(size: 12, design: .monospaced)).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Button(L("更改工程…")) { m.choose() }.disabled(m.demo || m.blocking)
                    }.padding(15)
                }
            }
            .background(Color.fileSurface, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.gray.opacity(0.22)))
        }.fixedSize(horizontal: false, vertical: true)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !m.skill {
                Text(String(m.preview?.messages?.count ?? 0) + L(" 条可见消息将写入新会话。不会执行历史命令或修改原文件。"))
                Text(L("请核对每个工程及历史来源。继续对话时，客户端可能向模型服务发送历史。")).foregroundStyle(.secondary)
            } else {
                if let state = m.clientState(m.target), state.state != "installed", !m.demo {
                    Label(state.label + " · " + L("只写入目录，不安装客户端。"), systemImage: "info.circle")
                        .foregroundStyle(.orange)
                }
                Text(L("按原样复制 ") + String(m.preview?.resources?.count ?? 0) + L(" 个文件。请先确认脚本及配置可信，目标客户端可能自动加载 Skill。"))
                if let risks = m.preview?.risks, !risks.isEmpty {
                    SkillWarnings(risks: risks)
                    Toggle(L("我已核对标记文件，信任原始内容并继续复制"), isOn: $m.accept)
                }
            }
        }.lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(m.skill ? L("确认复制 Skill") : L("确认导入会话")).font(.title2.bold())
                Text(verbatim: m.current?.title ?? "").foregroundStyle(.secondary).lineLimit(2)
            }
            ViewThatFits(in: .vertical) {
                routes
                ScrollView { routes }.frame(height: 350)
            }.frame(maxHeight: 360).fixedSize(horizontal: false, vertical: true)
            notes
            if m.preview?.partial == true {
                Toggle(L("我已核对缺失记录，继续导入其余文本"), isOn: $m.accept)
            }
            TourStrip()
            HStack {
                Spacer()
                Button(L("取消")) { m.confirm = false }.keyboardShortcut(.cancelAction)
                Button(m.skill ? L("确认复制") : L("确认导入")) { m.apply() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(m.blocking || ((m.preview?.partial == true || m.preview?.needsRiskReview == true) && !m.accept))
                    .tourRing(m.tourStage == .confirm)
            }.controlSize(.large)
        }.padding(25).frame(width: 604)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
