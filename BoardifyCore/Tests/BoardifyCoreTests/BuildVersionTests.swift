import Foundation
import Testing

/// App and widget must carry the same version, or App Store Connect flags the extension.
/// Both widgets take theirs from the build settings, which are set once for the project.
struct BuildVersionTests {
    private let projectRootURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test("both widgets take their version from the build settings")
    func widgetsUseTheBuildSettingVersion() throws {
        for path in ["Widgets/iOS/Info.plist", "Widgets/macOS/Info.plist"] {
            let data = try Data(contentsOf: projectRootURL.appendingPathComponent(path))
            let plist = try #require(
                try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            )
            #expect(plist["CFBundleVersion"] as? String == "$(CURRENT_PROJECT_VERSION)", "\(path)")
            #expect(plist["CFBundleShortVersionString"] as? String == "$(MARKETING_VERSION)", "\(path)")
        }
    }

    @Test("the version is set only for the whole project, so no target can drift")
    func versionIsSetOnlyAtProjectLevel() throws {
        let project = try XcodeProjectFile(projectRootURL: projectRootURL)
        #expect(project.projectBuildSettings["CURRENT_PROJECT_VERSION"] != nil)
        #expect(project.projectBuildSettings["MARKETING_VERSION"] != nil)
        #expect(project.targets.count == 8)

        for target in project.targets {
            let settings = target["build-settings"] as? [String: Any] ?? [:]
            let versionKeys = settings.keys.filter { $0.hasPrefix("CURRENT_PROJECT_VERSION") || $0.hasPrefix("MARKETING_VERSION") }
            #expect(versionKeys.isEmpty, "\(target["name"] ?? "target")")
        }
    }
}

/// Enhanced Security needs the build setting, the entitlements of both apps in both
/// configurations, and packages that build `arm64e`; one missing part fails only at run time.
struct EnhancedSecurityTests {
    private let projectRootURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test("the project turns on Enhanced Security")
    func projectEnablesEnhancedSecurity() throws {
        let project = try XcodeProjectFile(projectRootURL: projectRootURL)
        #expect(project.projectBuildSettings["ENABLE_ENHANCED_SECURITY"] as? String == "YES")
    }

    @Test(
        "both apps carry the hardening entitlements",
        arguments: ["iOS-App-Debug", "iOS-App-Release", "macOS-App-Debug", "macOS-App-Release"]
    )
    func appsCarryEntitlements(file: String) throws {
        let url = projectRootURL.appendingPathComponent("Configuration/Entitlements/\(file).entitlements")
        let plist = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
        )
        let prefix = "com.apple.security.hardened-process"
        #expect(plist[prefix] as? Bool == true)
        #expect(plist["\(prefix).enhanced-security-version-string"] as? String == "2")
        #expect(plist["\(prefix).hardened-heap"] as? Bool == true)
        #expect(plist["\(prefix).dyld-ro"] as? Bool == true)
        #expect(plist["\(prefix).platform-restrictions-string"] as? String == "2")
        #expect(plist["\(prefix).checked-allocations"] as? Bool == true)
        #expect(plist["\(prefix).checked-allocations.soft-mode"] as? Bool == true)
    }

    @Test(
        "the packages build arm64e in both workspaces",
        arguments: ["Boardify.xcworkspace", "Apps/BoardifyApps.xcodeproj/project.xcworkspace"]
    )
    func packagesBuildPointerAuthentication(workspace: String) throws {
        let url = projectRootURL.appendingPathComponent("\(workspace)/xcshareddata/WorkspaceSettings.xcsettings")
        let plist = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
        )
        #expect(plist["iOSPackagesShouldBuildARM64e"] as? Bool == true)
    }
}
