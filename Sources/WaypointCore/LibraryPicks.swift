import Foundation

/// Fork (halcyon-hermes): one launch row the user picked for the library: an
/// installed game, optionally on one WoW license, so WoW1 and WoW2 each get
/// a row of their own and can run side by side (multiboxing).
public struct LibraryPick: Codable, Equatable, Sendable {
    /// The game's library id (`Game.id`).
    public var uid: String
    /// The WoW license this row launches on; nil launches as the game's own
    /// row does (its saved WoW Account choice).
    public var license: WoWGameAccount?

    public init(uid: String, license: WoWGameAccount? = nil) {
        self.uid = uid
        self.license = license
    }

    /// Tells rows apart: the game, plus the license id.
    public var key: String { license.map { "\(uid)#\($0.id)" } ?? uid }

    var isValid: Bool { WoWAccountStore.isValidScope(uid) && (license?.isValid ?? true) }
}

/// The picked rows, in the order the picker lists them. None picked: the
/// library shows every game, one row each, as upstream does.
public struct LibraryPicks: Codable, Equatable, Sendable {
    public private(set) var picks: [LibraryPick] = []

    static let maxPicks = 64
    public static let defaultsKey = "fork.libraryPicks"

    /// Drops malformed and repeated rows (same game and license).
    public init(_ picks: [LibraryPick] = []) {
        var seen = Set<String>()
        self.picks = Array(picks.filter { $0.isValid && seen.insert($0.key).inserted }.prefix(Self.maxPicks))
    }

    public var isEmpty: Bool { picks.isEmpty }

    public func contains(_ pick: LibraryPick) -> Bool { picks.contains { $0.key == pick.key } }

    /// The rows to show for the games present, in their library order; each
    /// game's rows keep their picked order. `nil`: show every game, because
    /// nothing is picked or none of the picked games is installed any more
    /// (an empty library would look broken).
    public func rows(for gameIDs: [String]) -> [LibraryPick]? {
        guard !picks.isEmpty else { return nil }
        let rows = gameIDs.flatMap { id in picks.filter { $0.uid == id } }
        return rows.isEmpty ? nil : rows
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: defaultsKey), data.count <= 64 * 1024,
              let picks = try? JSONDecoder().decode([LibraryPick].self, from: data) else { return Self() }
        return Self(picks)
    }

    public func save(to defaults: UserDefaults = .standard) {
        if picks.isEmpty { defaults.removeObject(forKey: Self.defaultsKey) }
        else { defaults.set(try? JSONEncoder().encode(picks), forKey: Self.defaultsKey) }
    }
}

/// Fork: the clients started from license rows, by `LibraryPick.key`, so a
/// row says Running only while its own client runs. A process is matched by
/// pid and start time, which also survives Waypoint quitting and reopening.
public struct LicenseClients: Codable, Equatable, Sendable {
    struct Client: Codable, Equatable, Sendable {
        var pid: Int32
        var start: Date
    }

    private var clients: [String: Client] = [:]
    public static let defaultsKey = "fork.licenseClients"

    public init() {}

    public mutating func record(pid: Int32, for key: String) {
        guard let start = ProcessStart.date(of: pid) else { return }
        clients[key] = Client(pid: pid, start: start)
    }

    public func isRunning(_ key: String, alive: (Int32, Date) -> Bool = LicenseClients.alive(pid:start:)) -> Bool {
        clients[key].map { alive($0.pid, $0.start) } ?? false
    }

    /// Without the clients that have quit.
    public func pruned(alive: (Int32, Date) -> Bool = LicenseClients.alive(pid:start:)) -> Self {
        var copy = self
        copy.clients = clients.filter { alive($0.value.pid, $0.value.start) }
        return copy
    }

    public static func alive(pid: Int32, start: Date) -> Bool {
        guard let now = ProcessStart.date(of: pid) else { return false }
        return abs(now.timeIntervalSince(start)) < 0.001
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.defaultsKey)
    }

    /// Test seam: a client with a given start date.
    mutating func set(pid: Int32, start: Date, for key: String) { clients[key] = Client(pid: pid, start: start) }
}
