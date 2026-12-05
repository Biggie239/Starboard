import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import BoardifyCore

struct ProfileImageProcessorTests {
    @Test("empty input is rejected")
    func emptyInputRejected() {
        #expect(throws: ProfileImageProcessor.Error.emptyInput) {
            _ = try ProfileImageProcessor.preparedProfileImageData(from: Data())
        }
    }

    @Test("undecodable bytes are rejected")
    func undecodableRejected() {
        #expect(throws: ProfileImageProcessor.Error.undecodableImage) {
            _ = try ProfileImageProcessor.preparedProfileImageData(from: Data([0x00, 0x01, 0x02]))
        }
    }

    @Test("a large image is downscaled under the encoded byte budget")
    func largeImageFitsBudget() throws {
        let raw = try makeNoisyTestJPEG(width: 2048, height: 1536)
        let prepared = try ProfileImageProcessor.preparedProfileImageData(from: raw)
        #expect(prepared.count <= ProfileImageProcessor.maxEncodedByteCount)
        #expect(prepared.isEmpty == false)

        guard let source = CGImageSourceCreateWithData(prepared as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            Issue.record("prepared image should decode")
            return
        }
        #expect(max(image.width, image.height) <= ProfileImageProcessor.maxPixelDimension)
    }

    @Test("a small image remains decodable after preparation")
    func smallImageRemainsDecodable() throws {
        let raw = try makeTestJPEG(width: 64, height: 48, quality: 0.9)
        let prepared = try ProfileImageProcessor.preparedProfileImageData(from: raw)
        #expect(prepared.count <= ProfileImageProcessor.maxEncodedByteCount)
        guard let source = CGImageSourceCreateWithData(prepared as CFData, nil) else {
            Issue.record("prepared image should create a source")
            return
        }
        #expect(CGImageSourceGetCount(source) > 0)
    }

    @Test("EXIF orientation is applied so portrait camera photos stay upright")
    func exifOrientationIsApplied() throws {
        // Stored pixels are landscape; orientation 6 means display as portrait.
        let raw = try makeOrientedTestJPEG(width: 200, height: 100, orientation: 6)
        let prepared = try ProfileImageProcessor.preparedProfileImageData(from: raw)

        guard let source = CGImageSourceCreateWithData(prepared as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            Issue.record("prepared image should decode")
            return
        }
        #expect(image.height > image.width)
        #expect(max(image.width, image.height) <= ProfileImageProcessor.maxPixelDimension)
    }

    @Test("a very large source is capped without requiring a matching full-size bitmap output")
    func veryLargeSourceIsCapped() throws {
        let raw = try makeNoisyTestJPEG(width: 4096, height: 4096)
        let prepared = try ProfileImageProcessor.preparedProfileImageData(from: raw)
        #expect(prepared.count <= ProfileImageProcessor.maxEncodedByteCount)

        guard let source = CGImageSourceCreateWithData(prepared as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            Issue.record("prepared image should decode")
            return
        }
        #expect(max(image.width, image.height) <= ProfileImageProcessor.maxPixelDimension)
    }
}

private func makeTestJPEG(width: Int, height: Int, quality: CGFloat) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    return try encodeJPEG(image, quality: quality, orientation: nil)
}

private func makeOrientedTestJPEG(width: Int, height: Int, orientation: Int) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    context.setFillColor(red: 0.1, green: 0.8, blue: 0.3, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    // Distinct top-left marker so orientation mistakes are visible in dimensions alone.
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: height - 20, width: 20, height: 20))
    guard let image = context.makeImage() else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    return try encodeJPEG(image, quality: 0.9, orientation: orientation)
}

private func makeNoisyTestJPEG(width: Int, height: Int) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    for y in stride(from: 0, to: height, by: 4) {
        for x in stride(from: 0, to: width, by: 4) {
            let r = CGFloat((x * 17 + y * 13) % 255) / 255
            let g = CGFloat((x * 7 + y * 29) % 255) / 255
            let b = CGFloat((x * 31 + y * 3) % 255) / 255
            context.setFillColor(red: r, green: g, blue: b, alpha: 1)
            context.fill(CGRect(x: x, y: y, width: 4, height: 4))
        }
    }
    guard let image = context.makeImage() else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    return try encodeJPEG(image, quality: 0.95, orientation: nil)
}

private func encodeJPEG(_ image: CGImage, quality: CGFloat, orientation: Int?) throws -> Data {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data,
        UTType.jpeg.identifier as CFString,
        1,
        nil
    ) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    var properties: [CFString: Any] = [
        kCGImageDestinationLossyCompressionQuality: quality
    ]
    if let orientation {
        properties[kCGImagePropertyOrientation] = orientation
    }
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    return data as Data
}
