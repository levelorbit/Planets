import AppKit
import Testing
@testable import Planets
@testable import PlanetsCore

@MainActor
@Suite struct ConfigStoreTests {
    let directory: URL
    var url: URL { directory.appendingPathComponent("planets.toml") }
    let notUTF8 = Data("[tiling]\ngaps = 4 # caf".utf8) + Data([0xE9, 0x0A])

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("planets-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @Test func resolutionBacksUpReloadsAndFollowsSymlinks() throws {
        let actual = directory.appendingPathComponent("linked.toml")
        let original = "[tiling]\nsmart_gaps = false # local\n"
        try original.write(to: actual, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: actual)
        let store = ConfigStore(url: url)
        var updates = 0
        store.onChange = { _ in updates += 1 }
        let review = try #require(store.review)
        let backup = try store.resolve(review, selections: [0: 0])
        #expect(try String(contentsOf: backup, encoding: .utf8) == original)
        #expect(try String(contentsOf: actual, encoding: .utf8) == "[tiling]\nsmart_gaps = true # local\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: url.path) == actual.path)
        #expect(store.config.layout.smartGaps)
        #expect(store.review?.issues.isEmpty == true)
        #expect(updates == 1)
    }

    @Test func staleReviewCannotOverwriteAnotherEdit() throws {
        try Data("smart_gaps = false".utf8).write(to: url)
        let store = ConfigStore(url: url)
        let review = try #require(store.review)
        let latest = "gaps = 5\nsmart_gaps = false"
        try Data(latest.utf8).write(to: url)
        #expect(throws: ConfigError.self) { try store.resolve(review, selections: [0: 0]) }
        #expect(try String(contentsOf: url, encoding: .utf8) == latest)
        #expect(store.config.layout.outerGap == 5)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["planets.toml"])
    }

    @Test func reviewSeparatesOptionalUpdatesAndKeepsEachBackup() throws {
        let original = "[tiling]\nsmart_gaps = false\n[appearance]\nfocus_glow = false\n"
        try Data(original.utf8).write(to: url)
        let store = ConfigStore(url: url)
        let item = try #require(ConfigReviewController.menuItem(for: store) { _ in })
        #expect(item.submenu == nil)
        #expect(item.badge?.stringValue == "2 Auto-Fixes")
        let first = try #require(store.review)
        let backup = try store.resolve(first, selections: [0: 0])
        let next = try #require(store.review)
        let secondBackup = try store.resolve(next, selections: [0: 0])
        #expect(backup != secondBackup)
        #expect(try String(contentsOf: backup, encoding: .utf8) == original)
        #expect(try String(contentsOf: secondBackup, encoding: .utf8) == next.source)
        #expect(ConfigReviewController.menuItem(for: store) { _ in } == nil)
        #expect(store.config.layout.smartGaps)
    }

    private func buttons(in view: NSView) -> [NSButton] {
        view.subviews.compactMap { $0 as? NSButton } + view.subviews.flatMap { buttons(in: $0) }
    }

    private func invoke(_ button: NSButton) throws {
        let action = try #require(button.action)
        #expect(NSApp.sendAction(action, to: button.target, from: button))
    }

    @Test func oneMenuActionOffersBothFixesWithOneBackupAndOneReload() throws {
        let text = "[tiling]\nsmart_gaps = false # keep this note\n[appearance]\nfocus_glow = false"
        try Data(text.utf8).write(to: url)
        let store = ConfigStore(url: url)
        var shown: ConfigReview?
        let item = try #require(ConfigReviewController.menuItem(for: store) { shown = $0 })
        let action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
        let document = try #require(shown)
        var closed = false
        var updates = 0
        store.onChange = { _ in updates += 1 }
        let controller = ConfigReviewController(document: document, store: store) { closed = true }
        let controls = buttons(in: controller.view)
        let smart = try #require(controls.first { $0.title == "Use smart gaps" })
        let apply = try #require(controls.first { $0.title == "Apply 2 Fixes" })
        smart.state = .off
        try invoke(smart)
        #expect(apply.title == "Apply 1 Fix")
        #expect(controller.selections == [1: 0])
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
        smart.state = .on
        try invoke(smart)
        try invoke(apply)
        #expect(try String(contentsOf: url, encoding: .utf8) == "[tiling]\nsmart_gaps = true # keep this note\n# [appearance]\n# focus_glow = false")
        #expect(closed && updates == 1)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let backups = files.filter { $0.pathExtension == "bak" }
        #expect(backups.count == 1)
        let backup = try #require(backups.first)
        #expect(try String(contentsOf: backup, encoding: .utf8) == text)
    }

    @Test func conflictingValuesRequireAnExplicitChoiceAndCancelDoesNotWrite() throws {
        let text = "gaps = 2\n[tiling]\ngaps = 10"
        try Data(text.utf8).write(to: url)
        let store = ConfigStore(url: url)
        let document = try #require(store.review)
        var closed = false
        let controller = ConfigReviewController(document: document, store: store) { closed = true }
        let controls = buttons(in: controller.view)
        let apply = try #require(controls.first { $0.title == "Apply" })
        #expect(controller.selections.isEmpty)
        #expect(!apply.isEnabled)
        let choice = try #require(controls.first { $0.title.hasPrefix("Line 3") })
        try invoke(choice)
        #expect(controller.selections == [0: 0])
        #expect(apply.isEnabled)
        let cancel = try #require(controls.first { $0.title == "Cancel" })
        try invoke(cancel)
        #expect(closed)
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
    }

    @Test func warningsAreNeverLabeledAsAutomaticFixes() throws {
        try Data("[tiling]\ngapz = 2".utf8).write(to: url)
        let store = ConfigStore(url: url)
        let item = try #require(ConfigReviewController.menuItem(for: store) { _ in })
        #expect(item.badge?.stringValue == "1 Warning")
        let document = try #require(store.review)
        let controller = ConfigReviewController(document: document, store: store) {}
        let controls = buttons(in: controller.view)
        #expect(!controls.contains { $0.title.hasPrefix("Apply") })
        #expect(controls.contains { $0.title == "Open Config" })
    }

    @Test func duplicateResolutionRecoversLastGoodConfigAndMenu() throws {
        try Data("gaps = 8".utf8).write(to: url)
        let store = ConfigStore(url: url)
        #expect(ConfigReviewController.menuItem(for: store) { _ in } == nil)
        try Data("gaps = 4\ngaps = 2".utf8).write(to: url)
        store.load()
        #expect(store.error != nil)
        #expect(store.config.layout.innerGap == 8)
        let item = try #require(ConfigReviewController.menuItem(for: store) { _ in })
        #expect(item.badge?.stringValue == "1 Conflict")
        #expect(item.submenu == nil)
        let review = try #require(store.review)
        try store.resolve(review, selections: [0: 1])
        #expect(store.error == nil)
        #expect(store.config.layout.innerGap == 2)
        #expect(ConfigReviewController.menuItem(for: store) { _ in } == nil)
    }

    @Test func aMissingFileIsCreatedWithTheDefaults() throws {
        let store = ConfigStore(url: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == Config.defaultFileContents)
        #expect(store.error == nil)
    }

    @Test func aFileThatIsntUTF8IsAnErrorNotTheDefaults() throws {
        try notUTF8.write(to: url)
        let store = ConfigStore(url: url)
        #expect(store.error == "planets.toml isn't UTF-8 text")
    }

    @Test func aFileThatStopsBeingUTF8KeepsTheLastGoodSettings() throws {
        try Data("[tiling]\ngaps = 4\n".utf8).write(to: url)
        let store = ConfigStore(url: url)
        #expect(store.config.layout.innerGap == 4)
        try notUTF8.write(to: url)
        store.load()
        #expect(store.error != nil)
        #expect(store.config.layout.innerGap == 4)
        try Data("[tiling]\ngaps = 6\n".utf8).write(to: url)
        store.load()
        #expect(store.error == nil)
        #expect(store.config.layout.innerGap == 6)
    }
}

@Suite struct SingleInstanceTests {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("planets-lock-\(UUID().uuidString)")

    private func holdLock() -> Int32 {
        let fd = open(directory.appendingPathComponent("planets.lock").path, O_RDWR | O_CREAT, 0o600)
        return flock(fd, LOCK_EX | LOCK_NB) == 0 ? fd : -1
    }

    @Test func theFirstCopyTakesTheLockAndKeepsIt() throws {
        #expect(Lifecycle.claimSingleInstance(in: directory))
        #expect(holdLock() == -1)
    }

    @Test func aSecondCopyIsTurnedAway() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let held = holdLock()
        #expect(held >= 0)
        #expect(!Lifecycle.claimSingleInstance(in: directory))
        close(held)
    }
}
