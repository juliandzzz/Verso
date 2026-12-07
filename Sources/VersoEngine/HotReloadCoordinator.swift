import Darwin
import Dispatch
import Foundation

public actor HotReloadCoordinator {
    private let debounce: Duration
    private let queue = DispatchQueue(label: "Verso.HotReload")
    private var watch: Watch?
    private var debounceTask: Task<Void, Never>?
    private var deliveryTask: Task<Void, Never>?

    public init(debounceMilliseconds: Int = 80) {
        debounce = .milliseconds(max(0, debounceMilliseconds))
    }

    isolated deinit {
        stopWatching()
    }

    public func startWatching(url: URL, onReloadReady: @escaping @Sendable @MainActor () -> Void) {
        stopWatching()
        guard url.isFileURL else { return }
        let watch = Watch(url: url, lastVersion: Self.version(at: url), onReloadReady: onReloadReady)
        self.watch = watch

        watch.directorySource = makeSource(at: url.deletingLastPathComponent(), watchID: watch.id)?.source
        observeEvent(watchID: watch.id)
    }

    public func stopWatching() {
        debounceTask?.cancel()
        debounceTask = nil
        deliveryTask?.cancel()
        deliveryTask = nil
        watch?.directorySource?.cancel()
        watch?.fileSource?.source.cancel()
        watch = nil
    }

    public static func isPDFComplete(at url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let fd = Darwin.open(url.path(percentEncoded: false), O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            let length = try handle.seekToEnd()
            guard length > 0 else { return false }
            let tailLength = min(4096, length)
            try handle.seek(toOffset: length - tailLength)
            guard let tail = try handle.read(upToCount: Int(tailLength)) else { return false }
            return tail.range(of: Data("%%EOF".utf8)) != nil
        } catch {
            return false
        }
    }

    private func observeEvent(watchID: UUID) {
        guard let watch, watch.id == watchID else { return }
        let currentVersion = Self.version(at: watch.url)
        refreshFileSource(watch, identity: currentVersion?.identity)
        guard currentVersion != watch.lastVersion else { return }

        debounceTask?.cancel()
        let debounce = self.debounce
        debounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: debounce)
                for retry in 0...8 {
                    guard !Task.isCancelled, let self else { return }
                    if await self.reloadIfReady(watchID: watchID) { return }
                    if retry < 8 { try await Task.sleep(for: .milliseconds(80)) }
                }
            } catch is CancellationError {
                return
            } catch {
                preconditionFailure("Unexpected clock error: \(error)")
            }
        }
    }

    private func reloadIfReady(watchID: UUID) -> Bool {
        guard !Task.isCancelled, let watch, watch.id == watchID else { return true }
        let candidate = Self.version(at: watch.url)
        refreshFileSource(watch, identity: candidate?.identity)
        guard let candidate else { return false }
        if candidate == watch.lastVersion { return true }
        guard candidate.size > 0, Self.isPDFComplete(at: watch.url),
              candidate == Self.version(at: watch.url)
        else { return false }

        watch.lastVersion = candidate
        let onReloadReady = watch.onReloadReady
        deliveryTask?.cancel()
        deliveryTask = Task { @MainActor in
            if !Task.isCancelled { onReloadReady() }
        }
        return true
    }

    private func refreshFileSource(_ watch: Watch, identity: Identity?) {
        guard watch.fileSource?.identity != identity else { return }
        watch.fileSource?.source.cancel()
        watch.fileSource = identity == nil ? nil : makeSource(at: watch.url, watchID: watch.id)
    }

    private func makeSource(at url: URL, watchID: UUID) -> FileSource? {
        let fd = Darwin.open(url.path(percentEncoded: false), O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0 else {
            close(fd)
            return nil
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .rename, .delete, .revoke, .link], queue: queue
        )
        let handleEvent: @Sendable () -> Void = { [weak self] in
            Task { await self?.observeEvent(watchID: watchID) }
        }
        source.setRegistrationHandler(handler: handleEvent)
        source.setEventHandler(handler: handleEvent)
        source.setCancelHandler { close(fd) }
        source.resume()
        return FileSource(identity: Identity(info), source: source)
    }

    private static func version(at url: URL) -> Version? {
        var info = stat()
        guard fstatat(AT_FDCWD, url.path(percentEncoded: false), &info, 0) == 0,
              info.st_mode & S_IFMT == S_IFREG
        else { return nil }
        return Version(
            identity: Identity(info),
            size: info.st_size,
            modifiedSeconds: info.st_mtimespec.tv_sec,
            modifiedNanoseconds: info.st_mtimespec.tv_nsec
        )
    }

    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private struct Version: Equatable {
        let identity: Identity
        let size: off_t
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
    }

    private struct FileSource {
        let identity: Identity
        let source: any DispatchSourceFileSystemObject
    }

    private final class Watch {
        let id = UUID()
        let url: URL
        let onReloadReady: @Sendable @MainActor () -> Void
        var lastVersion: Version?
        var directorySource: (any DispatchSourceFileSystemObject)?
        var fileSource: FileSource?

        init(url: URL, lastVersion: Version?, onReloadReady: @escaping @Sendable @MainActor () -> Void) {
            self.url = url
            self.lastVersion = lastVersion
            self.onReloadReady = onReloadReady
        }
    }
}
