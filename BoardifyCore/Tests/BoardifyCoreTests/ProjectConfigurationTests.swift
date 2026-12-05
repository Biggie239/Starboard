import Foundation
import Testing

struct ProjectConfigurationTests {
    @Test("debug apps explicitly use the CloudKit development environment")
    func debugAppsUseCloudKitDevelopment() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        for path in [
            "Configuration/Entitlements/macOS-App-Debug.entitlements",
            "Configuration/Entitlements/iOS-App-Debug.entitlements"
        ] {
            let data = try Data(contentsOf: projectRootURL.appendingPathComponent(path))
            let entitlements = try #require(
                try PropertyListSerialization.propertyList(from: data, format: nil)
                    as? [String: Any]
            )

            #expect(
                entitlements["com.apple.developer.icloud-container-environment"] as? String
                    == "Development",
                "\(path) must select CloudKit Development explicitly"
            )
        }
    }
}
