import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import BoardifyCore

@MainActor
struct LocalProfileUpdateTests {
    @Test("custom rename stores a trimmed name and clears the system-default flag")
    func customRename() throws {
        let harness = try LocalProfileHarness()
        defer { harness.cleanup() }

        let updated = try harness.session.repositories.updateActiveLocalProfile(
            displayName: "  Mein Workspace  ",
            imageData: nil
        )

        #expect(updated.name == .custom("Mein Workspace"))
        #expect(updated.imageData == nil)

        let reloaded = try harness.session.repositories.loadActiveLocalProfile()
        #expect(reloaded == updated)

        let stored = try harness.fetchStoredProfile()
        #expect(stored.displayName == "Mein Workspace")
        #expect(stored.usesSystemDefaultDisplayName == false)
        #expect(stored.imageData == nil)
    }

    @Test("empty or whitespace-only names are rejected")
    func emptyNameRejected() throws {
        let harness = try LocalProfileHarness()
        defer { harness.cleanup() }

        #expect(throws: LocalProfileUpdateError.emptyDisplayName) {
            _ = try harness.session.repositories.updateActiveLocalProfile(
                displayName: "   ",
                imageData: nil
            )
        }

        let profile = try harness.session.repositories.loadActiveLocalProfile()
        #expect(profile.name == .systemDefaultLocal)
    }

    @Test("system-default reset clears the stored name and keeps the image")
    func systemDefaultResetKeepsImage() throws {
        let harness = try LocalProfileHarness()
        defer { harness.cleanup() }
        let image = try makeTinyJPEG()

        _ = try harness.session.repositories.updateActiveLocalProfile(
            displayName: "Custom",
            imageData: image
        )
        let reset = try harness.session.repositories.resetActiveLocalProfileDisplayNameToSystemDefault()

        #expect(reset.name == .systemDefaultLocal)
        #expect(reset.imageData != nil)

        let stored = try harness.fetchStoredProfile()
        #expect(stored.displayName == "")
        #expect(stored.usesSystemDefaultDisplayName == true)
        #expect(stored.imageData != nil)
    }

    @Test("image-only update keeps the system-default display name")
    func imageOnlyKeepsSystemDefault() throws {
        let harness = try LocalProfileHarness()
        defer { harness.cleanup() }
        let image = try makeTinyJPEG()

        let updated = try harness.session.repositories
            .updateActiveLocalProfileImageKeepingSystemDefaultDisplayName(imageData: image)

        #expect(updated.name == .systemDefaultLocal)
        #expect(updated.imageData != nil)

        let cleared = try harness.session.repositories
            .updateActiveLocalProfileImageKeepingSystemDefaultDisplayName(imageData: nil)
        #expect(cleared.name == .systemDefaultLocal)
        #expect(cleared.imageData == nil)

        let stored = try harness.fetchStoredProfile()
        #expect(stored.displayName == "")
        #expect(stored.usesSystemDefaultDisplayName == true)
        #expect(stored.imageData == nil)
    }

    @Test("image-only system-default update rejects a custom-named profile")
    func imageOnlyRejectsCustomName() throws {
        let harness = try LocalProfileHarness()
        defer { harness.cleanup() }

        _ = try harness.session.repositories.updateActiveLocalProfile(
            displayName: "Custom",
            imageData: nil
        )

        #expect(throws: LocalProfileUpdateError.emptyDisplayName) {
            _ = try harness.session.repositories
                .updateActiveLocalProfileImageKeepingSystemDefaultDisplayName(imageData: nil)
        }
    }

    @Test("setting and clearing a profile image round-trips through the repository")
    func imageSetAndClear() throws {
        let harness = try LocalProfileHarness()
        defer { harness.cleanup() }
        let image = try makeTinyJPEG()

        let withImage = try harness.session.repositories.updateActiveLocalProfile(
            displayName: "Mit Bild",
            imageData: image
        )
        #expect(withImage.imageData != nil)
        #expect(withImage.imageData!.count <= ProfileImageProcessor.maxEncodedByteCount)

        let cleared = try harness.session.repositories.updateActiveLocalProfile(
            displayName: "Ohne Bild",
            imageData: nil
        )
        #expect(cleared.imageData == nil)
        #expect(try harness.fetchStoredProfile().imageData == nil)
    }

    @Test("oversized raw images are processed before save")
    func processorAppliedForOversizedRaw() throws {
        let harness = try LocalProfileHarness()
        defer { harness.cleanup() }
        let oversized = try makeSolidJPEG(dimension: 1200)

        let updated = try harness.session.repositories.updateActiveLocalProfile(
            displayName: "Groß",
            imageData: oversized
        )

        #expect(updated.imageData != nil)
        #expect(updated.imageData!.count <= ProfileImageProcessor.maxEncodedByteCount)
        #expect(updated.imageData!.count < oversized.count)
    }
}

@MainActor
private struct LocalProfileHarness {
    let directory: URL
    let session: ProfileSession

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyLocalProfileUpdate-\(UUID().uuidString)", isDirectory: true)
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )
        session = try ProfileSession(factory: factory)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }

    func fetchStoredProfile() throws -> Profile {
        let container = try WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        ).makePersistentContainer(kind: .local)
        let context = ModelContext(container)
        return try #require(context.fetch(FetchDescriptor<Profile>()).first)
    }
}

private func makeTinyJPEG() throws -> Data {
    try makeSolidJPEG(dimension: 32)
}

private func makeSolidJPEG(dimension: Int) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: dimension,
        height: dimension,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: dimension, height: dimension))
    guard let image = context.makeImage() else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data,
        UTType.jpeg.identifier as CFString,
        1,
        nil
    ) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    return data as Data
}
