import SwiftUI

// Native integration fixture. Only the synthetic library created by Library.seed()
// is ever selected. This executable is never embedded in the distributed app.
@main struct SkillsWindow {
    @MainActor static func main() {
        guard CommandLine.arguments.contains("--demo") else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let model = Library()
        model.skill = true
        model.language = "zh-Hans"
        Strings.preference = "zh-Hans"
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 730),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Relay · Demo"
        window.center()
        window.appearance = NSAppearance(named: .aqua)
        let view = NSHostingView(rootView: RelayWorkspace().environmentObject(model).environment(\.locale, Locale(identifier: Strings.lang)))
        window.contentView = view
        window.orderFrontRegardless()
        Task { @MainActor in
            @MainActor func settle() async {
                for _ in 0..<180 {
                    if !model.busy { break }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                try? await Task.sleep(nanoseconds: 450_000_000)
                precondition(!model.busy && model.error == nil && model.demo)
            }
            @MainActor func snapshot(_ name: String) throws {
                window.displayIfNeeded()
                view.layoutSubtreeIfNeeded()
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                let folder = URL(fileURLWithPath: CommandLine.arguments[1])
                try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
                print(name, model.total("codex"), model.total("claude"), model.current?.status ?? "-")
            }
            do {
                model.refresh()
                await settle()
                let only = CommandLine.arguments.contains("--synced-only")
                precondition(model.entries.count == 7 && model.possible)
                if !only {
                    precondition(model.entries.filter { $0.status == "exists" }.count == 2)
                    try snapshot("skill-libraries")
                    model.select(model.entries.first { $0.status == "exists" }!)
                    await settle()
                    precondition(!model.possible)
                    try snapshot("skill-conflict")
                    model.select(model.entries.first { $0.status == "ready" }!)
                    await settle()
                    model.review()
                    precondition(model.confirm && model.destination.hasPrefix(model.sandbox.path + "/"))
                    model.apply()
                    await settle()
                    precondition(model.result?.saved != nil && !model.possible && model.current?.status == "exists")
                    precondition(model.total("claude") == 7)
                    try snapshot("skill-copied")
                }
                model.source = "claude"
                model.refresh()
                await settle()
                if only {
                    precondition(model.entries.count == 3 && !model.possible)
                    model.query = "report"
                    precondition(model.matches.count == 1)
                    model.select(model.matches[0])
                    model.query = ""
                    await settle()
                    try snapshot("skill-synced-only")
                } else {
                    precondition(model.entries.count == 7 && model.possible)
                    window.appearance = NSAppearance(named: .darkAqua)
                    model.setLanguage("en")
                    await settle()
                    try snapshot("skill-reverse-en")
                }
                window.orderOut(nil)
                exit(0)
            } catch { print(error); exit(1) }
        }
        app.run()
    }
}
