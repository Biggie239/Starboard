import BoardifyCore
import Foundation
import Testing

/// `starboard://` links only open the app from outside (Safari, an App Store event,
/// `open starboard://today`) when the app declares the scheme. The widgets only open
/// their own app, so they claim no scheme themselves.
struct URLSchemeRegistrationTests {
    private let projectRootURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    /// The scheme comes from `BOARDIFY_PUBLIC_URL_SCHEME`: `starboard` in Release, a separate one
    /// for the development variant in Debug (`DevelopmentVariantConfigurationTests`).
    @Test("both apps declare the public URL scheme", arguments: ["Boardify-iOS", "Boardify-macOS"])
    func appDeclaresScheme(targetName: String) throws {
        let plist = try infoPlist(ofTarget: targetName)
        #expect(
            declaredSchemes(in: plist).contains("$(BOARDIFY_PUBLIC_URL_SCHEME)"),
            "\(targetName) must declare the public scheme in CFBundleURLTypes"
        )
    }

    @Test("the widgets declare no URL scheme", arguments: ["Boardify-iOS-Widget", "Boardify-macOS-Widget"])
    func widgetDoesNotDeclareScheme(targetName: String) throws {
        let plist = try infoPlist(ofTarget: targetName)
        #expect(declaredSchemes(in: plist).isEmpty, "\(targetName)")
    }

    private func infoPlist(ofTarget targetName: String) throws -> [String: Any] {
        let project = try XcodeProjectFile(projectRootURL: projectRootURL)
        let target = try #require(project.targets.first { $0["name"] as? String == targetName }, "\(targetName)")
        let settings = target["build-settings"] as? [String: Any] ?? [:]
        let path = try #require(settings["INFOPLIST_FILE"] as? String, "\(targetName) needs an Info.plist file")
        let url = projectRootURL.appendingPathComponent("Apps").appendingPathComponent(path)
        let data = try Data(contentsOf: url)
        return try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
    }

    private func declaredSchemes(in plist: [String: Any]) -> [String] {
        let types = plist["CFBundleURLTypes"] as? [[String: Any]] ?? []
        return types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
    }
}
