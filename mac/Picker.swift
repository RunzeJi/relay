import SwiftUI

struct AgentMark: View {
    let id: String
    var body: some View {
        Group {
            if let icon = Self.icons[id] {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: Harness.spec(id).symbol).resizable().scaledToFit()
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }

    var size: CGFloat = 21
    private static let icons: [String: NSImage] = {
        var result = [String: NSImage]()
        let bundles: [String: [String]] = [
            "codex": ["com.openai.codex"], "opencode": ["ai.opencode.desktop", "ai.opencode.desktop.beta"],
            "antigravity": ["com.google.antigravity", "com.google.antigravity.ide"]
        ]
        for spec in Harness.all {
            // Documentation uses only the attributed static set, never machine-specific artwork.
            let installed = CommandLine.arguments.contains("--demo") ? [] : (bundles[spec.id] ?? [])
            for identifier in installed {
                // Grok Build shares an ID with Cursor, so use the bundled Grok mark.
                guard let url = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).first(where: {
                    $0.lastPathComponent.caseInsensitiveCompare(spec.name + ".app") == .orderedSame &&
                    Bundle(url: $0)?.bundleIdentifier == identifier
                }) else { continue }
                result[spec.id] = NSWorkspace.shared.icon(forFile: url.path)
                break
            }
            if result[spec.id] == nil, let url = Bundle.main.url(forResource: spec.id, withExtension: "png", subdirectory: "Brands"),
               let icon = NSImage(contentsOf: url) {
                icon.isTemplate = ["pi", "opencode", "grok"].contains(spec.id)
                result[spec.id] = icon
            }
        }
        return result
    }()
}

struct AgentPicker: View {
    @EnvironmentObject var m: Library
    let source: Bool
    var side: String { source ? "source" : "target" }
    var shown: Binding<Bool> {
        Binding(get: { m.openedPicker == side }, set: { m.openedPicker = $0 ? side : nil })
    }
    // Checked sessions from several clients may still have different destinations.
    var id: String? { source ? m.source : m.skill ? m.target : m.routeTarget }

    var body: some View {
        Button { m.openedPicker = side } label: {
            HStack(spacing: 7) {
                if let id { AgentMark(id: id) }
                Text(id.map { Harness.spec($0).name } ?? L("各自的目标")).font(.system(size: 14, weight: .medium)).lineLimit(1).fixedSize()
                Spacer(minLength: 1)
                if let id, let state = m.clientState(id), state.state != "installed" && !m.demo {
                    Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium))
            }.padding(.horizontal, 12).frame(width: 180, height: 33)
                .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.36)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help((source ? L("来源") : L("目标")) + (id.map { " · " + m.root($0) } ?? ""))
            .popover(isPresented: shown) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(m.skill ? (source ? L("Skill 来源") : L("Skill 目标")) : (source ? L("会话来源") : L("会话目标"))).font(.headline).padding(8)
                    ForEach(m.availableClients) { item in
                        Button {
                            m.openedPicker = nil
                            if item.id == id { return }
                            if !m.skill { m.setSessionTarget(item.id); return }
                            if item.id == (source ? m.target : m.source) { m.changePair(m.target, m.source) }
                            else { m.changePair(source ? item.id : m.source, source ? m.target : item.id) }
                        } label: {
                            HStack(spacing: 12) {
                                AgentMark(id: item.id)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(Harness.spec(item.id).name).fontWeight(.medium)
                                        Spacer()
                                        Text(m.demo ? L("示例") : item.label)
                                            .foregroundStyle(item.state == "installed" ? Color.green : Color.muted)
                                            .font(.caption)
                                    }
                                    Text(m.shortPath(item.evidence.isEmpty ? m.root(item.id) : item.evidence))
                                        .foregroundStyle(.secondary).font(.caption).lineLimit(1).truncationMode(.middle)
                                }
                                Image(systemName: "checkmark").foregroundStyle(Color.accent)
                                    .opacity(item.id == id ? 1 : 0)
                            }.padding(9).contentShape(Rectangle())
                                .background(item.id == id ? Color.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain).help(m.root(item.id))
                    }
                    Divider()
                    Text(m.skill ? L("检测不运行客户端。未检出时仍可选择本地 Skill 目录。") : L("Relay 会记住每个来源的目标。导入 OpenCode 需要先安装 OpenCode 2。"))
                        .font(.callout).foregroundStyle(.secondary).padding(7).fixedSize(horizontal: false, vertical: true)
                }.frame(width: 310).padding(10).background(Color(nsColor: .windowBackgroundColor))
            }
    }
}

// Dedicated drag surface between the native window buttons and the route.
// Its width stops before the first picker.
struct ToolbarDragArea: NSViewRepresentable {
    final class Handle: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

// Keep the client route centered whenever it fits. At narrow widths reserve
// the measured action group first, including its export or file-pane control.
private struct ToolbarLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 950, height: 54)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let drag = subviews[0], route = subviews[1], actions = subviews[2]
        let right = bounds.maxX - 16
        let leftOfActions = right - actions.sizeThatFits(.unspecified).width
        let routeWidth = route.sizeThatFits(.unspecified).width
        let start = min(bounds.midX - routeWidth / 2, leftOfActions - 16 - routeWidth)
        drag.place(at: CGPoint(x: bounds.minX + 82, y: bounds.minY),
                   proposal: ProposedViewSize(width: max(0, start - bounds.minX - 90), height: bounds.height))
        route.place(at: CGPoint(x: start, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        actions.place(at: CGPoint(x: right, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
    }
}

struct WorkspaceToolbar: View {
    @EnvironmentObject var m: Library

    private var hasSession: Bool { !m.noMatches && !m.hiddenSession && !m.busy && m.current != nil && m.preview != nil }
    private var hasText: Bool { hasSession && m.preview?.messages?.isEmpty == false }

    var body: some View {
        ToolbarLayout {
            ToolbarDragArea().accessibilityHidden(true)
            HStack(spacing: 15) {
                if !m.skill {
                    if !m.chosen.isEmpty {
                        // Several sessions are waiting. Mixed directions are listed one by one in the review.
                        if m.routeSources.count == 1 { Client(name: Harness.spec(m.routeSources[0]).name) }
                        else { ForEach(m.routeSources, id: \.self) { AgentMark(id: $0) } }
                        if !m.routeChoices.isEmpty {
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            AgentPicker(source: false)
                        }
                    } else if m.viewingApproval {
                        Client(name: "Codex")
                        Label(L("自动审批"), systemImage: "checkmark.shield").foregroundStyle(.secondary)
                    } else if m.current != nil && !m.hiddenSession {
                        Client(name: m.from)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        // The receipt below belongs to the finished import, so its route stays fixed.
                        if m.result?.sid != nil { Client(name: m.to) } else { AgentPicker(source: false) }
                    }
                } else {
                    AgentPicker(source: true)
                    Button { m.changePair(m.target, m.source) } label: {
                        Image(systemName: "arrow.left.arrow.right").font(.system(size: 15, weight: .medium)).frame(width: 24, height: 26)
                    }.buttonStyle(.plain).help(L("交换来源和目标")).accessibilityLabel(L("交换来源和目标"))
                    AgentPicker(source: false)
                }
            }
            HStack(spacing: 9) { actions }.fixedSize()
        }.frame(height: 54).background(Color.panelSurface)
    }

    @ViewBuilder private var actions: some View {
        if let progress = m.progress {
            ProgressView().controlSize(.small)
            Text(progress).font(.callout).monospacedDigit()
        } else if !m.chosen.isEmpty {
            primary(m.transferTitle, m.skill ? "square.on.square" : "square.and.arrow.down.on.square", enabled: !m.busy) { m.review() }
                .keyboardShortcut(.return, modifiers: .command)
        } else if m.viewingApproval {
            Label(L("只读"), systemImage: "lock.fill").foregroundStyle(.secondary)
        } else if !m.skill && m.result?.sid != nil {
            Label(L("新会话已创建"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else if !m.skill && hasSession && !hasText {
            primary(L("导出历史记录为 Markdown"), "square.and.arrow.up", enabled: true) { m.save(true) }
        } else if m.skill && !m.noMatches && m.current?.managed == true {
            Label(L("只读"), systemImage: "lock.fill").foregroundStyle(.secondary)
        } else if m.skill && !m.noMatches, let state = m.preview?.status, state == "exists" || state == "shared" {
            SkillBadge(status: state).help(m.shortPath(m.preview?.block ?? ""))
        } else {
            primary(m.transferTitle,
                    m.skill ? "doc.on.doc" : "square.and.arrow.down",
                    enabled: m.skill ? m.possible && m.result == nil : hasSession && m.possible) { m.review() }
                .keyboardShortcut(.return, modifiers: .command)
        }
        if m.skill {
            Button { m.relatedVisible.toggle() } label: {
                Image(systemName: "sidebar.right").font(.system(size: 16)).frame(width: 28, height: 27)
            }.buttonStyle(.plain).help(L("切换文件栏")).accessibilityLabel(L("切换文件栏"))
                .disabled(m.noMatches || m.current == nil || m.files.isEmpty)
        } else if !m.viewingApproval && m.result?.sid == nil && (!hasSession || hasText) {
            Menu {
                Button(L("导出历史记录为 Markdown…")) { m.save(true) }
                Button(L("导出可迁移会话 (.jsonl)…")) { m.save(false) }.disabled(!hasText)
            } label: {
                Image(systemName: "square.and.arrow.up").font(.system(size: 16)).frame(width: 28, height: 27)
            }.menuStyle(.borderlessButton).fixedSize().help(L("导出")).accessibilityLabel(L("导出"))
                .disabled(!hasSession)
        }
    }

    private func primary(_ label: String, _ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon).lineLimit(1).fixedSize()
                .font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 15).frame(height: 33)
                .background(Color(red: 0.02, green: 0.42, blue: 0.89).gradient, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.5)
            .tourTarget(m.tourStage == .bring || m.tourStage == .copy)
    }
}

struct LibraryToolbar: View {
    @EnvironmentObject var m: Library
    @State private var locations = false
    var body: some View {
        HStack(spacing: 9) {
            Label(L("仅在本机"), systemImage: "lock").foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Button { m.rescan() } label: { Image(systemName: "arrow.clockwise") }
                .help(L("重新加载") + " ⌘R").accessibilityLabel(L("重新加载"))
            if m.skill {
                Button { locations.toggle() } label: {
                    Image(systemName: m.locations.contains(where: { $0.status == "unavailable" }) ? "exclamationmark.triangle" : "folder")
                }.help(L("扫描位置")).accessibilityLabel(L("扫描位置")).popover(isPresented: $locations) { SkillLocations().environmentObject(m) }
            } else {
                Button { m.openFile() } label: { Image(systemName: "folder.badge.plus") }
                    .disabled(m.demo).help(L("打开文件…")).accessibilityLabel(L("打开文件…"))
            }
            SettingsLink { Image(systemName: "gearshape").font(.system(size: 14)) }
                .help(L("设置…") + " ⌘,").accessibilityLabel(L("设置…"))
            Menu {
                Button(m.skill ? L("打开 Skills…") : L("打开文件…")) { m.openFile() }.disabled(m.demo)
                Button(m.skill ? L("选择工程…") : L("选择目标工程…")) { m.choose() }.disabled(m.demo || (!m.skill && (m.current == nil || m.hiddenSession || m.viewingApproval)))
                if m.skill {
                    Button(L("移除工程范围")) { m.skillProject = ""; m.refresh(keeping: m.current?.id, reset: false) }.disabled(m.demo || m.project.isEmpty)
                }
                if m.skill {
                    Button(L("更改来源 Skills 目录…")) { m.choose(m.source) }.disabled(m.demo)
                    Button(L("更改目标 Skills 目录…")) { m.choose(m.target) }.disabled(m.demo)
                    Button(L("恢复默认 Skills 目录")) { m.resetSkillDirectories() }
                        .disabled(m.demo || !m.roots.keys.contains { $0.hasSuffix(".skills") })
                }
                Divider()
                Button(L("Relay 导览")) { m.openGuide() }
            } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L("更多")).accessibilityLabel(L("更多"))
        }.font(.system(size: 12)).buttonStyle(.plain).frame(height: 44)
    }
}

struct SkillListRow: View {
    @EnvironmentObject var m: Library
    let item: Entry
    var symbol: String {
        let text = item.title.lowercased()
        if item.managed { return item.origin == "anthropic-example" ? "icloud" : "shippingbox" }
        let names = [("api","chevron.left.forwardslash.chevron.right"), ("review","eye"), ("test","checklist"),
                     ("plan","list.bullet.rectangle"), ("audit","checkmark.shield"), ("pdf","doc.richtext"),
                     ("writ","pencil"), ("guide","book.closed"), ("design","square.on.square"), ("code","terminal")]
        return names.first { text.contains($0.0) }?.1 ?? "doc.text"
    }
    var body: some View {
        let selected = m.current?.id == item.id
        Button {
            ChoiceBox.click(item, m) { m.select(item) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15)).frame(width: 19)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.title).lineLimit(1).font(.system(size: 14, weight: selected ? .semibold : .regular))
                    if item.managed || item.duplicate == true {
                        Text(item.managed ? (item.kind == L("内置 Skill") ? L("内置 Skills") : item.kind) : m.shortPath(item.section))
                            .font(.caption).lineLimit(1).truncationMode(.middle).opacity(0.75)
                    }
                }
                Spacer(minLength: 0)
                if item.managed { Image(systemName: "lock").font(.caption).help(L("只读")) }
                else if item.status == "exists" { Image(systemName: "checkmark.circle").help(L("已存在")) }
                else if item.status == "shared" { Image(systemName: "link").help(L("共用目录")) }
                else if item.status == "blocked" { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help(L("受限")) }
            }.padding(.leading, 34).padding(.trailing, 11).frame(minHeight: 37).padding(.vertical, item.managed || item.duplicate == true ? 5 : 0)
                .foregroundStyle(selected ? Color.white : Color.ink)
                .background(selected ? Color.selectionBlue : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(item.managed ? item.kind : m.shortPath(item.path))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .overlay(alignment: .leading) { ChoiceBox(item: item) }
            .tourTarget(m.isTourBox(item))
    }
}

private struct SessionFilters: View {
    @EnvironmentObject private var m: Library
    @Environment(\.dismiss) private var dismiss

    private func option(_ type: RecordType) -> some View {
        Toggle(type.label, isOn: Binding(get: { m.recordTypes.contains(type) }, set: { selected in
            if selected { m.recordTypes.insert(type) }
            else { m.recordTypes.remove(type) }
        })).toggleStyle(.checkbox)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L("筛选会话")).font(.headline)
                Spacer()
                Button(L("重置筛选")) { m.resetSessionFilters() }.buttonStyle(.link)
            }
            Group {
                Picker(L("来源"), selection: $m.sourceFilter) {
                    Text(L("全部来源")).tag("all")
                    Text("Codex").tag("codex")
                    Text("Claude Code").tag("claude")
                    Text("OpenCode").tag("opencode")
                }
                Picker(L("可迁移性"), selection: $m.sessionFilter) {
                    Text(L("全部状态")).tag("all")
                    Text(L("可迁移")).tag("ready")
                    Text(L("不可迁移")).tag("blocked")
                }
            }.pickerStyle(.segmented).labelsHidden()
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                Text(L("记录类型")).font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 10) {
                    GridRow {
                        option(.main)
                        option(.subagent)
                    }
                    GridRow {
                        option(.approval)
                        option(.unknown)
                    }
                }
                Text(L("展开主会话可查看它的子任务。勾选「子任务」可单独列出全部子任务。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(L("自动审批由 Codex Guardian 记录，只读，归入不可迁移。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text(L("匹配数量") + " · " + String(m.matchCount)).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button(L("完成")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(17).frame(width: 384).background(Color.panelSurface)
            // SwiftUI can capture a disabled presenter when constructing the
            // popover. Read the current transaction state in the panel itself.
            .environment(\.isEnabled, !m.filtersLocked)
    }
}

struct LibrarySidebar: View {
    @State private var filtering = false
    @EnvironmentObject var m: Library
    @FocusState private var searching: Bool
    var body: some View {
        let matches = m.matches
        let tree = matches.contains { ($0.childCount ?? 0) > 0 }
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { m.skill }, set: { m.switchMode($0) })) {
                Text(L("会话")).tag(false)
                Text(verbatim: "Skills").tag(true)
            }.labelsHidden().pickerStyle(.segmented).controlSize(.large).disabled(m.blocking)
                .overlay(alignment: .trailing) {
                    GeometryReader { geo in
                        Color.clear.frame(width: geo.size.width / 2).tourTarget(m.tourStage == .openSkills)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }.allowsHitTesting(false)
                }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(m.skill ? L("搜索 Skills") : L("搜索标题、项目或 ID"), text: $m.query).textFieldStyle(.plain).disabled(m.touring)
                    .focused($searching).onChange(of: m.searchRequests) { _, _ in searching = true }
                    .onExitCommand { m.query = "" }
                if !m.query.isEmpty {
                    Button { m.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                        .help(L("清除搜索")).accessibilityLabel(L("清除搜索"))
                }
            }.padding(9).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.2))).padding(.top, 15)
            if !m.skill {
                HStack(spacing: 4) {
                    Button { filtering.toggle() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: m.sessionFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            Text(L("筛选"))
                            Spacer(minLength: 1)
                            Image(systemName: "chevron.down").font(.system(size: 9))
                        }.frame(maxWidth: .infinity)
                    }.accessibilityLabel(L("筛选会话"))
                        .help(L("来源、可迁移性和记录类型"))
                        .popover(isPresented: $filtering) { SessionFilters().environmentObject(m).controlSize(.regular) }
                    Picker("", selection: $m.newestFirst) {
                        Text(L("最新优先")).tag(true)
                        Text(L("最早优先")).tag(false)
                    }.labelsHidden().accessibilityLabel(L("消息时间"))
                }.controlSize(.small).padding(.top, 10)
                if m.sessionFiltered {
                    HStack(spacing: 5) {
                        VStack(alignment: .leading, spacing: 4) {
                            if m.recordTypes != RecordType.defaults {
                                let types = RecordType.allCases.filter { m.recordTypes.contains($0) }
                                Text(verbatim: types.isEmpty ? L("未选记录类型") : types.map(\.label).joined(separator: " · "))
                                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            }
                            if m.sourceFilter != "all" || m.sessionFilter != "all" {
                                HStack(spacing: 5) {
                                    if m.sourceFilter != "all" {
                                        AgentMark(id: m.sourceFilter, size: 14)
                                        Text(verbatim: Harness.spec(m.sourceFilter).name)
                                    }
                                    if m.sourceFilter != "all" && m.sessionFilter != "all" { Text("·") }
                                    if m.sessionFilter != "all" {
                                        Text(m.sessionFilter == "ready" ? L("可迁移") : L("不可迁移"))
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        Button { m.resetSessionFilters() } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).help(L("重置筛选")).accessibilityLabel(L("重置筛选"))
                    }.font(.system(size: 11, weight: .medium)).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Color.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
                        .padding(.top, 7)
                }
            }
            HStack {
                Text(m.skill ? L("我的 Skills") : L("我的会话")).fontWeight(.semibold)
                Text(String(m.matchCount)).monospacedDigit()
                Spacer()
                if m.skill { SkillFilter() }
                if (m.loading || m.indexing) && !m.blocking {
                    ProgressView().controlSize(.mini)
                    Button { m.stopReading() } label: { Image(systemName: "stop.circle").font(.system(size: 14)) }
                        .buttonStyle(.plain).help(L("停止读取，重新加载可继续检查"))
                        .accessibilityLabel(L("停止读取"))
                }
            }.font(.system(size: 11)).foregroundStyle(.secondary).frame(height: 19).padding(.top, 18)
                .padding(.horizontal, 6).padding(.bottom, 8)
            GeometryReader { viewport in
                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(matches) { item in
                            if m.skill { SkillListRow(item: item) }
                            else { SessionRow(item: item, tree: tree) }
                        }
                        if matches.isEmpty && !m.blocking && !m.indexing {
                            Text(m.noMatches ? L("没有匹配项") : L("当前目录没有可用项目"))
                                .foregroundStyle(.secondary).padding(.top, 20)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .top)
                    .background {
                        if !m.skill {
                            Color.clear.contentShape(Rectangle()).onTapGesture { m.clearSessionSelection() }
                        }
                    }
                .padding(.trailing, 11)
                }.id(m.skill).disabled(m.blocking)
                    // Keep the scroll bar in the sidebar margin instead of over the rows.
                    .padding(.trailing, -11)
                    .onChange(of: m.scrollRequests) { _, _ in
                        if let id = m.current?.id { proxy.scrollTo(id) }
                    }
                }
            }
            if !m.chosen.isEmpty || m.unavailableChoices > 0 { SelectionBar().disabled(m.blocking) }
            Divider()
            LibraryToolbar().padding(.horizontal, 5).disabled(m.blocking)
        }.padding(.horizontal, 13).padding(.top, 16).background(Color.panelSurface)
            .background(ListKeys(move: { m.moveSelection($0, repeating: $1) }, tree: { m.stepTree($0) }))
            .onChange(of: m.skill) { _, _ in filtering = false }
            .onChange(of: m.filtersLocked) { _, locked in if locked { filtering = false } }
    }
}
