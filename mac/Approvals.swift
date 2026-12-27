import SwiftUI

struct Approval: Decodable {
    let timestamp: String
    let command, detail, tool, risk, outcome, rationale: String?

    var decision: (String, String, Color) {
        switch outcome {
        case "allow", "approve": return (L("已批准"), "checkmark.circle.fill", .green)
        case "deny", "reject": return (L("已拒绝"), "xmark.circle.fill", .red)
        case "ask": return (L("需询问"), "questionmark.circle.fill", .orange)
        case nil: return (L("未提供结果"), "minus.circle", .secondary)
        default: return (L("未知结果"), "questionmark.circle", .secondary)
        }
    }
    var level: String {
        switch risk {
        case "low": return L("低")
        case "medium": return L("中")
        case "high": return L("高")
        case "critical": return L("严重")
        case nil: return L("未提供")
        default: return L("未知")
        }
    }
}

private struct ApprovalCard: View {
    let record: Approval
    @State private var expanded = false
    @State private var copied = false

    var body: some View {
        let decision = record.decision
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Label(decision.0, systemImage: decision.1).font(.headline)
                    .foregroundStyle(decision.2)
                Text(L("风险等级") + " · " + record.level)
                    .font(.callout.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                Spacer()
                if let date = Date.parse(record.timestamp) {
                    Text(date, format: .dateTime.year().month().day().hour().minute().second())
                        .monospacedDigit().font(.callout).foregroundStyle(.secondary)
                }
            }
            Divider()
            Text(verbatim: record.detail ?? record.tool ?? L("未提供操作描述"))
                .font(.system(size: 15, weight: .medium)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let code = record.command {
                let long = code.utf8.count > 480 || code.prefix(481).filter(\.isNewline).count > 5
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Text(L("拟执行内容")).fontWeight(.medium)
                        if record.detail != nil, let tool = record.tool {
                            Text(verbatim: tool).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        if long {
                            Button(expanded ? L("收起") : L("展开")) { expanded.toggle() }
                        }
                        Button {
                            MessageMarkdown.copy(code)
                            copied = true
                            Task { try? await Task.sleep(nanoseconds: 1_400_000_000); copied = false }
                        } label: {
                            Label(copied ? L("已复制") : L("复制代码"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                    }.font(.callout).buttonStyle(.borderless).foregroundStyle(.secondary)
                        .padding(.horizontal, 13).padding(.vertical, 9)
                    Divider()
                    ScrollView(.horizontal) {
                        Text(verbatim: long && !expanded ? String(code.prefix(280).split(separator: "\n", omittingEmptySubsequences: false).prefix(5).joined(separator: "\n")) + " …" : code)
                            .font(.system(size: 13, design: .monospaced)).lineSpacing(4)
                            .textSelection(.enabled).fixedSize().padding(13)
                    }.fixedSize(horizontal: false, vertical: true)
                }.background(Color.panelSurface, in: RoundedRectangle(cornerRadius: 9))
            } else {
                Text(L("未提供可展示的命令或代码")).font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(L("审批理由")).foregroundStyle(.secondary).fixedSize()
                Text(verbatim: record.rationale ?? L("未提供"))
                    .textSelection(.enabled).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.fileSurface, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(.quaternary))
    }
}

struct ApprovalDetail: View {
    let records: [Approval]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    AgentMark(id: "codex", size: 26)
                    Text(L("自动审批记录")).font(.title2.bold())
                    Text(String(records.count) + L(" 条")).foregroundStyle(.secondary)
                }
                Text(L("只读记录。批准仅表示允许该操作，不能证明操作已执行。"))
                    .font(.callout).foregroundStyle(.secondary)
            }.padding(.horizontal, 26).frame(minHeight: 84)
            Divider().padding(.horizontal, 22)
            if records.isEmpty {
                ContentUnavailableView(L("没有可展示的审批详情"), systemImage: "checkmark.shield")
            } else {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        ForEach(records.indices.reversed(), id: \.self) { i in
                            ApprovalCard(record: records[i])
                        }
                    }.padding(24)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
