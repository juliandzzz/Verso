import CoreGraphics
import Foundation
import PDFKit
import Synchronization

/// Display-only acceleration for PDFs whose vector figures are replayed for every PDFKit tile.
public final class ReaderPDFDocument: PDFDocument {
    private final class Cache: Sendable {
        let pages = Mutex<[Int: VectorPageRaster]>([:])
    }
    private let cache = Cache()
    private(set) var preparation: Task<Void, Never>?

    public override var pageClass: AnyClass { ReaderPDFPage.self }

    public override init?(data: Data) {
        super.init(data: data)
        guard data.count >= VectorPageRaster.minimumStreamBytes, !isLocked else { return }
        preparation = Task.detached(priority: .userInitiated) { [cache] in
            let pages = VectorPageRaster.candidates(in: data)
            guard !Task.isCancelled else { return }
            cache.pages.withLock { $0 = Dictionary(uniqueKeysWithValues: pages.map { ($0.number, $0) }) }
            for page in pages {
                guard !Task.isCancelled else { return }
                _ = page.image()
            }
        }
    }

    deinit { preparation?.cancel() }

    func drawCachedPage(_ page: PDFPage, in context: CGContext) -> Bool {
        guard let number = page.pageRef?.pageNumber,
              let raster = cache.pages.withLock({ $0[number] }),
              page.rotation == 0, page.bounds(for: .cropBox) == raster.bounds else { return false }
        let transform = context.ctm
        guard max(hypot(transform.a, transform.b), hypot(transform.c, transform.d)) <= VectorPageRaster.scale,
              let image = raster.image() else { return false }

        context.saveGState()
        defer { context.restoreGState() }
        page.transform(context, for: .cropBox)
        context.clip(to: raster.bounds)
        context.draw(image, in: raster.bounds)
        if page.displaysAnnotations {
            for annotation in page.annotations where annotation.shouldDisplay {
                annotation.draw(with: .cropBox, in: context)
            }
        }
        return true
    }
}

private final class ReaderPDFPage: PDFPage {
    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        if box == .cropBox, let reader = document as? ReaderPDFDocument,
           reader.drawCachedPage(self, in: context) { return }
        super.draw(with: box, to: context)
    }
}

private final class VectorPageRaster: Sendable {
    // A Letter page at 4 pixels/point costs ~30 MiB. Keep at most three such pages per document.
    static let minimumStreamBytes = 1 << 20
    static let scale: CGFloat = 4
    let number: Int
    let bounds: CGRect
    private let source: Data
    private let bitmap = Mutex<CGImage?>(nil)

    private init(number: Int, bounds: CGRect, source: Data) {
        self.number = number
        self.bounds = bounds
        self.source = source
    }

    static func candidates(in data: Data) -> [VectorPageRaster] {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
              !doc.isEncrypted, doc.numberOfPages > 0 else { return [] }
        var ranked: [(bytes: Int, page: VectorPageRaster)] = []
        for number in 1...doc.numberOfPages {
            guard !Task.isCancelled else { return [] }
            guard let page = doc.page(at: number), page.rotationAngle == 0, let dict = page.dictionary else { continue }
            let bounds = page.getBoxRect(.cropBox)
            guard !bounds.isEmpty, bounds.width * scale <= 4096, bounds.height * scale <= 4096,
                  ceil(bounds.width * scale) * ceil(bounds.height * scale) <= 8_388_608 else { continue }
            let bytes = vectorBytes(in: dict)
            if bytes >= minimumStreamBytes {
                ranked.append((bytes, VectorPageRaster(number: number, bounds: bounds, source: data)))
            }
        }
        return ranked.sorted { $0.bytes > $1.bytes }.prefix(3).map { $0.page }
    }

    private static func vectorBytes(in page: CGPDFDictionaryRef) -> Int {
        var stream: CGPDFStreamRef?
        var streams: CGPDFArrayRef?
        var bytes = 0
        if CGPDFDictionaryGetStream(page, "Contents", &stream) {
            bytes = length(stream)
        } else if CGPDFDictionaryGetArray(page, "Contents", &streams), let streams {
            for index in 0..<CGPDFArrayGetCount(streams) where CGPDFArrayGetStream(streams, index, &stream) {
                bytes += length(stream)
            }
        }
        var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(page, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return bytes }
        CGPDFDictionaryApplyBlock(objects, { _, object, _ in
            var subtype: UnsafePointer<CChar>?
            if CGPDFObjectGetValue(object, .stream, &stream), let stream, let dictionary = CGPDFStreamGetDictionary(stream),
               CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype, String(cString: subtype) == "Form" {
                bytes += length(stream)
            }
            return true
        }, nil)
        return bytes
    }

    private static func length(_ stream: CGPDFStreamRef?) -> Int {
        var size: CGPDFInteger = 0
        guard let stream, let dictionary = CGPDFStreamGetDictionary(stream),
              CGPDFDictionaryGetInteger(dictionary, "Length", &size) else { return 0 }
        return Int(UInt32(clamping: size))
    }

    func image() -> CGImage? {
        // Each page has its own lock and CGPDFDocument. Concurrent cold tiles share a single draw.
        if Thread.isMainThread { return bitmap.withLockIfAvailable { $0 } ?? nil }
        return bitmap.withLock { image in
            if let image { return image }
            guard let provider = CGDataProvider(data: source as CFData),
                  let document = CGPDFDocument(provider), let page = document.page(at: number) else { return nil }
            let width = Int(ceil(bounds.width * Self.scale))
            let height = Int(ceil(bounds.height * Self.scale))
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            let target = CGRect(x: 0, y: 0, width: width, height: height)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(target)
            ctx.scaleBy(x: target.width / bounds.width, y: target.height / bounds.height)
            ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
            ctx.drawPDFPage(page)
            image = ctx.makeImage()
            return image
        }
    }
}
