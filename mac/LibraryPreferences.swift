import Foundation

struct LibraryPreferences {
    static let clients = ["codex", "claude"]
    let defaults: UserDefaults
    private let key = "RelayLibraryRoots"

    func read() -> [String: String] {
        let saved = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        return saved.filter { Self.clients.contains($0.key) && $0.value.hasPrefix("/") }
    }

    func save(_ roots: [String: String]) {
        let bases = roots.filter { Self.clients.contains($0.key) }
        if bases.isEmpty { defaults.removeObject(forKey: key) }
        else { defaults.set(bases, forKey: key) }
    }
}
