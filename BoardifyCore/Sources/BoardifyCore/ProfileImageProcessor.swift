import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Compresses and downscales profile images for local and Apple profile storage.
public enum ProfileImageProcessor {
    public static let maxPixelDimension = 512
    public static let maxEncodedByteCount = 256 * 1024
    public static let jpegQuality: CGFloat = 0.8

    public enum Error: Swift.Error, Equatable, Sendable {
        case emptyInput
        case undecodableImage
        case unableToEncode
        case exceedsSizeLimit
    }

    /// Returns JPEG data fitting the profile-image budget, or throws.
    ///
    /// Decodes via ImageIO thumbnail creation so EXIF orientation is applied and
    /// full-resolution bitmaps are not materialized for oversized inputs.
    public static func preparedProfileImageData(from rawData: Data) throws -> Data {
        guard rawData.isEmpty == false else {
            throw Error.emptyInput
        }
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil),
              CGImageSourceGetCount(source) > 0
        else {
            throw Error.undecodableImage
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension,
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: false
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            thumbnailOptions as CFDictionary
        ) else {
            throw Error.undecodableImage
        }

        var quality = jpegQuality
        for _ in 0..<6 {
            guard let encoded = jpegData(from: image, quality: quality) else {
                throw Error.unableToEncode
            }
            if encoded.count <= maxEncodedByteCount {
                return encoded
            }
            quality -= 0.1
        }
        throw Error.exceedsSizeLimit
    }

    private static func jpegData(from image: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }
}
