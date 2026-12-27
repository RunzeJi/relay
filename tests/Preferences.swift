import Foundation

// Run write, read and reset in separate processes with a unique test suite.
@main struct PreferencesTest {
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 4, UUID(uuidString: args[1]) != nil else { exit(1) }
        let suite = "local.rah.Relay.test." + args[1]
        let defaults = UserDefaults(suiteName: suite)!
        let store = LibraryPreferences(defaults: defaults)
        let values = ["codex": args[2] + "/Codex Home", "claude": args[2] + "/Claude"]
        switch args[3] {
        case "write":
            precondition(store.read().isEmpty)
            store.save(values.merging(["pi.skills": "/ignored"]) { _, new in new })
        case "read":
            precondition(store.read() == values)
            store.save(["claude": values["claude"]!])
        case "restore":
            precondition(store.read() == ["claude": values["claude"]!])
            store.save([:])
        case "check":
            precondition(store.read().isEmpty)
            defaults.removePersistentDomain(forName: suite)
        default: exit(2)
        }
        precondition(defaults.synchronize())
        print("OK", args[3])
    }
}
