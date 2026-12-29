import SwiftUI

// Codex voice mode hands a spoken request to the thread as one tagged message.
// Only the display changes. Copying, exporting and importing keep the original text.
struct VoiceNote {
    struct Line { let user: Bool; let text: String }
    let request: String
    let transcript: [Line]

    init?(_ raw: String) {
        guard var rest = Self.inside(raw[...], "realtime_delegation") else { return nil }
        if rest.hasPrefix("<source>") {
            guard let end = rest.range(of: "</source>") else { return nil }
            rest = Self.trim(rest[end.upperBound...])
        }
        var spoken: Substring?
        if rest.hasSuffix("</transcript_delta>") {
            guard let start = rest.range(of: "<transcript_delta>") else { return nil }
            spoken = rest[start.upperBound...].dropLast("</transcript_delta>".count)
            rest = Self.trim(rest[..<start.lowerBound])
        }
        guard let input = Self.inside(rest, "input") else { return nil }
        request = String(input)
        var lines = [Line]()
        for line in (spoken ?? "").split(whereSeparator: \.isNewline) {
            let text = Self.trim(line)
            if let role = ["user:", "assistant:"].first(where: { text.hasPrefix($0) }) {
                let said = Self.trim(text.dropFirst(role.count))
                if !said.isEmpty { lines.append(Line(user: role == "user:", text: String(said))) }
            } else if let last = lines.popLast() {
                lines.append(Line(user: last.user, text: last.text + "\n" + text))
            } else if !text.isEmpty { return nil }
        }
        guard !request.isEmpty || !lines.isEmpty else { return nil }
        transcript = lines
    }

    private static func trim(_ s: Substring) -> Substring {
        var s = s.drop(while: \.isWhitespace)
        while s.last?.isWhitespace == true { s.removeLast() }
        return s
    }
    private static func inside(_ s: Substring, _ tag: String) -> Substring? {
        let s = trim(s), open = "<\(tag)>", close = "</\(tag)>"
        guard s.hasPrefix(open), s.hasSuffix(close), s.count >= open.count + close.count else { return nil }
        return trim(s.dropFirst(open.count).dropLast(close.count))
    }
}

struct VoiceBadge: View {
    var body: some View {
        Label(L("语音模式"), systemImage: "waveform").font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.codeBlue).padding(.horizontal, 9).padding(.vertical, 4)
            .background(Color.accent.opacity(0.16), in: Capsule()).fixedSize()
    }
}

struct VoiceTranscript: View {
    let lines: [VoiceNote.Line]
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 12)
                    Image(systemName: "text.quote")
                    Text(L("语音转写")).fontWeight(.medium)
                    Text(String(lines.count) + L(" 句")).foregroundStyle(.secondary).monospacedDigit()
                    Spacer(minLength: 0)
                }.font(.system(size: 13)).padding(.horizontal, 11).frame(height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? L("已展开") : L("已折叠"))
            if expanded {
                Divider().padding(.horizontal, 11)
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(lines.indices, id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Image(systemName: lines[i].user ? "mic.fill" : "speaker.wave.2.fill").font(.system(size: 11))
                                .foregroundStyle(lines[i].user ? Color.codeBlue : Color.muted).frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lines[i].user ? L("你") : L("语音助手")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                Text(verbatim: lines[i].text).font(.system(size: 14)).lineSpacing(3)
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }.accessibilityElement(children: .combine)
                    }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.background(Color.gray.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
    }
}

// Reasoning that a model wrote into its reply. Shown for reading, never transferred.
struct ThinkingNote: View {
    let text: String
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 12)
                    Image(systemName: "brain")
                    Text(L("思考过程")).fontWeight(.medium)
                    Text(L("不会迁移")).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }.font(.system(size: 13)).padding(.horizontal, 11).frame(height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? L("已展开") : L("已折叠"))
            if expanded {
                Divider().padding(.horizontal, 11)
                MessageMarkdown(value: text).foregroundStyle(.secondary)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.background(Color.gray.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct TransferSummary: View {
    let messages: Int
    let omitted: [String: Int]

    // Order follows what a reader would miss first.
    private static let rows: [(key: String, icon: String, warn: Bool)] = [
        ("media", "photo", true), ("voice", "waveform", true), ("unknown", "questionmark.square.dashed", true),
        ("invalid", "doc.badge.ellipsis", true), ("gap", "link", true), ("redaction", "eye.slash", true),
        ("tool", "wrench.and.screwdriver", false), ("branch", "arrow.triangle.branch", false)]
    // Bookkeeping that was never part of the conversation. One total is enough.
    private static let bookkeeping = ["internal", "metadata", "mirror", "empty", "compact"]

    private func name(_ key: String) -> String {
        switch key {
        case "media": return L("图片、文件等附件")
        case "voice": return L("未进入对话的语音转写")
        case "invalid": return L("损坏的记录")
        case "gap": return L("前后关系缺失的消息")
        case "redaction": return L("已遮盖的敏感文字")
        case "tool": return L("工具调用和结果")
        case "branch": return L("其他分支或已撤回的消息")
        default: return L("无法识别的记录")
        }
    }

    private func row(_ icon: String, _ label: String, _ count: Int, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 20)
            Text(label)
            Spacer(minLength: 16)
            Text(count, format: .number).monospacedDigit().foregroundStyle(.secondary)
        }.frame(minHeight: 30).accessibilityElement(children: .combine)
    }

    var body: some View {
        let missing = Self.rows.filter { (omitted[$0.key] ?? 0) > 0 }
        let extra = Self.bookkeeping.reduce(0) { $0 + (omitted[$1] ?? 0) }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("会迁移")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                row("checkmark.circle.fill", L("对话文字"), messages, .green)
            }
            if !missing.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("不会迁移")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(missing, id: \.key) { item in
                        row(item.icon, name(item.key), omitted[item.key]!, item.warn ? .orange : .muted)
                    }
                }
            }
            if extra > 0 {
                Divider()
                Text(L("另外略过 ") + extra.formatted() + L(" 条客户端内部记录，不影响对话文字。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.system(size: 13)).padding(18).frame(width: 310, alignment: .leading).background(Color.panelSurface)
    }
}
