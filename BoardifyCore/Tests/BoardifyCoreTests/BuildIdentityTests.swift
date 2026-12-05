import Foundation
import Testing
@testable import BoardifyCore

/// Debug builds run as the development variant "Starboard Dev" (M9, decision E9), so a probe
/// build never opens the data of the App Store app on the same device.
@Suite("Build identity")
struct BuildIdentityTests {
    @Test("the App Store app and its widget resolve to the store identity", arguments: [
        "com.buildingvibes.boardify",
        "com.buildingvibes.boardify.widget",
    ])
    func storeBundles(bundleIdentifier: String) {
        #expect(BuildIdentity.resolve(bundleIdentifier: bundleIdentifier) == .store)
    }

    @Test("the development app and its widget resolve to the development identity", arguments: [
        "com.buildingvibes.boardify.dev",
        "com.buildingvibes.boardify.dev.widget",
    ])
    func developmentBundles(bundleIdentifier: String) {
        #expect(BuildIdentity.resolve(bundleIdentifier: bundleIdentifier) == .development)
    }

    @Test("an unknown or missing bundle falls back to the store identity", arguments: [
        nil,
        "",
        "com.apple.dt.xctest.tool",
        "com.buildingvibes.boardify.Boardify-iOS-Tests",
        "com.buildingvibes.boardify.devx",
    ] as [String?])
    func unknownBundles(bundleIdentifier: String?) {
        #expect(BuildIdentity.resolve(bundleIdentifier: bundleIdentifier) == .store)
    }

    /// Existing installations keep their app group and keychain items; any change here would
    /// hide the widget data and sign every user out.
    @Test("the store identity keeps the identifiers of 1.x")
    func storeIdentifiersUnchanged() {
        let identity = BuildIdentity.store
        #expect(identity.appGroupIdentifier == "group.com.buildingvibes.boardify")
        #expect(identity.keychainService("apple-session") == "com.buildingvibes.boardify.apple-session")
        #expect(
            identity.keychainService("workspace-transfer-claim")
                == "com.buildingvibes.boardify.workspace-transfer-claim"
        )
    }

    @Test("the development identity shares nothing with the store identity")
    func developmentIdentifiersSeparate() {
        let identity = BuildIdentity.development
        #expect(identity.appGroupIdentifier == "group.com.buildingvibes.boardify.dev")
        #expect(identity.keychainService("apple-session") == "com.buildingvibes.boardify.dev.apple-session")
        #expect(identity.appGroupIdentifier != BuildIdentity.store.appGroupIdentifier)
    }

    @Test("both identities use the same CloudKit container")
    func sharedContainer() {
        // The development variant works in the Development environment of the same container;
        // the Debug entitlements select the environment, not the identity.
        #expect(BuildInfo.cloudKitContainerIdentifier == "iCloud.com.buildingvibes.boardify")
    }
}
