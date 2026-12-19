import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ImageIO uses a top-left origin. Store the center as a fraction of the uncropped image.
struct PhotoCrop: Codable, Equatable {
    static let zoomRange: ClosedRange<CGFloat> = 1...4
    private(set) var zoom: CGFloat = 1
    private var center = CGPoint(x: 0.5, y: 0.5)

    private func frame(in size: CGSize) -> CGRect {
        let side = max(1, (min(size.width, size.height) / zoom).rounded())
        let x = min(size.width - side, max(0, center.x * size.width - side / 2))
        let y = min(size.height - side, max(0, center.y * size.height - side / 2))
        return CGRect(x: x, y: y, width: side, height: side)
    }

    func rect(in size: CGSize) -> CGRect {
        let window = frame(in: size)
        return CGRect(x: window.minX.rounded(), y: window.minY.rounded(), width: window.width, height: window.height)
    }

    mutating func setZoom(_ value: CGFloat, in size: CGSize) {
        zoom = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, value))
        let frame = frame(in: size)
        center = CGPoint(x: frame.midX / size.width, y: frame.midY / size.height)
    }

    /// The drag is in unflipped AppKit coordinates, measured in preview widths.
    mutating func move(by translation: CGSize, in size: CGSize) {
        let frame = frame(in: size)
        center = CGPoint(x: (frame.midX - translation.width * frame.width) / size.width,
                         y: (frame.midY + translation.height * frame.height) / size.height)
        setZoom(zoom, in: size)
    }
}

struct CubePhoto: Equatable {
    // Same two rows as the website's photo picker, from left to right.
    static let samples: [Face: CubePhoto] = {
        guard let url = Bundle.module.url(forResource: "photo-cube", withExtension: "jpg"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = thumbnail(source) else { return [:] }
        let side = sheet.width / 3
        guard side > 0, sheet.height == 2 * side else { return [:] }
        var photos: [Face: CubePhoto] = [:]
        let order: [Face] = [.front, .right, .back, .left, .top, .bottom]
        for (index, face) in order.enumerated() {
            let tile = CGRect(x: index % 3 * side, y: index / 3 * side, width: side, height: side)
            if let image = sheet.cropping(to: tile) {
                photos[face] = CubePhoto(image: image, sample: face)
            }
        }
        return photos
    }()

    let image: CGImage
    let sample: Face?
    fileprivate let data: Data?
    var crop = PhotoCrop()
    var size: CGSize { CGSize(width: image.width, height: image.height) }
    var cropped: CGImage? { image.cropping(to: crop.rect(in: size)) }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.image === rhs.image && lhs.crop == rhs.crop
    }

    private init(image: CGImage, sample: Face) {
        self.image = image
        self.sample = sample
        data = nil
    }

    enum ImportError: LocalizedError {
        case unreadable
        var errorDescription: String? { "CubeTerm couldn’t read this photo. Try a JPEG, HEIC, or PNG image." }
    }

    // Apply camera orientation and bound memory before decoding large phone photos.
    private static func thumbnail(_ source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    init(importing url: URL) throws {
        let bytes = NSMutableData()
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = Self.thumbnail(source),
              let output = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw ImportError.unreadable }
        // Encode only the oriented pixels. Never copy a source path, GPS or other EXIF fields.
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw ImportError.unreadable }
        try self.init(data: bytes as Data)
    }

    fileprivate init(data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = Self.thumbnail(source) else { throw ImportError.unreadable }
        self.image = image
        self.data = data
        sample = nil
    }
}

/// One atomic write commits all six crops. The settings draft never touches the user's originals.
struct PhotoStore {
    private struct Record: Codable {
        // Retain 0.6.0's required data key so older builds still load custom photos.
        // Empty data names a sample or, without a sample, explicit magenta Obsidian.
        let data: Data
        let sample: String?
        let crop: PhotoCrop
    }

    let url: URL
    init(url: URL = URL.applicationSupportDirectory.appending(path: "CubeTerm/Photos.plist")) {
        self.url = url
    }

    func load() -> [Face: CubePhoto] {
        guard let data = try? Data(contentsOf: url),
              let records = try? PropertyListDecoder().decode([String: Record].self, from: data)
        else { return CubePhoto.samples }
        var photos = CubePhoto.samples
        // Faces can share one decoded image while keeping independent crops.
        var decoded: [Data: CubePhoto] = [:]
        for face in Face.allCases {
            guard let record = records[face.rawValue] else { continue }
            var photo: CubePhoto
            let bytes = record.data
            if !bytes.isEmpty {
                guard let custom = decoded[bytes] ?? (try? CubePhoto(data: bytes)) else { continue }
                decoded[bytes] = custom
                photo = custom
            } else if let name = record.sample {
                guard let side = Face(rawValue: name), let sample = CubePhoto.samples[side] else { continue }
                photo = sample
            } else {
                photos[face] = nil
                continue
            }
            photo.crop = record.crop
            photo.crop.setZoom(record.crop.zoom, in: photo.size)
            photos[face] = photo
        }
        return photos
    }

    func save(_ photos: [Face: CubePhoto]) throws {
        var records: [String: Record] = [:]
        for face in Face.allCases where photos[face] != CubePhoto.samples[face] {
            let photo = photos[face]
            records[face.rawValue] = Record(data: photo?.data ?? Data(), sample: photo?.sample?.rawValue,
                                            crop: photo?.crop ?? PhotoCrop())
        }
        let data = try PropertyListEncoder().encode(records)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
    }
}
