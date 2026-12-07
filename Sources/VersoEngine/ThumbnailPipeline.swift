import CoreGraphics
import Foundation

public actor ThumbnailPipeline {
    private let maxMemoryBytes: Int
    private let diskCache: DocumentDiskCache?
    private let workerLimit = 2
    private var pdfURL: URL?
    private var fingerprint: DocumentFingerprint?
    private var generation = UUID()
    private var idleWorkers: [RenderWorker] = []
    private var idleEvictTask: Task<Void, Never>?
    private var cache = ImageCache()
    private var requests: [Key: Request] = [:]
    private var pending: [Key] = []
    private var running = 0
    private var isPaused = false

    public init(maxMemoryBytes: Int = 12 * 1024 * 1024, diskCache: DocumentDiskCache? = .shared) {
        self.maxMemoryBytes = max(0, maxMemoryBytes)
        self.diskCache = diskCache
    }

    isolated deinit {
        idleEvictTask?.cancel()
        for request in requests.values { request.cancel() }
    }

    public func configure(pdfURL: URL) {
        self.pdfURL = pdfURL.isFileURL ? pdfURL.standardizedFileURL : nil
        invalidateAll()
    }

    public func invalidateAll() {
        generation = UUID()
        idleWorkers.removeAll()
        idleEvictTask?.cancel()
        idleEvictTask = nil
        fingerprint = pdfURL.flatMap { DocumentDiskCache.fingerprint(for: $0) }
        cache = ImageCache()
        pending.removeAll()
        for request in requests.values { request.cancel() }
        requests.removeAll()
    }

    public func invalidate(pageIndex: Int) {
        cache.remove(pageIndex: pageIndex)
        cancel(pageIndex: pageIndex)
    }

    public func trimMemoryCache() {
        cache = ImageCache()
        idleWorkers.removeAll()
        idleEvictTask?.cancel()
        idleEvictTask = nil
    }

    public func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if !paused { schedule() }
    }

    public func thumbnail(pageIndex: Int, targetSize: CGSize, scale: CGFloat) async -> CGImage? {
        guard pdfURL != nil, !Task.isCancelled,
              let key = Key(pageIndex: pageIndex, targetSize: targetSize, scale: scale)
        else { return nil }
        if let image = cache.image(for: key) { return image }

        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(returning: nil) }
                request(for: key).waiters[waiterID] = continuation
                schedule()
            }
        } onCancel: {
            Task { await self.cancelWaiter(waiterID, for: key) }
        }
    }

    public func prefetch(pageIndices: [Int], targetSize: CGSize, scale: CGFloat) {
        guard pdfURL != nil else { return }
        for pageIndex in pageIndices {
            guard let key = Key(pageIndex: pageIndex, targetSize: targetSize, scale: scale),
                  cache.image(for: key) == nil
            else { continue }
            request(for: key).prefetched = true
        }
        schedule()
    }

    public func cancel(pageIndex: Int) {
        pending.removeAll { $0.pageIndex == pageIndex }
        for key in requests.keys.filter({ $0.pageIndex == pageIndex }) {
            requests.removeValue(forKey: key)?.cancel()
        }
        schedule()
    }

    private func request(for key: Key) -> Request {
        if let existing = requests[key] { return existing }
        let request = Request()
        requests[key] = request
        pending.append(key)
        return request
    }

    private func cancelWaiter(_ id: UUID, for key: Key) {
        guard let request = requests[key], let continuation = request.waiters.removeValue(forKey: id) else { return }
        continuation.resume(returning: nil)
        if request.waiters.isEmpty && !request.prefetched {
            pending.removeAll { $0 == key }
            requests.removeValue(forKey: key)?.cancel()
        }
        schedule()
    }

    private func schedule() {
            scheduleIdleWorkerEviction()
        guard !isPaused, let pdfURL else { return }
        while running < workerLimit && !pending.isEmpty {
            idleEvictTask?.cancel()
            idleEvictTask = nil
            let nextIndex = pending.firstIndex { !requests[$0]!.waiters.isEmpty } ?? pending.startIndex
            let key = pending.remove(at: nextIndex)
            let request = requests[key]!
            let id = request.id
            let priority: TaskPriority = request.waiters.isEmpty ? .utility : .userInitiated
            let worker = idleWorkers.popLast() ?? RenderWorker(pdfURL: pdfURL, fingerprint: fingerprint)
            running += 1
            request.task = Task.detached(priority: priority) { [weak self, diskCache, fingerprint, generation] in
                var cached: CGImage?
                if !Task.isCancelled, let diskCache, let fingerprint, await ReadingSettings.shared.diskCacheEnabled {
                    cached = await diskCache.loadThumbnail(
                        for: fingerprint, pageIndex: key.pageIndex, pixelWidth: key.width, pixelHeight: key.height
                    )
                }
                let image: CGImage?
                if let cached {
                    image = cached
                } else {
                    image = await worker.rasterize(key)
                }
                await self?.complete(image, for: key, id: id, worker: worker, generation: generation, cacheHit: cached != nil)
            }
        }
    }

    private func complete(
        _ image: CGImage?, for key: Key, id: UUID, worker: RenderWorker, generation: UUID, cacheHit: Bool
    ) async {
        defer {
            running -= 1
            if self.generation == generation { idleWorkers.append(worker) }
            schedule()
        }
        guard let request = requests[key], request.id == id else { return }
        requests.removeValue(forKey: key)
        if let image { cache.insert(image, for: key, budget: maxMemoryBytes) }
        for continuation in request.waiters.values { continuation.resume(returning: image) }

        // Deliver first, but bound the images retained by pending disk writes to the worker count.
        guard !cacheHit, let image, let diskCache, let fingerprint, let pdfURL,
              await ReadingSettings.shared.diskCacheEnabled, self.generation == generation,
              DocumentDiskCache.fingerprint(for: pdfURL) == fingerprint
        else { return }
        await diskCache.saveThumbnail(
            image, for: fingerprint, pageIndex: key.pageIndex, pixelWidth: key.width, pixelHeight: key.height
        )
    }


    private func scheduleIdleWorkerEviction() {
        guard running == 0 && pending.isEmpty && !idleWorkers.isEmpty && idleEvictTask == nil else { return }
        let expected = generation
        idleEvictTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            await self?.evictIdleWorkers(for: expected)
        }
    }

    private func evictIdleWorkers(for expected: UUID) {
        idleEvictTask = nil
        guard generation == expected, running == 0, pending.isEmpty else { return }
        idleWorkers.removeAll()
    }
    private actor RenderWorker {
        private let pdfURL: URL
        private let fingerprint: DocumentFingerprint?
        private var document: CGPDFDocument?

        init(pdfURL: URL, fingerprint: DocumentFingerprint?) {
            self.pdfURL = pdfURL
            self.fingerprint = fingerprint
        }

        func rasterize(_ key: Key) -> CGImage? {
            autoreleasepool {
                guard !Task.isCancelled else { return nil }
                // A just-replaced file must not be opened under a fingerprint of its predecessor.
                if document == nil {
                    guard let opened = CGPDFDocument(pdfURL as CFURL),
                          fingerprint == nil || DocumentDiskCache.fingerprint(for: pdfURL) == fingerprint
                    else { return nil }
                    document = opened
                }
                guard let page = document?.page(at: key.pageIndex + 1),
                      !Task.isCancelled,
                      let context = CGContext(
                        data: nil, width: key.width, height: key.height,
                        bitsPerComponent: 8, bytesPerRow: key.width * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                      )
                else { return nil }

                let bounds = CGRect(x: 0, y: 0, width: key.width, height: key.height)
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(bounds)
                context.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
                context.drawPDFPage(page)
                return Task.isCancelled ? nil : context.makeImage()
            }
        }
    }

    private struct Key: Hashable, Sendable {
        let pageIndex: Int
        let width: Int
        let height: Int

        init?(pageIndex: Int, targetSize: CGSize, scale: CGFloat) {
            // Keep each transient RGBA bitmap at or below 64 MiB, even with no cache.
            let pixelLimit = 16 * 1024 * 1024
            guard pageIndex >= 0, pageIndex < Int.max, scale > 0,
                  let width = Int(exactly: (targetSize.width * scale).rounded(.up)), width > 0,
                  let height = Int(exactly: (targetSize.height * scale).rounded(.up)), height > 0,
                  width <= pixelLimit / height
            else { return nil }
            self.pageIndex = pageIndex
            self.width = width
            self.height = height
        }
    }

    private final class Request {
        let id = UUID()
        var prefetched = false
        var waiters: [UUID: CheckedContinuation<CGImage?, Never>] = [:]
        var task: Task<Void, Never>?

        func cancel() {
            task?.cancel()
            for continuation in waiters.values { continuation.resume(returning: nil) }
        }
    }

    private struct ImageCache {
        private var entries: [Key: Entry] = [:]
        private var newest: Entry?
        private var oldest: Entry?
        private var bytesUsed = 0

        mutating func image(for key: Key) -> CGImage? {
            guard let entry = entries[key] else { return nil }
            unlink(entry)
            prepend(entry)
            return entry.image
        }

        mutating func insert(_ image: CGImage, for key: Key, budget: Int) {
            let cost = image.bytesPerRow * image.height
            guard cost <= budget else { return }
            if let old = entries[key] { remove(old) }
            while bytesUsed > budget - cost { remove(oldest!) }
            let entry = Entry(key: key, image: image, cost: cost)
            entries[key] = entry
            bytesUsed += cost
            prepend(entry)
        }

        mutating func remove(pageIndex: Int) {
            for entry in entries.values.filter({ $0.key.pageIndex == pageIndex }) { remove(entry) }
        }

        private mutating func remove(_ entry: Entry) {
            unlink(entry)
            entries.removeValue(forKey: entry.key)
            bytesUsed -= entry.cost
        }

        private mutating func unlink(_ entry: Entry) {
            if let previous = entry.previous { previous.next = entry.next } else { newest = entry.next }
            if let next = entry.next { next.previous = entry.previous } else { oldest = entry.previous }
            entry.previous = nil
            entry.next = nil
        }

        private mutating func prepend(_ entry: Entry) {
            entry.next = newest
            newest?.previous = entry
            newest = entry
            if oldest == nil { oldest = entry }
        }

        private final class Entry {
            let key: Key
            let image: CGImage
            let cost: Int
            weak var previous: Entry?
            weak var next: Entry?

            init(key: Key, image: CGImage, cost: Int) {
                self.key = key
                self.image = image
                self.cost = cost
            }
        }
    }
}
