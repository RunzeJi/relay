import SwiftUI

extension Color {
    static func adaptive(_ day: Int, _ night: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let n = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(n >> 16)/255, green: CGFloat((n >> 8) & 255)/255,
                           blue: CGFloat(n & 255)/255, alpha: 1)
        })
    }
    static let panelSurface = adaptive(0xf4f5f7, 0x202125)
    static let editorSurface = adaptive(0xffffff, 0x111216)
    static let fileSurface = adaptive(0xf9fafb, 0x191a1e)
    static let selectionBlue = adaptive(0x1266ce, 0x1a5298)
    static let codeBlue = adaptive(0x005dbb, 0x72c1ff)
}

private enum Block {
    case heading(Int,String), paragraph(String), list(Int,String,String), quote(String), code(String), rule

    static func parse(_ doc: String, session: Bool = false) -> [Block] {
        let lines = doc.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0
        if !session, lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { index = end + 1 }
        var result: [Block] = [], para = [String]()
        func flush() {
            if !para.isEmpty { result.append(.paragraph(para.joined(separator: "\n"))); para.removeAll() }
        }
        while index < lines.count {
            let line = lines[index], text = line.trimmingCharacters(in: .whitespaces)
            index += 1
            if text.isEmpty { flush(); continue }
            if text.hasPrefix("\u{60}\u{60}\u{60}") || text.hasPrefix("~~~") {
                flush()
                // A longer fence may legitimately contain shorter ones.
                let fence = String(text.prefix { $0 == text.first })
                let start = index
                while index < lines.count && !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { index += 1 }
                result.append(.code(lines[start..<index].joined(separator: "\n")))
                index += 1
            } else if ["---","***","___"].contains(text) {
                flush()
                result.append(.rule)
            } else if text.hasPrefix(">") {
                flush()
                var quoted = [String(text.dropFirst()).trimmingCharacters(in: .whitespaces)]
                while index < lines.count, case let next = lines[index].trimmingCharacters(in: .whitespaces), next.hasPrefix(">") {
                    quoted.append(String(next.dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                result.append(.quote(quoted.joined(separator: "\n")))
            } else if let space = text.firstIndex(of: " ") {
                let marker = String(text[..<space])
                let content = String(text[text.index(after: space)...])
                let depth = min(4, line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2)
                if marker.count <= 6 && marker.allSatisfy({ $0 == "#" }) {
                    flush()
                    result.append(.heading(marker.count, content))
                } else if ["*","-","+"].contains(marker) {
                    flush()
                    result.append(.list(depth,"•",content))
                } else if marker.count > 1 && marker.last == "." && marker.dropLast().allSatisfy(\.isNumber) {
                    flush()
                    result.append(.list(depth,marker,content))
                } else { para.append(line) }
            } else { para.append(line) }
        }
        flush()
        return result.isEmpty ? [.paragraph(doc)] : result
    }
}

private struct RenderBlock: View {
    let block: Block
    var session = false
    func highlighted(_ code: String) -> Text {
        if code.utf8.count > 12000 { return Text(verbatim: code) }
        var styled = AttributedString()
        for (index, line) in code.components(separatedBy: "\n").enumerated() {
            var part = AttributedString((index > 0 ? "\n" : "") + line)
            if line.starts(with: "#") { part.foregroundColor = .codeBlue }
            else if line.hasPrefix("+ ") { part.foregroundColor = .adaptive(0x19703c, 0x8ad79d) }
            else if line.hasPrefix("- "), let range = part.range(of: String(line.dropFirst(2).prefix { !$0.isWhitespace })) {
                part[range].foregroundColor = .adaptive(0x7434a6, 0xd0a1f5)
            }
            styled += part
        }
        return Text(styled)
    }

    func inline(_ value: String) -> Text {
        guard value.count < 16000, !value.contains("!["),
              var formatted = try? AttributedString(markdown: value,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return Text(verbatim: value) }
        if session {
            for run in Array(formatted.runs) {
                if let link = run.link, !MessageMarkdown.web(link) { formatted[run.range].link = nil }
                if run.inlinePresentationIntent?.contains(.code) == true {
                    formatted[run.range].font = .system(size: 14, design: .monospaced)
                    formatted[run.range].backgroundColor = Color.gray.opacity(0.16)
                }
            }
            return Text(formatted)
        }
        // Links are not clickable, but the reviewer must still see where they point.
        for run in formatted.runs.reversed() {
            guard let link = run.link?.absoluteString else { continue }
            if String(formatted[run.range].characters) != link {
                formatted.insert(AttributedString(" (" + (link.removingPercentEncoding ?? link) + ")"), at: run.range.upperBound)
            }
        }
        formatted.link = nil
        return Text(formatted)
    }
    var body: some View {
        switch block {
        case let .heading(level, text):
            inline(text).font(.system(size: session ? (level == 1 ? 20 : level == 2 ? 18 : 16) : (level == 1 ? 38 : level == 2 ? 26 : 19), weight: .bold))
                .padding(.top, level == 1 ? 0 : 9).padding(.bottom, 3)
        case let .paragraph(text):
            inline(text).lineSpacing(6)
        case let .quote(text):
            inline(text).lineSpacing(5).foregroundStyle(.secondary).padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(Color.gray.opacity(0.4)).frame(width: 3) }
        case let .list(depth, marker, text):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(verbatim: marker).fontWeight(.medium).frame(minWidth: 17, alignment: .trailing)
                inline(text).lineSpacing(4)
            }.padding(.leading, CGFloat(depth) * 20)
        case .rule:
            Divider().padding(.vertical, 7)
        case let .code(code):
            if session {
                ScrollView(.horizontal) {
                    Text(verbatim: code).font(.system(size: 13, design: .monospaced))
                        .lineSpacing(4).fixedSize().padding(12)
                }.fixedSize(horizontal: false, vertical: true)
                    .background(Color.fileSurface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.2)))
                    .contextMenu {
                        Button(L("复制代码")) { MessageMarkdown.copy(code) }
                    }
            } else {
                highlighted(code).font(.system(size: 14, design: .monospaced))
                    .lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(17)
                    .background(Color.fileSurface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.25)))
            }
        }
    }
}

struct MessageMarkdown: View {
    let value: String
    @State private var pendingLink: URL?
    static func web(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased() ?? "") &&
        url.host?.isEmpty == false && url.user == nil && url.password == nil
    }
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    var body: some View {
        let blocks = Block.parse(value, session: true)
        VStack(alignment: .leading, spacing: 9) {
            ForEach(blocks.indices, id: \.self) { i in
                RenderBlock(block: blocks[i], session: true)
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard Self.web(url) else { return .discarded }
            pendingLink = url
            return .handled
        })
        .alert(L("在浏览器中打开外部链接？"), isPresented: Binding(
            get: { pendingLink != nil }, set: { if !$0 { pendingLink = nil } }
        ), presenting: pendingLink) { url in
            Button(L("取消"), role: .cancel) { }
            Button(L("在浏览器中打开")) { if Self.web(url) { NSWorkspace.shared.open(url) } }
        } message: { url in
            Text(verbatim: (url.host ?? "") + "\n" + url.absoluteString)
        }
        .font(.system(size: 15)).textSelection(.enabled)
    }
}

private struct Document: View {
    let doc: String
    let raw: Bool
    @State private var blocks = [Block]()
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 15) {
                if raw {
                    Text(verbatim: doc).font(.system(size: 13, design: .monospaced)).lineSpacing(5)
                } else {
                    ForEach(blocks.indices, id: \.self) { idx in RenderBlock(block: blocks[idx]) }
                }
            }.font(.system(size: 16.5)).textSelection(.enabled)
                .frame(maxWidth: 820, alignment: .leading)
                .padding(.horizontal, 29).padding(.top, 27).padding(.bottom, 38)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }.task {
            if !raw { blocks = await Task.detached { Block.parse(doc) }.value }
        }
    }
}

private struct ReaderHeader: View {
    @EnvironmentObject var m: Library
    let title: String
    let markdown: Bool
    var body: some View {
        HStack(spacing: 10) {
            if m.selectedFile != nil {
                Button { m.resetDocument() } label: {
                    Label(title, systemImage: "chevron.left").font(.callout).lineLimit(1).truncationMode(.middle)
                }.buttonStyle(.link).keyboardShortcut("[", modifiers: .command)
            }
            Image(systemName: "doc.text").font(.system(size: 17)).foregroundStyle(Color.codeBlue)
            Text(verbatim: m.selectedFile.map { URL(fileURLWithPath: $0).lastPathComponent } ?? title)
                .font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                .help(m.selectedFile ?? title).layoutPriority(1)
            if m.selectedFile == nil {
                Text(verbatim: "SKILL.md").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 3)
            if markdown {
                Picker("", selection: $m.raw) {
                    Text(L("预览")).tag(false)
                    Text(L("源码")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 155)
            }
        }.padding(.horizontal, 22).frame(height: 55)
        Divider().padding(.horizontal, 16)
    }
}

private struct ReadingPane: View {
    @EnvironmentObject var m: Library
    let item: Entry
    let preview: Reply
    @State private var showInfo = false
    var body: some View {
        let data = m.filePreview ?? preview
        let markdown = m.selectedFile.map { ["md", "markdown"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) } ?? true
        VStack(spacing: 0) {
            ReaderHeader(title: item.title, markdown: markdown && data.binary != true)
            if data.binary == true {
                ContentUnavailableView(L("二进制或非 UTF-8 文件"), systemImage: "doc", description: Text(L("仅显示文件信息，不运行或加载其内容。")))
            } else if let doc = data.doc {
                Document(doc: doc, raw: !markdown || m.raw)
                    .id([item.id, m.selectedFile ?? "", preview.browseToken ?? "", String(m.raw)])
                if data.truncated == true {
                    Text(L("只预览前 512 KiB，复制时保留原文件。")).font(.caption).foregroundStyle(.secondary).padding(6)
                }
            } else {
                ContentUnavailableView(L("无法预览"), systemImage: "doc.badge.ellipsis",
                                       description: Text(preview.block ?? L("请重新加载")))
            }
            Divider()
            if let saved = m.result {
                Receipt(data: saved)
            } else {
                HStack(spacing: 9) {
                    SkillBadge(status: preview.status ?? "blocked")
                    // Say why copying is unavailable instead of leaving only a disabled button.
                    Text(m.shortPath(preview.block ?? item.path)).lineLimit(preview.block == nil ? 1 : 2).truncationMode(.middle)
                        .foregroundStyle(.secondary).help(m.shortPath(preview.block ?? item.path))
                    Spacer()
                    Button { showInfo.toggle() } label: {
                        Label(L("位置"), systemImage: "info.circle")
                    }.buttonStyle(.plain).popover(isPresented: $showInfo) {
                        VStack(alignment: .leading, spacing: 14) {
                            SkillPaths()
                            if let reason = preview.block { Text(m.shortPath(reason)).textSelection(.enabled) }
                            Button(L("查看源文件")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                        }.padding(20).frame(width: 390)
                    }
                }.font(.callout).padding(.horizontal, 21).frame(height: 44)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FileEntry: Identifiable {
    let id: String
    var children: [FileEntry]?
    var size: Int64?
    var name: String { (id as NSString).lastPathComponent }
    static func tree(_ files: [Resource], in prefix: String = "") -> [FileEntry] {
        let groups = Dictionary(grouping: files) { String($0.path.dropFirst(prefix.count).prefix { $0 != "/" }) }
        return groups.map { name, group in
            let id = prefix + name
            if let file = group.first, file.path == id { return FileEntry(id: id, size: file.bytes) }
            return FileEntry(id: id, children: tree(group, in: id + "/"))
        }.sorted { a, b in
            if (a.children == nil) != (b.children == nil) { return a.children != nil }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

private struct FileBranch: View {
    @EnvironmentObject var m: Library
    let file: FileEntry
    @State private var expanded = true
    var body: some View {
        if let children = file.children {
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(children) { child in FileBranch(file: child) }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "folder.fill").foregroundStyle(Color.codeBlue).font(.system(size: 16))
                    Text(file.name).fontWeight(.semibold).lineLimit(1)
                }.frame(height: 32).contentShape(Rectangle()).onTapGesture { expanded.toggle() }
            }
        } else {
            let ext = (file.name as NSString).pathExtension
            let stem = (file.name as NSString).deletingPathExtension
            let symbol = ["py","js","sh","swift","ts"].contains(ext) ? "chevron.left.forwardslash.chevron.right" :
                         ["jpg","png","gif"].contains(ext) ? "photo" : "doc"
            Button { m.readFile(file.id) } label: {
                HStack(spacing: 7) {
                    Image(systemName: symbol).frame(width: 16).foregroundStyle(.secondary)
                    (Text(verbatim: stem) + Text(verbatim: ext.isEmpty ? "" : "." + ext).foregroundColor(ext == "py" ? .purple : .codeBlue))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 1)
                    Text(ByteCountFormatter.string(fromByteCount: file.size ?? 0, countStyle: .file))
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }.padding(.horizontal, 5).frame(height: 32)
                    .background(m.selectedFile == file.id ? Color.accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help(file.id)
        }
    }
}

private struct FilePane: View {
    @EnvironmentObject var m: Library
    @State private var tree = [FileEntry]()
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("相关文件")).font(.system(size: 16, weight: .semibold))
                Spacer()
                Text(String(m.files.count)).fontWeight(.medium).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }.padding(.horizontal, 17).frame(height: 55)
            Divider().padding(.horizontal, 12)
            if m.files.isEmpty {
                Text(L("无随附文件")).foregroundStyle(.secondary).padding(.top, 28)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(tree) { file in FileBranch(file: file) }
                    }.padding(.horizontal, 13).padding(.vertical, 13)
                }
            }
        }.background(Color.fileSurface)
        .task(id: m.preview?.browseToken) {
            let files = m.files
            tree = await Task.detached { FileEntry.tree(files) }.value
        }
    }
}

struct RelayWorkspace: View {
    @EnvironmentObject var m: Library
    // Zero means automatic. A demo or self-test never changes the saved width.
    @State private var sidebar = CommandLine.arguments.contains("--demo") ? 0 : UserDefaults.standard.double(forKey: "RelaySidebar")
    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 0) {
                WorkspaceToolbar().disabled(m.blocking)
                Divider()
                HStack(spacing: 0) {
                    LibrarySidebar().frame(width: SidebarHandle.resolve(sidebar, total: geo.size.width))
                    SidebarHandle(total: geo.size.width, width: $sidebar).zIndex(1)
                        .onChange(of: sidebar) { _, width in
                            if !CommandLine.arguments.contains("--demo") { UserDefaults.standard.set(width, forKey: "RelaySidebar") }
                        }
                    // Give every state the same flexible column. On macOS the
                    // unavailable view alone only requests its intrinsic width.
                    detail(width: geo.size.width)
                        .disabled(m.blocking)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }.background(Color.editorSurface)
                .overlayPreferenceValue(TourKey.self) { TourOverlay(anchors: $0) }
        }.ignoresSafeArea(.container, edges: .top)
    }

    private var unreadable: some View {
        ContentUnavailableView {
            Label(L("无法预览"), systemImage: "exclamationmark.triangle")
        } description: {
            Text(verbatim: m.shortPath(m.current?.path ?? ""))
        } actions: {
            Button(L("重试")) { m.loadPreview() }
        }
    }

    @ViewBuilder private func detail(width: CGFloat) -> some View {
        if !m.skill && m.indexing && m.noMatches {
            ProgressView(L("正在检查会话…"))
        } else if m.noMatches {
            // Offer whichever constraint is active. Either one can be the reason.
            ContentUnavailableView {
                Label(L("没有匹配项"), systemImage: "magnifyingglass")
            } actions: {
                HStack {
                    if !m.query.isEmpty { Button(L("清除搜索")) { m.query = "" } }
                    if m.skill ? m.filter != "all" : m.sessionFiltered {
                        Button(L("重置筛选")) {
                            if m.skill { m.filter = "all" } else { m.resetSessionFilters() }
                        }
                    }
                }
            }
        } else if !m.skill {
            if !m.hiddenSession, let entry = m.current, let preview = m.preview {
                if let records = preview.approvals {
                    ApprovalDetail(records: records).id(entry.id)
                } else {
                    SessionDetail(item: entry, data: preview).id(entry.id)
                }
            } else if m.busy {
                ProgressView(L("正在读取本地文件…")).controlSize(.small)
            } else if m.current != nil && !m.hiddenSession {
                unreadable
            } else {
                ContentUnavailableView {
                    Label(L("选择一段会话"), systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text(L("选择会话后，可在顶部更换要迁移到的客户端。"))
                } actions: {
                    Button(L("打开 JSONL 文件…")) { m.openFile() }.disabled(m.demo)
                }
            }
        } else if let entry = m.current, entry.managed {
            ManagedSkill(item: entry)
        } else if let entry = m.current, let preview = m.preview {
            HStack(spacing: 0) {
                ReadingPane(item: entry, preview: preview)
                if m.relatedVisible && !m.files.isEmpty {
                    Divider()
                    FilePane().frame(width: max(212, min(344, width * 0.23)))
                }
            }
        } else if m.busy {
            ProgressView().controlSize(.small)
        } else if m.current != nil {
            unreadable
        } else {
            ContentUnavailableView(L("没有可显示的 Skill"), systemImage: "doc.text.magnifyingglass",
                description: Text(L("可切换来源、查看扫描位置，或在左下角菜单添加工程。")))
        }
    }
}
