import SwiftUI

struct RelaySettings: View {
    @EnvironmentObject private var m: Library

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text(L("通用")).font(.title2.bold())
                Spacer()
                if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                    Text(verbatim: "Relay " + version).font(.callout).foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 12) {
                GridRow {
                    Text("Language / 语言")
                    Picker("Language / 语言", selection: Binding(get: { m.language }, set: { m.setLanguage($0) })) {
                        Text(L("跟随系统")).tag("system")
                        Text("简体中文").tag("zh-Hans")
                        Text("English").tag("en")
                    }.labelsHidden().frame(width: 190).disabled(m.settingsLocked)
                }
                GridRow {
                    Text(L("外观"))
                    Picker(L("外观"), selection: $m.theme) {
                        Text(L("跟随系统")).tag("system")
                        Text(L("浅色")).tag("light")
                        Text(L("深色")).tag("dark")
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 260)
                }
            }
            Divider()
            Text(L("客户端数据目录")).font(.title2.bold())
            Text(L("Relay 从这些根目录读取会话和 Skills，并将导入内容写入对应客户端。目标工程在每次导入时单独选择。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                directory("codex")
                Divider().padding(.horizontal, 16)
                directory("claude")
                Divider().padding(.horizontal, 16)
                directory(LibraryPreferences.openCode)
            }
            .background(Color.editorSurface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
            Label(m.demo ? L("导览使用示例数据，结束后可更改目录。") : L("目录更改立即生效。恢复默认不会移动或删除文件。"),
                  systemImage: m.demo ? "lock" : "info.circle")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(24).frame(width: 544).background(Color.panelSurface)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func directory(_ client: String) -> some View {
        let path = m.baseDirectory(client)
        let custom = m.roots[client] != nil
        let sessionsOnly = client == LibraryPreferences.openCode
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Client(name: Harness.spec(sessionsOnly ? "opencode" : client).name)
                if sessionsOnly { Text(L("仅会话")).font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button(L("恢复默认")) { m.setLibrary(client, path: nil) }
                    .disabled(!custom)
                Button(L("选择目录…")) { m.chooseLibrary(client) }
            }.disabled(m.demo || m.settingsLocked)
            HStack(spacing: 7) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(verbatim: m.demo ? m.shortPath(path) : path)
                    .font(.system(size: 12, design: .monospaced)).lineLimit(2)
                    .truncationMode(.middle).textSelection(.enabled).help(path)
            }
            if custom && !Library.isFolder(path) {
                Label(L("目录不可用，请重新选择。"), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
        }.padding(16)
    }
}
