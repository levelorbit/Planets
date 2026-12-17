import AppKit
import PlanetsCore
import Testing
@testable import Planets

@Suite @MainActor struct UpdaterTests {
    let current = Version("1.0.0")!
    let update: Updater.Update = (Version("1.0.1")!, URL(string: "https://example.org/Planets.zip")!)

    @Test func noticeSurvivesRelaunchUntilSeenAndSkipsFreshInstallsAndDowngrades() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(UpdateNotice.pending(current: current, in: directory) == nil)
        #expect(UpdateNotice.pending(current: current, in: directory) == nil)
        #expect(UpdateNotice.pending(current: update.version, in: directory)?.version == update.version)
        let notice = try #require(UpdateNotice.pending(current: update.version, in: directory))
        #expect(notice.menuItem().title == "Updated to Planets 1.0.1")
        notice.acknowledge()
        #expect(UpdateNotice.pending(current: update.version, in: directory) == nil)
        #expect(UpdateNotice.pending(current: current, in: directory) == nil)
        #expect(UpdateNotice.pending(current: update.version, in: directory) == nil)
    }

    @Test func upgradesFromBeforeVersionTrackingShowOneNotice() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("{}".utf8).write(to: directory.appendingPathComponent("state.json"))
        let notice = try #require(UpdateNotice.pending(current: current, in: directory))
        notice.acknowledge()
        #expect(UpdateNotice.pending(current: current, in: directory) == nil)
    }

    @Test func menuOffersOneActionAtATime() {
        var checks = 0
        var restarts = 0
        func item(_ state: Updater.State) -> NSMenuItem {
            UpdateMenu.item(for: state, check: { checks += 1 }, restart: { restarts += 1 })
        }
        let check = item(.idle)
        #expect(check.title == "Check for Updates…")
        MenuTarget.shared.run(check)
        #expect(checks == 1 && restarts == 0)
        for state in [Updater.State.checking, .installing(update.version)] {
            let busy = item(state)
            #expect(!busy.isEnabled && busy.action == nil)
        }
        let ready = item(.ready(update.version))
        #expect(ready.title == "Restart to Update to 1.0.1")
        MenuTarget.shared.run(ready)
        #expect(checks == 1 && restarts == 1)
    }

    @Test func manualChecksWorkWithAutomaticUpdatesOff() async throws {
        var checks = 0
        var installs = 0
        let updater = Updater(current: current, obstacle: nil, latest: { _ in
            checks += 1
            return update
        }, install: { _ in installs += 1 })
        _ = try await updater.check()
        #expect(checks == 0)
        let declined = try await updater.check { _ in false }
        #expect(declined == nil && updater.state == .idle && installs == 0)
        let accepted = try await updater.check { $0 == update.version }
        #expect(accepted == .ready(update.version))
        #expect(updater.state == .ready(update.version))
        _ = try await updater.check { _ in true }
        #expect(checks == 2 && installs == 1)
    }

    @Test func manualChecksRespectInstallationRestrictions() async throws {
        let updater = Updater(current: current, obstacle: "Read-only", latest: { _ in update },
                              install: { _ in Issue.record("Unexpected install") })
        let result = try await updater.check { _ in Issue.record("Unexpected confirmation"); return true }
        #expect(result == .manualDownload(update.version))
        #expect(updater.state == .idle)
    }

    @Test func failedLookupCanBeRetried() async throws {
        var first = true
        let updater = Updater(current: current, obstacle: nil, latest: { _ in
            if first {
                first = false
                throw URLError(.notConnectedToInternet)
            }
            return nil
        }, install: { _ in Issue.record("Unexpected install") })
        await #expect(throws: URLError.self) { try await updater.check { _ in true } }
        #expect(updater.state == .idle)
        let result = try await updater.check { _ in true }
        #expect(result == .current(current))
    }

    @Test func automaticChecksStillInstallWithoutPrompting() async throws {
        var installed: Version?
        let updater = Updater(current: current, obstacle: nil, latest: { _ in update }, install: { installed = $0.version })
        updater.setEnabled(true)
        defer { updater.setEnabled(false) }
        let result = try await updater.check()
        #expect(result == .ready(update.version))
        #expect(installed == update.version)
    }
}
