import SwiftUI

struct SkillBadge: View {
    let status: String
    var body: some View {
        let ready = status == "ready"
        let exists = status == "exists"
        let text = status == "shared" ? L("共用目录") : status == "managed" ? L("只读") : ready ? L("可迁移") : exists ? L("已存在") : L("受限")
        HStack(spacing: 4) {
            Image(systemName: status == "shared" ? "link" : status == "managed" ? "lock" : ready ? "arrow.right.circle" : exists ? "checkmark.circle" : "exclamationmark.triangle")
            Text(text)
        }.font(.system(size: 11, weight: .medium))
            .foregroundStyle(ready ? Color.accent : (exists || status == "managed" || status == "shared") ? Color.muted : Color.orange).fixedSize()
    }
}

struct SkillFilter: View {
    @EnvironmentObject var m: Library
    var body: some View {
        Menu {
            Picker(L("筛选 Skills"), selection: $m.filter) {
                Text(L("全部")).tag("all")
                Text(L("可迁移")).tag("ready")
                Text(L("已存在")).tag("exists")
                Text(L("受限")).tag("blocked")
                Text(L("只读")).tag("managed")
                Text(L("共用目录")).tag("shared")
            }
        } label: {
            Text(["shared": L("共用目录"), "managed": L("只读"), "all": L("全部"), "ready": L("可迁移"), "exists": L("已存在"), "blocked": L("受限")][m.filter] ?? L("全部"))
        }.menuStyle(.borderlessButton).fixedSize()
            .onChange(of: m.filter) { _, _ in
                guard !m.blocking else { return }
                if let current = m.current, m.matches.contains(where: { $0.id == current.id }) { return }
                if let first = m.matches.first { m.select(first) }
                else { m.current = nil; m.preview = nil; m.result = nil }
            }
    }
}

struct SkillLocations: View {
    @EnvironmentObject var m: Library
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(L("扫描位置")).font(.title3.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach([m.source, m.target], id: \.self) { client in
                        HStack {
                            Client(name: client == m.source ? m.from : m.to)
                            Text(String(m.total(client))).foregroundStyle(.secondary)
                            Spacer()
                            Text(client == m.source ? L("来源") : L("目标")).foregroundStyle(.secondary)
                        }
                        ForEach(m.locations.filter { $0.client == client }, id: \.path) { loc in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(verbatim: m.shortPath(loc.path)).textSelection(.enabled)
                                        .font(.system(size: 12, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
                                    Spacer()
                                    if loc.status == "missing" { Text(L("不存在")).foregroundStyle(.secondary) }
                                    else if loc.status == "unavailable" { Text(L("检查不完整")).foregroundStyle(.orange) }
                                    else { Text(String(loc.count)).monospacedDigit() }
                                }
                                if loc.synced > 0 { Text(L("只读") + " · \(loc.synced)").foregroundStyle(.secondary) }
                                if loc.skipped > 0 { Text(L("已跳过链接或受限项") + " · \(loc.skipped)").foregroundStyle(.secondary) }
                            }
                        }
                        Divider()
                    }
                    Label(L("写入位置"), systemImage: "tray.and.arrow.down").font(.headline)
                    Text(verbatim: m.shortPath(m.root(m.target))).textSelection(.enabled)
                    Text(L("发现过程只读。目录不存在时，仅在确认复制后创建目标目录。"))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }.padding(20).frame(width: 450, height: 390)
    }
}

struct SkillPaths: View {
    @EnvironmentObject var m: Library
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
            GridRow {
                Text(L("来源")).foregroundStyle(.secondary)
                Text(verbatim: m.shortPath(m.current?.path ?? "")).textSelection(.enabled)
            }
            GridRow {
                Text(L("写入位置")).foregroundStyle(.secondary)
                Text(verbatim: m.shortPath(m.root(m.target))).textSelection(.enabled)
            }
        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        if let entry = m.current, let name = entry.logical, entry.title != name {
            Text(L("声明名称") + " · " + name).font(.callout).textSelection(.enabled)
        }
        if m.current?.duplicate == true {
            Label(L("来源有同名 Skill，请核对路径"), systemImage: "square.on.square").foregroundStyle(.orange)
        }
        Divider()
    }
}

struct ManagedSkill: View {
    @EnvironmentObject var m: Library
    let item: Entry
    var body: some View {
        let builtin = item.origin == "anthropic" || item.origin == "cursor"
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 15) {
                        Image(systemName: builtin ? "shippingbox.fill" : "icloud.fill")
                            .font(.system(size: 23, weight: .medium)).foregroundStyle(.teal)
                            .frame(width: 50, height: 50)
                            .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: item.title).font(.system(size: 21, weight: .semibold))
                                .textSelection(.enabled)
                            Text(item.kind).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Label(L("只读"), systemImage: "lock.fill")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.vertical, 6).padding(.horizontal, 10)
                            .background(.quaternary, in: Capsule()).fixedSize()
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 9) {
                        Text(builtin ? L("客户端自带 Skill 无法复制") : L("账户同步 Skill 仅供查看"))
                            .font(.headline)
                        Text(builtin ? L("这项 Skill 由客户端管理。只有独立安装的本地 Skill 可以迁移。") :
                             L("Claude Code 负责同步这项 Skill。Relay 可以显示名称和来源，但不会复制或修改同步缓存。"))
                            .foregroundStyle(.secondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    }
                    Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 14) {
                        GridRow {
                            Text(L("来源")).foregroundStyle(.secondary)
                            Text(item.origin == "anthropic-example" ? L("Anthropic 官方示例") :
                                 builtin ? m.from : L("Claude 同步 Skill"))
                        }
                        GridRow {
                            Text(L("位置")).foregroundStyle(.secondary)
                            Text(verbatim: m.shortPath(item.section)).font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                }.padding(30).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Label(item.origin == "cursor" ? L("只读") : L("客户端管理"), systemImage: "lock").foregroundStyle(.secondary)
                Spacer()
                if m.entries.contains(where: { $0.status == "ready" }) {
                    Button {
                        m.query = ""
                        m.filter = "ready"
                    } label: {
                        Label(L("查看可迁移 Skill"), systemImage: "arrow.right.circle")
                    }.controlSize(.large)
                } else {
                    Button {
                        m.changePair(m.target, m.source)
                    } label: {
                        Label(L("交换来源和目标"), systemImage: "arrow.left.arrow.right")
                    }.controlSize(.large)
                }
            }.padding(.horizontal, 30).padding(.vertical, 17)
        }
    }
}

struct SkillWarnings: View {
    let risks: [String: [String]]
    @State private var showing = false
    private var labels: [String: String] {
        ["script": L("脚本或可执行文件"), "binary": L("无法预览"), "masked": L("预览已遮盖"), "truncated": L("超出预览长度")]
    }
    var body: some View {
        Button { showing = true } label: {
            Label(String(risks.count) + L(" 个标记文件 · 查看原文件风险"), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }.buttonStyle(.plain)
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("预览可能截断或遮盖内容。复制保留原始文件，目标客户端可能自动加载。"))
                        .fixedSize(horizontal: false, vertical: true)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 9) {
                            ForEach(risks.keys.sorted(), id: \.self) { path in
                                Text(verbatim: path).font(.body.monospaced()).textSelection(.enabled)
                                Text(verbatim: risks[path, default: []].compactMap { labels[$0] }.joined(separator: " · "))
                                    .foregroundStyle(.secondary)
                                Divider()
                            }
                        }
                    }.frame(height: min(250, CGFloat(risks.count) * 75))
                }.padding(18).frame(width: 370)
            }
    }
}
