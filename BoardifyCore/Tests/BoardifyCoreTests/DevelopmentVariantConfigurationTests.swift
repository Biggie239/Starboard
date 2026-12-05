import Foundation
import Testing
@testable import BoardifyCore

/// Guards the project side of the development variant (M9, decision E9): Debug builds get their
/// own bundle identifiers, app group and name; Release keeps the identifiers of the App Store app.
struct DevelopmentVariantConfigurationTests {
    private let projectRootURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static let targets: [(name: String, release: String, debug: String)] = [
        ("Boardify-iOS", "com.buildingvibes.boardify", "com.buildingvibes.boardify.dev"),
        ("Boardify-macOS", "com.buildingvibes.boardify", "com.buildingvibes.boardify.dev"),
        ("Boardify-iOS-Widget", "com.buildingvibes.boardify.widget", "com.buildingvibes.boardify.dev.widget"),
        ("Boardify-macOS-Widget", "com.buildingvibes.boardify.widget", "com.buildingvibes.boardify.dev.widget"),
    ]

    @Test("Release keeps the App Store bundle identifiers, Debug uses the development ones",
          arguments: Self.targets.map(\.name))
    func bundleIdentifiers(targetName: String) throws {
        let expected = try #require(Self.targets.first { $0.name == targetName })
        let settings = try buildSettings(ofTarget: targetName)
        #expect(settings.value("PRODUCT_BUNDLE_IDENTIFIER", config: "Release") == expected.release)
        #expect(settings.value("PRODUCT_BUNDLE_IDENTIFIER", config: "Debug") == expected.debug)
        #expect(BuildIdentity.resolve(bundleIdentifier: expected.debug) == .development)
        #expect(BuildIdentity.resolve(bundleIdentifier: expected.release) == .store)
    }

    @Test("Debug entitlements use the development app group, Release the store one",
          arguments: Self.targets.map(\.name))
    func appGroups(targetName: String) throws {
        let settings = try buildSettings(ofTarget: targetName)
        let release = try appGroups(inEntitlementsAt: try #require(
            settings.value("CODE_SIGN_ENTITLEMENTS", config: "Release")
        ))
        let debug = try appGroups(inEntitlementsAt: try #require(
            settings.value("CODE_SIGN_ENTITLEMENTS", config: "Debug")
        ))
        #expect(release == [BuildIdentity.store.appGroupIdentifier])
        #expect(debug == [BuildIdentity.development.appGroupIdentifier])
    }

    @Test("the development apps show their own name", arguments: ["Boardify-iOS", "Boardify-macOS"])
    func displayName(targetName: String) throws {
        let settings = try buildSettings(ofTarget: targetName)
        #expect(settings.value("INFOPLIST_KEY_CFBundleDisplayName", config: "Debug") == "Starboard Dev")
        #expect(settings.value("INFOPLIST_KEY_CFBundleDisplayName", config: "Release") == nil)
    }

    @Test("only Release claims the public starboard URL scheme", arguments: ["Boardify-iOS", "Boardify-macOS"])
    func publicScheme(targetName: String) throws {
        let settings = try buildSettings(ofTarget: targetName)
        #expect(settings.value("BOARDIFY_PUBLIC_URL_SCHEME", config: "Release") == BoardifyLink.publicScheme)
        #expect(BuildIdentity.store.publicURLScheme == BoardifyLink.publicScheme)
        #expect(
            settings.value("BOARDIFY_PUBLIC_URL_SCHEME", config: "Debug") == BuildIdentity.development.publicURLScheme
        )
        #expect(BuildIdentity.development.publicURLScheme != BoardifyLink.publicScheme)
    }

    // MARK: - Reading the project

    private struct TargetSettings {
        let raw: [String: Any]

        /// The value for `config`. A key that differs per configuration must not also carry a
        /// plain value: in the `.xcproj` format the plain value wins over `KEY[config=…]`.
        func value(_ key: String, config: String) -> String? {
            let conditional = raw.keys.contains { $0.hasPrefix(key + "[config=") }
            if conditional {
                #expect(raw[key] == nil, "\(key) has a plain value next to per-configuration values")
                return raw["\(key)[config=\(config)]"] as? String
            }
            return raw[key] as? String
        }
    }

    private func buildSettings(ofTarget targetName: String) throws -> TargetSettings {
        let project = try XcodeProjectFile(projectRootURL: projectRootURL)
        let target = try #require(project.targets.first { $0["name"] as? String == targetName }, "\(targetName)")
        return TargetSettings(raw: target["build-settings"] as? [String: Any] ?? [:])
    }

    private func appGroups(inEntitlementsAt path: String) throws -> [String] {
        let url = projectRootURL.appendingPathComponent("Apps").appendingPathComponent(path)
        let data = try Data(contentsOf: url)
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        return plist["com.apple.security.application-groups"] as? [String] ?? []
    }
}
