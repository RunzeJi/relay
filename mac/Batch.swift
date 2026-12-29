import SwiftUI

struct BatchItem: Identifiable {
    enum State: Equatable { case ready, needsProject, copied, skipped(String), failed(String) }
    let entry: Entry
    let target: String
    var token = "", destination = ""
    var files = 0
    var risks = [String: [String]]()
    // Sessions only.
    var project = "", original = "", messages = 0
    var partial = false, lossy = false
    var sid, plannedAt, resume: String?
    var state = State.ready
    var id: String { entry.id }
    init(entry: Entry, target: String) { self.entry = entry; self.target = target }
}

struct Batch {
    enum Phase { case review, copying, done }
    let sessions: Bool
    var items: [BatchItem]
    var phase = Phase.review
    var stopping = false
    var accept = false
    init(sessions: Bool, items: [BatchItem]) { self.sessions = sessions; self.items = items }
    var ready: Int { items.filter { $0.state == .ready }.count }
    var copied: Int { items.filter { $0.state == .copied }.count }
    var partial: Int { items.filter { $0.state == .ready && $0.partial }.count }
    var homeless: [String] { items.filter { $0.state == .needsProject }.map(\.id) }
    var risky: Bool { !sessions && items.contains { $0.state == .ready && !$0.risks.isEmpty } }
    var canApply: Bool { phase == .review && ready > 0 && ((partial == 0 && !risky) || accept) }
}

private struct BatchRow: View {
    @EnvironmentObject var m: Library
    let item: BatchItem
    let batch: Batch
    @State private var copied = false

    private var look: (icon: String, color: Color, text: String) {
        let done = batch.phase == .done
        let idle = batch.sessions ? L("未导入") : L("未复制")
        switch item.state {
        case .ready:
            if done { return ("minus.circle", .muted, idle) }
            if !batch.sessions { return ("doc.on.doc", .accent, String(item.files) + L(" 个文件")) }
            return ("bubble.left.and.bubble.right", .accent, String(item.messages) + L(" 条可见消息") + (item.lossy ? " · " + L("部分内容无法迁移") : ""))
        case .needsProject: return done ? ("minus.circle", .muted, idle) : ("folder.badge.questionmark", .orange, item.original.isEmpty ? L("没有记录原工程，请选择工程") : L("原工程已不存在，请选择工程") + "\n" + m.shortPath(item.original))
        case .copied: return ("checkmark.circle.fill", .green, batch.sessions ? L("已导入") : L("已复制"))
        case .skipped(let reason): return ("minus.circle", .orange, m.shortPath(reason))
        case .failed(let reason): return ("xmark.circle.fill", .red, m.shortPath(reason))
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: look.icon).foregroundStyle(look.color).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if batch.sessions, let client = item.entry.client {
                        AgentMark(id: client, size: 15)
                        Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        AgentMark(id: item.target, size: 15)
                    }
                    Text(verbatim: item.entry.title).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
                }
                if !item.risks.isEmpty && item.state == .ready {
                    SkillWarnings(risks: item.risks)
                }
                Text(verbatim: look.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if batch.sessions && batch.phase == .review && item.messages > 0 {
                Button { m.chooseBatchProject([item.id]) } label: {
                    Label(item.project.isEmpty ? L("选择工程…") : URL(fileURLWithPath: item.project).lastPathComponent, systemImage: "folder")
                        .lineLimit(1).truncationMode(.middle)
                }.controlSize(.small).disabled(m.demo || m.blocking).frame(maxWidth: 150, alignment: .trailing)
                    .help(item.project.isEmpty ? L("选择恢复会话时使用的本地工程目录") : L("在此工程中恢复") + "\n" + m.shortPath(item.project))
            }
            if batch.phase == .done, let command = item.resume {
                Button(copied ? L("已复制") : L("复制恢复命令")) {
                    MessageMarkdown.copy(command)
                    copied = true
                }.controlSize(.small).help(command)
            }
        }.padding(.horizontal, 14).padding(.vertical, 8).help(m.shortPath(item.entry.path))
            .accessibilityElement(children: .contain)
    }
}

struct BatchReview: View {
    @EnvironmentObject var m: Library

    private func heading(_ batch: Batch) -> String {
        switch batch.phase {
        case .review: return batch.sessions ? L("确认导入会话") : L("确认复制 Skills")
        case .copying: return batch.sessions ? L("正在导入会话…") : L("正在复制 Skills…")
        case .done:
            if batch.copied == batch.items.count { return batch.sessions ? L("会话已导入") : L("Skills 已复制") }
            return batch.sessions ? L("部分会话未导入") : L("部分 Skills 未复制")
        }
    }

    @ViewBuilder private func notes(_ batch: Batch) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if batch.sessions {
                if !batch.homeless.isEmpty {
                    HStack(spacing: 10) {
                        Label(String(batch.homeless.count) + L(" 个会话找不到原工程，选择工程后才会导入。"), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Button(L("统一选择工程…")) { m.chooseBatchProject(batch.homeless) }.disabled(m.demo || m.blocking)
                    }
                }
                Text(L("请核对每个工程及历史来源。继续对话时，客户端可能向模型服务发送历史。"))
                if batch.partial > 0 {
                    Toggle(L("我已了解其中 ") + String(batch.partial) + L(" 个会话有缺失记录，继续导入其余文本"),
                           isOn: Binding(get: { m.batch?.accept == true }, set: { m.batch?.accept = $0 }))
                }
            } else {
                if let state = m.clientState(m.target), state.state != "installed", !m.demo {
                    Label(state.label + " · " + L("只写入目录，不安装客户端。"), systemImage: "info.circle").foregroundStyle(.orange)
                }
                Text(L("预览可能截断或遮盖内容。复制保留原始文件，目标客户端可能自动加载。"))
                if batch.risky {
                    Toggle(L("我已核对标记文件，信任原始内容并继续复制"),
                           isOn: Binding(get: { m.batch?.accept == true }, set: { m.batch?.accept = $0 }))
                }
            }
        }.lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        if let batch = m.batch {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(heading(batch)).font(.title2.bold())
                    if !batch.sessions {
                        HStack(spacing: 10) {
                            Client(name: m.from)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            Client(name: m.to)
                        }
                        Text(verbatim: m.shortPath(m.root(m.target))).font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    } else if batch.phase == .done && batch.copied > 0 {
                        Text(L("复制恢复命令，粘贴到终端运行，即可继续这段会话。")).foregroundStyle(.secondary)
                    }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(batch.items) { BatchRow(item: $0, batch: batch) }
                    }.padding(.vertical, 6)
                }.frame(height: min(320, max(110, CGFloat(batch.items.count) * 53 + 12)))
                    .background(Color.fileSurface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.gray.opacity(0.22)))
                if batch.phase == .review { notes(batch) }
                TourStrip()
                HStack(spacing: 10) {
                    if batch.phase == .copying || m.blocking && batch.phase == .review { ProgressView().controlSize(.small) }
                    if batch.phase != .review {
                        Text((batch.sessions ? L("已导入") : L("已复制")) + " \(batch.copied) / \(batch.items.count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer()
                    switch batch.phase {
                    case .review:
                        Button(L("取消")) { m.confirm = false }.keyboardShortcut(.cancelAction).disabled(m.blocking)
                        Button((batch.sessions ? L("确认导入") : L("确认复制")) + " (\(batch.ready))") { m.applyBatch() }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!batch.canApply || m.blocking)
                            .tourRing(m.tourStage == .confirmCopy)
                    case .copying:
                        Button(L("停止")) { m.batch?.stopping = true }.disabled(batch.stopping)
                            .help(L("完成当前这一项后停止，已完成的会保留"))
                    case .done:
                        if batch.copied > 0 {
                            Button(L("在 Finder 中显示")) {
                                Library.reveal(batch.items.filter { $0.state == .copied }.map(\.destination))
                            }
                        }
                        Button(L("完成")) { m.confirm = false }.buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction).disabled(m.blocking)
                            .tourRing(m.tourStage == .copied)
                    }
                }.controlSize(.large)
            }.padding(25).frame(width: 560).background(Color(nsColor: .windowBackgroundColor))
                .interactiveDismissDisabled(m.blocking)
        }
    }
}

// Shared by both lists. The box sits on the leading edge, away from the scroll bar.
struct ChoiceBox: View {
    @EnvironmentObject var m: Library
    let item: Entry
    static let width: CGFloat = 30

    static func click(_ item: Entry, _ m: Library, otherwise: () -> Void) {
        // The usual Mac shortcuts also check rows.
        let keys = NSApp.currentEvent?.modifierFlags ?? []
        if m.isTourBox(item) { m.toggleChosen(item) }
        else if m.canChoose(item) && (keys.contains(.command) || keys.contains(.shift)) { m.toggleChosen(item, range: keys.contains(.shift)) }
        else { otherwise() }
    }

    var body: some View {
        let on = m.checked.contains(item.id) && !item.managed
        let open = m.canChoose(item)
        if open || on {
            Button { m.toggleChosen(item, range: NSApp.currentEvent?.modifierFlags.contains(.shift) == true) } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 15))
                    .foregroundStyle(m.current?.id == item.id ? Color.white : on ? Color.accent : Color.muted)
                    .opacity(open ? 1 : 0.45)
                    .frame(width: Self.width).frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .help(open ? (m.skill ? L("选中后可一起复制。按住 Shift 可连续选择") : L("选中后可一起导入。按住 Shift 可连续选择")) :
                      m.skill ? L("已选中，但在此目标无需或无法复制") : L("不可迁移"))
                .accessibilityLabel(Text(verbatim: L("选中") + " " + item.displayTitle)).accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

struct SelectionBar: View {
    @EnvironmentObject var m: Library
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 10) {
            Text(L("已选") + " \(m.chosen.count)").fontWeight(.medium).monospacedDigit()
            Spacer(minLength: 0)
            Button(L("全选")) { m.chooseAll() }.disabled(!m.canChooseMore).help(L("选中列表里所有可迁移的项目"))
            Button(L("清除")) { m.clearChosen() }
        }.font(.system(size: 12)).buttonStyle(.link).lineLimit(1)
            if m.unavailableChoices > 0 {
                Text(L("另有 ") + String(m.unavailableChoices) + (m.skill ? L(" 个在此目标无需或无法复制") : L(" 个不可迁移")))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(Color.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 6)).padding(.vertical, 7)
    }
}
