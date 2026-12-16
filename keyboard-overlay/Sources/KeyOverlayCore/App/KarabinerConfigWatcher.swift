import Darwin
import Foundation

/// Watches the Karabiner config directory using `DispatchSourceFileSystemObject`.
/// Watching the directory catches both in-place writes and atomic file replacement.
/// The config file itself is only ever opened read-only by `AppModel`.
@MainActor
public final class KarabinerConfigWatcher {
    public static var defaultConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/karabiner/karabiner.json")
    }

    public let fileURL: URL
    private let onChange: @MainActor () -> Void
    private var directoryFD: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var debounceTask: Task<Void, Never>?
    public private(set) var isWatching = false

    public init(fileURL: URL = KarabinerConfigWatcher.defaultConfigURL, onChange: @escaping @MainActor () -> Void) {
        self.fileURL = fileURL
        self.onChange = onChange
    }

    public func start() {
        guard !isWatching else { return }
        let directory = fileURL.deletingLastPathComponent()
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else {
            isWatching = false
            return
        }
        directoryFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib, .link],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedReload()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        self.source = source
        source.resume()
        isWatching = true
    }

    public func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        source?.cancel()
        source = nil
        directoryFD = -1
        isWatching = false
    }

    private func scheduleDebouncedReload() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self else { return }
            self.debounceTask = nil
            self.onChange()
        }
    }
}
