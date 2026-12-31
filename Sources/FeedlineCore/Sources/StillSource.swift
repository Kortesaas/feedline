import AppKit
import CoreVideo
import Foundation
import ImageIO

/// A picture that doesn't move: one of the built-in test patterns or a picture from a file.
public final class StillSource: VideoSource {
    private static let work = DispatchQueue(label: "Feedline pictures", qos: .userInitiated)
    private let state = NSLock()
    private var isWanted = false, isLoading = false

    /// Draws or reads the picture if it isn't there yet. A file that was missing is tried again.
    public override func refresh() {
        let starts = state.withLock { () -> Bool in
            isWanted = true
            guard !isLoading else { return false }
            isLoading = true
            return true
        }
        guard starts else { return }
        Self.work.async { [weak self] in
            guard let self else { return }
            let frame = self.hasPicture ? nil : Self.load(self.kind)
            self.state.withLock {
                self.isLoading = false
                if self.isWanted, let frame { self.publish(frame) }
            }
        }
    }

    public override func stop() {
        state.withLock {
            isWanted = false
            publish(nil)
        }
    }

    static func load(_ kind: SourceKind) -> SourceFrame? {
        let image: CGImage? = switch kind {
        case .pattern(let pattern): pattern.image()
        case .picture(let file): Pictures.shared.image(file)
        default: nil
        }
        return image.flatMap(frame)
    }

    private static func frame(_ image: CGImage) -> SourceFrame? {
        // Large enough to fill a 1080p picture in both directions, never enlarged here.
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = min(1, max(1920 / width, 1080 / height), 8192 / max(width, height))
        let size = (width: max(1, Int((width * scale).rounded())), height: max(1, Int((height * scale).rounded())))
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_32BGRA, [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey: true,
        ] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: size.width, height: size.height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        context.setFillColor(.black)
        context.fill(all)
        context.interpolationQuality = .high
        context.draw(image, in: all)
        return GPU.frame(buffer, time: HostTime.now)
    }
}

/// The pictures the user has added. They are copied, so the original may be moved or unplugged.
public final class Pictures: @unchecked Sendable {
    public static let shared = Pictures(folder: URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "Feedline").appending(path: "Pictures"))

    public struct Failure: LocalizedError {
        public let errorDescription: String?
    }

    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// The file names, sorted.
    public func list() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public static func title(_ file: String) -> String { (file as NSString).deletingPathExtension }

    /// Copies a picture and returns the name of the copy. The same picture isn't kept twice.
    @discardableResult public func add(_ url: URL) throws -> String {
        let name = url.lastPathComponent
        guard Self.read(url) != nil else { throw Failure(errorDescription: "“\(name)” isn't a picture Feedline can read.") }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
        var file = name, number = 2
        while files.fileExists(atPath: folder.appending(path: file).path) {
            if files.contentsEqual(atPath: url.path, andPath: folder.appending(path: file).path) { return file }
            file = ending.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ending)"
            number += 1
        }
        try files.copyItem(at: url, to: folder.appending(path: file))
        return file
    }

    /// Moves the copy to the Trash.
    public func remove(_ file: String) throws {
        try FileManager.default.trashItem(at: folder.appending(path: file), resultingItemURL: nil)
    }

    func image(_ file: String) -> CGImage? { Self.read(folder.appending(path: file)) }

    /// Reads a picture the right way up, also when the camera was turned.
    private static func read(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), 8192),
        ] as CFDictionary)
    }
}
