import Foundation
import PlanetsCore

@MainActor
final class ConfigStore {
    let url: URL
    private(set) var config: Config
    private(set) var warnings: [String] = []
    private(set) var error: String?
    var onChange: ((Config) -> Void)?

    private var source: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var watchedInode: ino_t = 0
    private(set) var review: ConfigReview?
    private var reloadScheduled = false

    init(url: URL = IPC.configURL) {
        self.url = url
        config = Config()
        load()
        watch()
        watchFile()
    }

    private func read() -> Result<String, ConfigError> {
        do {
            guard let text = String(data: try Data(contentsOf: url), encoding: .utf8) else {
                return .failure(ConfigError("\(url.lastPathComponent) isn't UTF-8 text"))
            }
            return .success(text)
        } catch {
            return .failure(ConfigError("Couldn't read \(url.path): \(error.localizedDescription)"))
        }
    }

    func load() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Config.defaultFileContents.write(to: url, atomically: true, encoding: .utf8)
        }
        let text: String
        switch read() {
        case .success(let read): text = read
        case .failure(let failure):
            error = failure.message
            review = nil
            warnings = []
            onChange?(config)
            return
        }
        guard review?.source.utf8.elementsEqual(text.utf8) != true else { return }
        let document = ConfigReview(text)
        review = document
        warnings = []
        do {
            let (parsed, warnings) = try document.result.get()
            self.warnings = warnings
            error = nil
            let changed = parsed != config
            config = parsed
            if changed { onChange?(parsed) }
        } catch {
            self.error = "\(error)"
            onChange?(config)
        }
    }

    @discardableResult
    func resolve(_ document: ConfigReview, selections: [Int: Int]) throws -> URL {
        let updated = try document.applying(selections)
        let target = url.resolvingSymlinksInPath()
        let fm = FileManager.default
        let directory = target.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".planets-\(UUID().uuidString)")
        let backup = target.lastPathComponent + "." + UUID().uuidString + ".bak"
        guard fm.createFile(atPath: temporary.path, contents: Data(updated.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw ConfigError("Couldn’t write a temporary file in \(directory.path).")
        }
        defer { try? fm.removeItem(at: temporary) }
        guard try Data(contentsOf: target).elementsEqual(document.source.utf8) else {
            load()
            throw ConfigError("The config changed while you were reviewing it. Reopen Settings to review the latest version.")
        }
        _ = try fm.replaceItemAt(target, withItemAt: temporary, backupItemName: backup, options: .withoutDeletingBackupItem)
        load()
        watchFile()
        return directory.appendingPathComponent(backup)
    }

    private func watch() {
        let directory = url.deletingLastPathComponent().path
        let fd = open(directory, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
    }

    private func watchFile() {
        var info = stat()
        guard stat(url.path, &info) == 0, fileSource == nil || info.st_ino != watchedInode else { return }
        fileSource?.cancel()
        fileSource = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        watchedInode = info.st_ino
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        fileSource = source
    }

    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            MainActor.assumeIsolated {
                self?.reloadScheduled = false
                self?.load()
                self?.watchFile()
            }
        }
    }
}
