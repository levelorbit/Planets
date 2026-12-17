import AppKit
import PlanetsCore
import Security

@MainActor
final class Updater {
    enum State: Equatable {
        case idle, checking, installing(Version), ready(Version)
    }

    enum Outcome: Equatable {
        case current(Version), manualDownload(Version), ready(Version)
    }

    typealias Update = (version: Version, archive: URL)

    private let current: Version?
    private let obstacle: String?
    private let latest: (Version) async throws -> Update?
    private let install: (Update) async throws -> Void
    private(set) var state = State.idle
    var onReady: (() -> Void)?
    var canRestart: () -> Bool = { true }
    var restart: () -> Void = {}

    private var checkTimer: Timer?
    private var restTimer: Timer?
    private var enabled = false

    nonisolated private static let latestURL = URL(string: ProcessInfo.processInfo.environment["PLANETS_RELEASES_URL"]
        ?? "https://api.github.com/repos/levelorbit/Planets/releases/latest")!

    private static func installationObstacle() -> String? {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app", Lifecycle.canRelaunch else { return "it doesn't run from its bundle with its watcher" }
        guard signer(of: bundle) == "Planets Release" else { return "it isn't signed with the release certificate" }
        guard access(bundle.deletingLastPathComponent().path, W_OK) == 0 else { return "this account can't change \(bundle.deletingLastPathComponent().path)" }
        return nil
    }

    convenience init() {
        self.init(current: Version(Bundle.main.shortVersion), obstacle: Self.installationObstacle(), latest: Self.latest) {
            try await Self.install($0, replacing: Bundle.main.bundleURL)
        }
    }

    init(current: Version?, obstacle: String?, latest: @escaping (Version) async throws -> Update?, install: @escaping (Update) async throws -> Void) {
        self.current = current
        self.obstacle = obstacle
        self.latest = latest
        self.install = install
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        checkTimer?.invalidate()
        checkTimer = nil
        restTimer?.invalidate()
        restTimer = nil
        guard enabled else { return }
        if let obstacle {
            log.info("updates are off: \(obstacle, privacy: .public)")
            return
        }
        if case .ready = state { scheduleRestart() }
        else if state == .idle { scheduleCheck(after: 60) }
    }

    private func scheduleCheck(after seconds: TimeInterval) {
        guard enabled, obstacle == nil else { return }
        checkTimer?.invalidate()
        checkTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in _ = try? await self?.check() }
        }
        checkTimer?.tolerance = seconds / 10
    }

    func check(confirm: ((Version) -> Bool)? = nil) async throws -> Outcome? {
        guard state == .idle, confirm != nil || (enabled && obstacle == nil) else { return nil }
        guard let current else {
            throw Failure("Planets couldn’t read its version number.")
        }
        checkTimer?.invalidate()
        state = .checking
        do {
            guard let update = try await latest(current) else {
                state = .idle
                scheduleCheck(after: 24 * 60 * 60)
                return .current(current)
            }
            guard obstacle == nil else {
                state = .idle
                return .manualDownload(update.version)
            }
            guard confirm?(update.version) ?? enabled else {
                state = .idle
                scheduleCheck(after: 24 * 60 * 60)
                return nil
            }
            state = .installing(update.version)
            try await install(update)
            log.info("Planets \(update.version.description, privacy: .public) is in place")
            state = .ready(update.version)
            onReady?()
            if enabled { scheduleRestart() }
            return .ready(update.version)
        } catch {
            state = .idle
            log.error("update failed: \(error.localizedDescription, privacy: .public)")
            scheduleCheck(after: 60 * 60)
            throw error
        }
    }

    private func scheduleRestart() {
        restTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartIfAway() }
        }
    }

    private func restartIfAway() {
        let anyInput = CGEventType(rawValue: ~0)!
        let rested = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        guard rested >= 60, canRestart() else { return }
        restart()
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    nonisolated private static func latest(after current: Version) async throws -> Update? {
        var request = URLRequest(url: latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (json, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure("The release server didn’t respond as expected. Try again later.")
        }
        let release = try JSONDecoder().decode(Release.self, from: json)
        guard let version = Version(release.tag) else { throw Failure("Planets couldn’t read the latest version number.") }
        guard version > current else { return nil }
        guard let update = release.update(after: current) else {
            throw Failure("The download for Planets \(version) isn’t available yet. Try again later.")
        }
        return update
    }

    nonisolated private static func install(_ update: Update, replacing bundle: URL) async throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("planets-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let (download, _) = try await URLSession.shared.download(for: URLRequest(url: update.archive, timeoutInterval: 300))
        let archive = work.appendingPathComponent("Planets.zip")
        try FileManager.default.moveItem(at: download, to: archive)
        try run("/usr/bin/ditto", "-x", "-k", archive.path, work.path)
        let app = work.appendingPathComponent("Planets.app")
        try verify(app)
        let found = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        guard found.flatMap(Version.init) == update.version else {
            throw Failure("the download of Planets \(update.version) holds version \(found ?? "none")")
        }

        let folder = bundle.deletingLastPathComponent()
        let staged = folder.appendingPathComponent(".Planets.app.new")
        let previous = folder.appendingPathComponent(".Planets.app.old")
        try? FileManager.default.removeItem(at: staged)
        try? FileManager.default.removeItem(at: previous)
        try run("/usr/bin/ditto", app.path, staged.path)
        do {
            try FileManager.default.moveItem(at: bundle, to: previous)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        do {
            try FileManager.default.moveItem(at: staged, to: bundle)
        } catch {
            try? FileManager.default.moveItem(at: previous, to: bundle)
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        try? FileManager.default.removeItem(at: previous)
    }

    // SAFETY: Verifies nested code signature against the running binary's designated requirement before replacing the bundle.
    nonisolated private static func verify(_ app: URL) throws {
        var running: SecCode?
        var own: SecStaticCode?
        var requirement: SecRequirement?
        var download: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &own) == errSecSuccess, let own,
              SecCodeCopyDesignatedRequirement(own, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &download) == errSecSuccess, let download else {
            throw Failure("couldn't read the code signatures to compare")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidity(download, flags, requirement)
        guard status == errSecSuccess else {
            throw Failure("the download failed its signature check (\(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"))")
        }
    }

    nonisolated private static func signer(of url: URL) -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else { return nil }
        return SecCertificateCopySubjectSummary(leaf) as String?
    }

    nonisolated private static func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("\(tool) ended with status \(process.terminationStatus)") }
    }
}
