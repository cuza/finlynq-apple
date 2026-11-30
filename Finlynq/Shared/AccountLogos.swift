import CoreGraphics
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Which accounts have a logo and the logo images, shared by every screen through `Session.logos`. The versions load
/// once per session; each logo is fetched once per version and kept in memory and in Caches as `<id>-<version>.png`,
/// so lists show logos at once on the next launch and never fetch one twice. Saving or removing a logo changes
/// `versions`, which redraws every tile.
@Observable
final class AccountLogos {
    /// Account id to logo version. An account without one shows its letter.
    private(set) var versions: [Int: Int] = [:]
    private var images: [String: LogoImage.Decoded] = [:]
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let folder: URL

    init(api: APIClient, folder: URL = URL.cachesDirectory.appending(path: "AccountLogos")) {
        self.api = api
        self.folder = folder
        restore()
    }

    func logo(for accountId: Int) -> LogoImage.Decoded? {
        versions[accountId].flatMap { images[LogoImage.cacheKey(id: accountId, version: $0)] }
    }

    /// Loads the versions, fetches the logos not cached yet and drops the files of old versions. A failed request
    /// keeps what is cached; an account whose logo can't be read shows its letter.
    func reload() async {
        guard let fetched = try? await api.logoVersions() else { return }
        let api = api
        let missing = fetched.filter { images[LogoImage.cacheKey(id: $0.key, version: $0.value)] == nil }
        let loaded = await withTaskGroup(of: (Int, Data?).self) { group in
            for id in missing.keys { group.addTask { (id, try? await api.logo(accountId: id)) } }
            var loaded: [Int: Data] = [:]
            for await (id, png) in group { loaded[id] = png }
            return loaded
        }
        for (id, png) in loaded { if let version = missing[id] { keep(png, id: id, version: version) } }
        versions = fetched
        prune()
    }

    /// Saves a logo made by `LogoImage.normalized`. `domain` is the website it was fetched from, nil for an upload.
    func save(_ png: Data, accountId: Int, domain: String? = nil) async throws {
        guard let url = LogoImage.dataURL(png) else { throw APIError.server(status: 400, message: "That image is too large.") }
        let version = try await api.saveLogo(accountId: accountId, image: url, domain: domain)
            ?? Int(Date().timeIntervalSince1970 * 1000)
        keep(png, id: accountId, version: version)
        versions[accountId] = version
        prune()
    }

    func remove(accountId: Int) async throws {
        try await api.removeLogo(accountId: accountId)
        versions[accountId] = nil
        prune()
    }

    /// Forgets every logo, on sign-out: a logo says which bank an account is at.
    func clear() {
        versions = [:]
        images = [:]
        try? FileManager.default.removeItem(at: folder)
    }

    private func keep(_ png: Data, id: Int, version: Int) {
        guard let decoded = LogoImage.decode(png) else { return }
        let key = LogoImage.cacheKey(id: id, version: version)
        images[key] = decoded
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? png.write(to: folder.appending(path: key + ".png"), options: .atomic)
    }

    /// Reads the cached files, so the first screen shows logos before the versions arrive.
    private func restore() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2, let png = try? Data(contentsOf: file), let decoded = LogoImage.decode(png) else { continue }
            images[LogoImage.cacheKey(id: parts[0], version: parts[1])] = decoded
            versions[parts[0]] = max(versions[parts[0]] ?? 0, parts[1])
        }
    }

    /// Drops images and files of versions no longer current.
    private func prune() {
        let current = Set(versions.map { LogoImage.cacheKey(id: $0.key, version: $0.value) })
        images = images.filter { current.contains($0.key) }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where !current.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}

/// Logo image work that needs no UI: the letter fallback, the cache key, turning any image into the small square PNG the
/// server stores, and how to frame a logo (the web's `chooseLogoTile`).
nonisolated enum LogoImage {
    /// The server's limits: the data URL's length, and the decoded PNG's size.
    static let maxDataURL = 300_000
    static let maxBytes = 200 * 1024

    /// A decoded logo and how to frame it.
    struct Decoded {
        let image: CGImage
        let frame: Frame
    }

    /// `bleed`: the image fills its square, drawn edge to edge. `fill`: an opaque rectangle letterboxed onto the square,
    /// on its own edge colour. `dark`: a light mark on transparency, on a dark tile. `light`: any other mark, on white.
    enum Frame: Equatable {
        case bleed, dark, light
        case fill(red: Double, green: Double, blue: Double)
    }

    /// The account name's first letter, upper-cased, or "?" for an empty name.
    static func letter(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "?"
    }

    static func cacheKey(id: Int, version: Int) -> String { "\(id)-\(version)" }

    /// `data:image/png;base64,...`, or nil when the PNG is over the server's limits.
    static func dataURL(_ png: Data) -> String? {
        guard png.count <= maxBytes else { return nil }
        let url = "data:image/png;base64," + png.base64EncodedString()
        return url.count <= maxDataURL ? url : nil
    }

    /// The bytes of a base64 data URL of any image type.
    static func bytes(dataURL: String) -> Data? {
        guard let comma = dataURL.firstIndex(of: ","), dataURL[..<comma].hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
    }

    /// Any image ImageIO reads (PNG, JPEG, HEIC, GIF, ICO, WebP) as a square PNG of at most 128 pixels, the image
    /// centred on transparency, as the web draws it. Smaller sides are tried if the PNG would be over the limits.
    static func normalized(_ data: Data) -> Data? {
        for side in [128, 96, 64] {
            if let png = png(data, side: side), dataURL(png) != nil { return png }
        }
        return nil
    }

    private static func png(_ data: Data, side: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let (width, height) = (Double(image.width), Double(image.height))
        // A tiny favicon is scaled up to 32 pixels, as the web does.
        let canvas = max(32, min(side, max(image.width, image.height)))
        let scale = min(Double(canvas) / width, Double(canvas) / height)
        guard let context = rgbaContext(width: canvas, height: canvas) else { return nil }
        context.interpolationQuality = .high
        let size = CGSize(width: width * scale, height: height * scale)
        context.draw(image, in: CGRect(origin: CGPoint(x: (Double(canvas) - size.width) / 2, y: (Double(canvas) - size.height) / 2),
                                       size: size))
        guard let square = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, square, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    static func decode(_ png: Data) -> Decoded? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return Decoded(image: image, frame: frame(image))
    }

    private static func rgbaContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func frame(_ image: CGImage) -> Frame {
        let (width, height) = (image.width, image.height)
        guard let context = rgbaContext(width: width, height: height) else { return .light }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pointer = context.data else { return .light }
        let pixels = Array(UnsafeBufferPointer(start: pointer.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
        return frame(rgba: pixels, width: width, height: height)
    }

    /// The web's `chooseLogoTile` on premultiplied RGBA rows, top row first.
    static func frame(rgba: [UInt8], width: Int, height: Int) -> Frame {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return .light }
        func alpha(_ x: Int, _ y: Int) -> Int { Int(rgba[(y * width + x) * 4 + 3]) }
        /// Channel 0 to 2 of a pixel from 0 to 1, without the alpha premultiplied in.
        func channel(_ x: Int, _ y: Int, _ index: Int) -> Double {
            let pixel = (y * width + x) * 4
            return Double(rgba[pixel + index]) / max(Double(rgba[pixel + 3]), 1)
        }
        func edge(_ x: Int, _ y: Int) -> Frame { .fill(red: channel(x, y, 0), green: channel(x, y, 1), blue: channel(x, y, 2)) }
        let (right, bottom, opaque) = (width - 1, height - 1, 250)
        if [alpha(0, 0), alpha(right, 0), alpha(0, bottom), alpha(right, bottom)].allSatisfy({ $0 >= opaque }) { return .bleed }
        // A letterboxed opaque rectangle: the middle row (wide image) or column (tall image) is opaque edge to edge.
        let (midX, midY) = (width / 2, height / 2)
        if alpha(0, midY) >= opaque && alpha(right, midY) >= opaque { return edge(0, midY) }
        if alpha(midX, 0) >= opaque && alpha(midX, bottom) >= opaque { return edge(midX, 0) }
        // A mark on transparency: how light is what's drawn?
        var (sum, count) = (0.0, 0)
        for y in 0..<height {
            for x in 0..<width where alpha(x, y) >= 128 {
                sum += 0.2126 * channel(x, y, 0) + 0.7152 * channel(x, y, 1) + 0.0722 * channel(x, y, 2)
                count += 1
            }
        }
        return count > 0 && sum / Double(count) > 0.8 ? .dark : .light
    }
}
