import Foundation
import ImageIO
import Testing
@testable import Finlynq

struct AccountLogoTests {
    @Test func letterIsTheNameFirstCharacterUpperCased() {
        #expect(LogoImage.letter("chequing") == "C")
        #expect(LogoImage.letter("  savings") == "S")
        #expect(LogoImage.letter("éclair") == "É")
        #expect(LogoImage.letter("") == "?")
        #expect(LogoImage.letter("   ") == "?")
    }

    @Test func cacheKeyChangesWithTheVersion() {
        #expect(LogoImage.cacheKey(id: 4100, version: 1_763_827_200_000) == "4100-1763827200000")
        #expect(LogoImage.cacheKey(id: 4100, version: 1) != LogoImage.cacheKey(id: 4100, version: 2))
        #expect(LogoImage.cacheKey(id: 41, version: 1) != LogoImage.cacheKey(id: 4, version: 11))
    }

    @Test func dataURLStaysUnderTheServerLimits() throws {
        let small = Data(repeating: 1, count: 1000)
        let url = try #require(LogoImage.dataURL(small))
        #expect(url.hasPrefix("data:image/png;base64,"))
        #expect(LogoImage.bytes(dataURL: url) == small)
        // 200 KB of PNG is under 300,000 characters as base64; one byte more is refused by the byte limit.
        #expect(LogoImage.dataURL(Data(repeating: 1, count: LogoImage.maxBytes)).map { $0.count <= LogoImage.maxDataURL } == true)
        #expect(LogoImage.dataURL(Data(repeating: 1, count: LogoImage.maxBytes + 1)) == nil)
    }

    /// A large photo comes out as a square PNG of at most 128 pixels whose data URL the server accepts.
    @Test func normalizedImageIsASmallSquarePNG() throws {
        let png = try #require(LogoImage.normalized(Self.noisePNG(width: 1200, height: 600)))
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 128 && image.height == 128)
        #expect(LogoImage.dataURL(png) != nil)
        // Letterboxed: the 2:1 image fills the width, so the middle row is opaque and the frame takes its edge colour.
        if case .fill = try #require(LogoImage.decode(png)).frame {} else { Issue.record("expected a fill frame") }
    }

    @Test func frameFollowsThePixels() {
        let opaque: [UInt8] = Array(repeating: [10, 20, 30, 255], count: 4).flatMap { $0 }
        #expect(LogoImage.frame(rgba: opaque, width: 2, height: 2) == .bleed)
        let whiteMark: [UInt8] = [0, 0, 0, 0, 255, 255, 255, 255, 0, 0, 0, 0, 0, 0, 0, 0]
        #expect(LogoImage.frame(rgba: whiteMark, width: 2, height: 2) == .dark)
        let darkMark: [UInt8] = [0, 0, 0, 0, 20, 20, 20, 255, 0, 0, 0, 0, 0, 0, 0, 0]
        #expect(LogoImage.frame(rgba: darkMark, width: 2, height: 2) == .light)
    }

    /// A PNG of random opaque pixels, which compresses badly, so it is large.
    private static func noisePNG(width: Int, height: Int) -> Data {
        var bytes = (0..<(width * height * 4)).map { _ in UInt8.random(in: 0...255) }
        for index in stride(from: 3, to: bytes.count, by: 4) { bytes[index] = 255 }
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return out as Data
    }
}
