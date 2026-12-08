import XCTest
@testable import ConfigKit

final class SettingsSyncTests: XCTestCase {
    private func dock(_ id: UUID, display: String, name: String = "Dev") -> DockModel {
        DockModel(id: id, name: name, items: [], binding: Binding(mode: .spaces, displayUUIDs: [display]))
    }

    private let meta = { (id: String?, t: TimeInterval) in SyncEnvelope.Meta(deviceID: id, deviceName: "Mac", modified: Date(timeIntervalSince1970: t)) }

    func testHashIgnoresBindingsAndMachineSettings() {
        let id = UUID()
        var a = Config(docks: [dock(id, display: "A")])
        var b = Config(docks: [dock(id, display: "B")])
        a.global.launchAtLogin = true
        b.global.hideSystemDock = true
        // Launch-time and per-Mac changes leave the hash alone, so they never bump "local modified".
        b.global.onboardingShown = true
        b.global.priorDockAutohide = true
        b.global.pausedByReplace = [id]
        b.global.mode = DockmanMode.allCases.first
        XCTAssertEqual(SettingsSync.hash(a), SettingsSync.hash(b))
        b.docks[0].name = "Other"
        XCTAssertNotEqual(SettingsSync.hash(a), SettingsSync.hash(b))
    }

    func testDecide() {
        let d = { (remote: SyncEnvelope.Meta?, remoteHash: String?, last: String?, localT: TimeInterval) in
            SettingsSync.decide(localHash: "L", localModified: Date(timeIntervalSince1970: localT), remote: remote,
                                remoteHash: remoteHash, lastHash: last, deviceID: "Me")
        }
        XCTAssertEqual(d(nil, nil, nil, 0), .write)                       // no file yet
        XCTAssertEqual(d(meta("Other", 100), "L", nil, 0), .ignore)       // same content (e.g. our own write)
        XCTAssertEqual(d(meta("Other", 100), "R", "R", 0), .write)        // already applied; local changed since
        XCTAssertEqual(d(meta("Me", 100), "R", "X", 0), .write)           // our own older write
        XCTAssertEqual(d(meta("Me", 100), "R", nil, 0), .write)           // ours even before a recorded sync
        XCTAssertEqual(d(meta("Other", 100), "R", "X", 50), .apply)       // newer from another Mac
        XCTAssertEqual(d(meta("Other", 100), "R", "X", 200), .write)      // local is newer: it wins
        XCTAssertEqual(d(meta("Other", 100), "R", "L", 200), .apply)      // no local edits since last sync
        var newer = meta("Other", 100)
        newer.schemaVersion = Config.currentSchemaVersion + 1
        XCTAssertEqual(d(newer, "R", nil, 0), .ignore)
    }

    func testFirstSyncAppliesFolderCopyEvenIfLocalLooksNewer() {
        let r = SettingsSync.decide(localHash: "L", localModified: .distantFuture, remote: meta("Other", 0),
                                    remoteHash: "R", lastHash: nil, deviceID: "Me")
        XCTAssertEqual(r, .apply)
    }

    func testDeviceIdentityIsTheIDNotTheName() {
        let d = { (id: String?) in
            SettingsSync.decide(localHash: "L", localModified: Date(timeIntervalSince1970: 0),
                                remote: SyncEnvelope.Meta(deviceID: id, deviceName: "MacBook Pro", modified: Date(timeIntervalSince1970: 100)),
                                remoteHash: "R", lastHash: "X", deviceID: "Me")
        }
        XCTAssertEqual(d("Other"), .apply)   // same name, different install
        XCTAssertEqual(d(nil), .apply)       // old file: another Mac
        XCTAssertEqual(d("Me"), .write)      // our own write
        XCTAssertEqual(SettingsSync.decide(localHash: "L", localModified: .distantPast,
                                           remote: SyncEnvelope.Meta(deviceID: "Me", deviceName: "MacBook Pro", modified: Date()),
                                           remoteHash: "L", lastHash: "L", deviceID: "Me"), .ignore)
    }

    func testZeroDockGuard() {
        let some = Config(docks: [dock(UUID(), display: "A")])
        XCTAssertFalse(SettingsSync.isSafeToApply(remote: Config(docks: []), over: some))
        XCTAssertTrue(SettingsSync.isSafeToApply(remote: Config(docks: []), over: Config(docks: [])))
        XCTAssertTrue(SettingsSync.isSafeToApply(remote: some, over: Config(docks: [])))
    }

    func testSharedLeavesMachineSettingsOut() {
        var c = Config(docks: [dock(UUID(), display: "A")])
        c.global.hideSystemDock = true
        c.global.launchAtLogin = true
        c.global.access.bigTargets = !GlobalSettings().access.bigTargets
        let s = SettingsSync.shared(c)
        XCTAssertEqual(s.global.hideSystemDock, GlobalSettings().hideSystemDock)
        XCTAssertEqual(s.global.launchAtLogin, GlobalSettings().launchAtLogin)
        XCTAssertEqual(s.global.access, c.global.access)
        XCTAssertEqual(s.docks[0].binding, Binding())
        XCTAssertEqual(SettingsSync.hash(s), SettingsSync.hash(c))   // writing shared() doesn't change the hash
    }

    func testOldFileWithoutDeviceIDDecodes() throws {
        let json = #"{"meta":{"deviceName":"Old Mac","modified":0,"schemaVersion":1},"config":"# + 
            String(decoding: try JSONEncoder().encode(Config(docks: [])), as: UTF8.self) + "}"
        let env = try JSONDecoder().decode(SyncEnvelope.self, from: Data(json.utf8))
        XCTAssertNil(env.meta.deviceID)
        XCTAssertEqual(env.meta.deviceName, "Old Mac")
    }

    func testMergeKeepsLocalBindingsAndMachineSettings() {
        let shared = UUID(), remoteOnly = UUID()
        var local = Config(docks: [dock(shared, display: "LOCAL")])
        local.global.launchAtLogin = true
        local.global.hideSystemDock = true
        var remote = Config(docks: [dock(shared, display: "REMOTE", name: "Renamed"), dock(remoteOnly, display: "REMOTE")])
        remote.global.shortcuts = ShortcutPrefs()
        remote.global.access.bigTargets = !local.global.access.bigTargets
        remote.profiles = [Profile(name: "P", docks: [dock(shared, display: "REMOTE")])]

        let merged = SettingsSync.merge(remote: remote, into: local)
        XCTAssertEqual(merged.docks.map(\.name), ["Renamed", "Dev"])
        XCTAssertEqual(merged.docks[0].binding.displayUUIDs, ["LOCAL"])
        XCTAssertEqual(merged.docks[1].binding, Binding())   // new dock: starts unbound on this Mac
        XCTAssertEqual(merged.profiles[0].docks[0].binding.displayUUIDs, ["LOCAL"])
        XCTAssertTrue(merged.global.launchAtLogin)
        XCTAssertTrue(merged.global.hideSystemDock)
        XCTAssertEqual(merged.global.access, remote.global.access)
        // Applying then re-hashing must match the remote, or the two Macs would ping-pong.
        XCTAssertEqual(SettingsSync.hash(merged), SettingsSync.hash(remote))
    }

    func testBackupPruningKeepsNewestFive() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let names = (0..<8).map { SettingsSync.backupName(device: $0 % 2 == 0 ? "Mac-Book" : "iMac", date: base + Double($0) * 60) }
        let pruned = SettingsSync.backupsToPrune(names.shuffled() + ["other.txt"])
        XCTAssertEqual(Set(pruned), Set(names.prefix(3)))
    }

    func testEnvelopeRoundTrips() throws {
        let env = SyncEnvelope(meta: meta("id", 1_700_000_000), config: Config(docks: [dock(UUID(), display: "A")]))
        let data = try JSONEncoder().encode(env)
        XCTAssertEqual(try JSONDecoder().decode(SyncEnvelope.self, from: data), env)
    }

    func testNewDockArrivesPausedOnAReplaceModeMac() {
        let known = UUID(), newDock = UUID()
        var local = Config(docks: [dock(known, display: "LOCAL")])
        local.global.mode = .replace
        let remote = Config(docks: [dock(known, display: "REMOTE"), dock(newDock, display: "REMOTE")])
        let merged = SettingsSync.merge(remote: remote, into: local)
        XCTAssertFalse(merged.docks[1].enabled)                       // Replace shows one Dock
        XCTAssertEqual(merged.global.pausedByReplace, [newDock])      // Keep brings it back
        XCTAssertEqual(SettingsSync.hash(merged), SettingsSync.hash(remote))   // no ping-pong
        local.global.mode = .addOn
        XCTAssertTrue(SettingsSync.merge(remote: remote, into: local).docks[1].enabled)
    }

    func testJoiningReplaceMacTakesTheFolderMirrorAndKeepsProfilesAsSynced() {
        var ownMirror = dock(UUID(), display: "LOCAL"); ownMirror.mirrorsSystemDock = true
        var local = Config(docks: [ownMirror])
        local.global.mode = .replace
        var theirMirror = dock(UUID(), display: "REMOTE"); theirMirror.mirrorsSystemDock = true
        var remote = Config(docks: [theirMirror, dock(UUID(), display: "REMOTE")])
        remote.profiles = [Profile(name: "P", docks: [dock(UUID(), display: "REMOTE")])]
        let merged = SettingsSync.merge(remote: remote, into: local)
        XCTAssertTrue(merged.docks[0].enabled)               // this Mac's own mirror is dropped, so this one shows
        XCTAssertFalse(merged.docks[1].enabled)
        XCTAssertTrue(merged.profiles[0].docks[0].enabled)    // dormant until switched to
    }

    func testSavedProfilesKeepTheirOwnOnOff() {
        let main = UUID(), left = UUID()
        var leftOff = dock(left, display: "LOCAL"); leftOff.enabled = false
        let saved = Profile(name: "Full", docks: [dock(main, display: "LOCAL"), dock(left, display: "LOCAL")])
        var local = Config(docks: [dock(main, display: "LOCAL"), leftOff])
        local.profiles = [saved]
        let merged = SettingsSync.merge(remote: SettingsSync.shared(local), into: local)
        XCTAssertEqual(merged.profiles[0].docks.map(\.enabled), [true, true])   // not the live Left's "off"
        XCTAssertEqual(merged.docks.map(\.enabled), [true, false])
        var off = saved; off.docks[1].enabled = false
        var withOff = Config(docks: []); withOff.profiles = [off]
        XCTAssertFalse(SettingsSync.shared(withOff).profiles[0].docks[1].enabled)
    }

    func testAProfileOnlyCopyDoesNotDecideALiveDocksOnOff() {
        let x = UUID()
        var local = Config(docks: [dock(UUID(), display: "LOCAL")])
        local.global.mode = .replace
        local.profiles = [Profile(name: "P", docks: [dock(x, display: "SAVED")])]   // saved on, in Keep
        let merged = SettingsSync.merge(remote: Config(docks: [dock(x, display: "REMOTE")]), into: local)
        XCTAssertFalse(merged.docks[0].enabled)
        XCTAssertEqual(merged.docks[0].binding.displayUUIDs, ["SAVED"])   // bindings still come from this Mac
        XCTAssertTrue(merged.global.pausedByReplace.contains(x))
    }

    func testReplaceMacKeepsItsMirrorWhenTheFolderHasNone() {
        var own = dock(UUID(), display: "LOCAL"); own.mirrorsSystemDock = true
        var local = Config(docks: [own])
        local.global.mode = .replace
        let remote = Config(docks: [dock(UUID(), display: "REMOTE"), dock(UUID(), display: "REMOTE")])
        let merged = SettingsSync.merge(remote: remote, into: local)
        XCTAssertEqual(merged.docks.first?.id, own.id)
        XCTAssertTrue(merged.docks[0].enabled)
        XCTAssertEqual(Set(merged.global.pausedByReplace), Set(remote.docks.map(\.id)))
        XCTAssertEqual(merged.docks.filter(\.enabled).count, 1)
    }

    func testDwellClickStaysPerMac() {
        var local = Config(docks: [])
        var remote = Config(docks: [])
        remote.global.access.dwellClick = true
        XCTAssertFalse(SettingsSync.merge(remote: remote, into: local).global.access.dwellClick)
        local.global.access.dwellClick = true
        XCTAssertEqual(SettingsSync.hash(local), SettingsSync.hash(Config(docks: [])))
    }
}
