import Foundation
import Testing
@testable import WaypointCore

// Fork (halcyon-hermes): library rows per WoW license.

private let wow1 = WoWGameAccount(id: "101", name: "WoW1")
private let wow2 = WoWGameAccount(id: "102", name: "WoW2")

@Test func nothingPickedShowsEveryGame() {
    #expect(LibraryPicks().rows(for: ["wow", "wow_classic"]) == nil)
}

@Test func pickedRowsFollowTheLibraryOrderAndKeepTheirOwnOrderPerGame() {
    let picks = LibraryPicks([
        LibraryPick(uid: "wow_classic"),
        LibraryPick(uid: "wow", license: wow2),
        LibraryPick(uid: "wow", license: wow1),
    ])
    let rows = picks.rows(for: ["wow", "hs", "wow_classic"])
    #expect(rows?.map(\.key) == ["wow#102", "wow#101", "wow_classic"])
}

@Test func picksOfGamesNoLongerInstalledAreSkippedAndNoneLeftShowsAll() {
    let picks = LibraryPicks([LibraryPick(uid: "wow", license: wow1), LibraryPick(uid: "gone")])
    #expect(picks.rows(for: ["wow"])?.map(\.key) == ["wow#101"])
    #expect(picks.rows(for: ["hs"]) == nil)
}

@Test func repeatedAndMalformedPicksAreDropped() {
    let bad = WoWGameAccount(id: "1 2", name: "WoW1")
    let picks = LibraryPicks([
        LibraryPick(uid: "wow", license: wow1),
        LibraryPick(uid: "wow", license: WoWGameAccount(id: "101", name: "Renamed")),
        LibraryPick(uid: "wow", license: bad),
        LibraryPick(uid: ""),
        LibraryPick(uid: "wow"),
    ])
    #expect(picks.picks.map(\.key) == ["wow#101", "wow"])
    #expect(picks.contains(LibraryPick(uid: "wow", license: wow1)))
    #expect(!picks.contains(LibraryPick(uid: "wow", license: wow2)))
}

@Test func picksSurviveARestartAndClearingRemovesThem() throws {
    let suite = "WaypointCoreTests.libraryPicks.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let picks = LibraryPicks([LibraryPick(uid: "wow", license: wow1), LibraryPick(uid: "wow", license: wow2)])
    picks.save(to: defaults)
    #expect(LibraryPicks.load(from: defaults) == picks)
    LibraryPicks().save(to: defaults)
    #expect(defaults.data(forKey: LibraryPicks.defaultsKey) == nil)
    #expect(LibraryPicks.load(from: defaults).isEmpty)
}

@Test func aLicenseRowRunsOnlyWhileItsOwnClientRuns() throws {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000.123456)
    var clients = LicenseClients()
    clients.set(pid: 4242, start: start, for: "wow#101")
    let alive: (Int32, Date) -> Bool = { pid, date in pid == 4242 && date == start }
    #expect(clients.isRunning("wow#101", alive: alive))
    #expect(!clients.isRunning("wow#102", alive: alive))
    // The pid reused by another process (other start time) isn't the client.
    #expect(!clients.isRunning("wow#101", alive: { pid, _ in pid == 4242 && false }))
    #expect(clients.pruned(alive: { _, _ in false }) == LicenseClients())
    #expect(clients.pruned(alive: alive) == clients)
}

@Test func aLicenseClientSurvivesWaypointRestarting() throws {
    let suite = "WaypointCoreTests.licenseClients.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    // This test process itself stands in for a running WoW client.
    var clients = LicenseClients()
    clients.record(pid: getpid(), for: "wow#101")
    clients.save(to: defaults)
    let loaded = LicenseClients.load(from: defaults)
    #expect(loaded.isRunning("wow#101"))
    #expect(loaded.pruned() == loaded)
    // A pid that isn't running is never recorded.
    var none = LicenseClients()
    none.record(pid: 999_999, for: "wow#102")
    #expect(none == LicenseClients())
}
