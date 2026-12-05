import Foundation
import Security
import Testing
@testable import BoardifyCore

@Suite("Apple session storage")
struct AppleSessionStoreTests {
    // Dieser Test schreibt in den Anmelde-Schlüsselbund dessen, der ihn startet, und räumt danach
    // auf. Ohne entsperrten Anmelde-Schlüsselbund (etwa in einer CI ohne Anmeldesitzung) liefert
    // SecItem errSecInteractionNotAllowed; dort setzt die Umgebung BOARDIFY_CI_NO_LOGIN_KEYCHAIN=1.
    @Test(
        "a Keychain session updates in place and is securely removed",
        .disabled(
            if: ProcessInfo.processInfo.environment["BOARDIFY_CI_NO_LOGIN_KEYCHAIN"] == "1",
            "Ohne entsperrten Anmelde-Schlüsselbund nicht ausführbar."
        )
    )
    func keychainRoundTripAndRemoval() throws {
        let service = "com.buildingvibes.boardify.tests.\(UUID().uuidString)"
        let store = KeychainAppleSessionStore(service: service)
        defer { try? store.removeSession() }
        let firstSession = AppleSession(userIdentifier: "first-apple-user")
        let replacementSession = AppleSession(userIdentifier: "replacement-apple-user")

        try store.save(firstSession)
        #expect(try store.loadSession() == firstSession)

        try store.save(replacementSession)
        #expect(try store.loadSession() == replacementSession)

        try store.removeSession()
        #expect(try store.loadSession() == nil)
    }

    @Test("a failed Keychain replacement preserves the existing session")
    func failedKeychainUpdatePreservesExistingSession() throws {
        let operations = try InMemoryKeychainSecurityOperations(
            session: AppleSession(userIdentifier: "old-user"),
            updateStatus: errSecAuthFailed
        )
        let store = KeychainAppleSessionStore(service: "test", operations: operations)

        #expect(throws: KeychainAppleSessionStoreError.self) {
            try store.save(AppleSession(userIdentifier: "new-user"))
        }

        #expect(try store.loadSession() == AppleSession(userIdentifier: "old-user"))
        #expect(operations.addCount == 0)
    }

    @Test("a successful Keychain replacement updates the existing session")
    func successfulKeychainUpdateReplacesExistingSession() throws {
        let operations = try InMemoryKeychainSecurityOperations(
            session: AppleSession(userIdentifier: "old-user")
        )
        let store = KeychainAppleSessionStore(service: "test", operations: operations)

        try store.save(AppleSession(userIdentifier: "new-user"))

        #expect(try store.loadSession() == AppleSession(userIdentifier: "new-user"))
        #expect(operations.updateCount == 1)
        #expect(operations.addCount == 0)
    }

    @Test("a missing Keychain session is saved through the add path")
    func missingKeychainSessionUsesAddPath() throws {
        let operations = try InMemoryKeychainSecurityOperations(
            session: nil,
            updateStatus: errSecItemNotFound
        )
        let store = KeychainAppleSessionStore(service: "test", operations: operations)

        try store.save(AppleSession(userIdentifier: "new-user"))

        #expect(try store.loadSession() == AppleSession(userIdentifier: "new-user"))
        #expect(operations.updateCount == 1)
        #expect(operations.addCount == 1)
    }
}

@Suite("Workspace transfer claim storage")
@MainActor
struct WorkspaceTransferClaimStoreTests {
    private let fingerprint = WorkspaceSnapshotFingerprint(
        rawValue: "v1:d3f44374267a287edd61f73ba96b9f889400fdb363f0c0e84cd1f3e202e5897d"
    )!

    @Test("a claim survives a local restart without becoming synchronizable")
    func claimPersistsOnlyOnThisDevice() throws {
        let profileID = UUID()
        let claimID = UUID()
        let operations = TransferClaimKeychainOperations()
        let firstStore = KeychainWorkspaceTransferClaimStore(
            service: "test-transfer",
            operations: operations,
            makeClaimID: { claimID }
        )

        let created = try firstStore.claim(
            forProfileID: profileID,
            sourceFingerprint: fingerprint
        )
        let restartedStore = KeychainWorkspaceTransferClaimStore(
            service: "test-transfer",
            operations: operations,
            makeClaimID: { UUID() }
        )

        #expect(created.claimID == claimID)
        #expect(try restartedStore.existingClaim(
            forProfileID: profileID,
            sourceFingerprint: fingerprint
        ) == created)
        #expect(operations.lastAddedAttributes?[kSecAttrSynchronizable] == nil)
        #expect(
            operations.lastAddedAttributes?[kSecAttrAccessible] as? String
                == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        )
    }

    @Test("a source that never reached the canonical record gets an independent claim")
    func changedUnreservedSourceGetsIndependentClaim() throws {
        let profileID = UUID()
        let operations = TransferClaimKeychainOperations()
        let firstClaimID = UUID()
        let secondClaimID = UUID()
        var nextClaimID = firstClaimID
        let store = KeychainWorkspaceTransferClaimStore(
            service: "test-transfer",
            operations: operations,
            makeClaimID: {
                defer { nextClaimID = secondClaimID }
                return nextClaimID
            }
        )
        let first = try store.claim(
            forProfileID: profileID,
            sourceFingerprint: fingerprint
        )
        let changed = WorkspaceSnapshotFingerprint(
            rawValue: "v1:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        )!

        let replacement = try store.claim(
            forProfileID: profileID,
            sourceFingerprint: changed
        )

        #expect(first.claimID == firstClaimID)
        #expect(replacement.claimID == secondClaimID)
        #expect(replacement.sourceFingerprint == changed)
        #expect(try store.existingClaim(
            forProfileID: profileID,
            sourceFingerprint: fingerprint
        ) == first)
        #expect(try store.existingClaim(
            forProfileID: profileID,
            sourceFingerprint: changed
        ) == replacement)
    }

    @Test("a claim from the previous Keychain layout remains resumable")
    func legacyClaimRemainsReadable() throws {
        let profileID = UUID()
        let claim = WorkspaceTransferClaim(
            profileID: profileID,
            sourceFingerprint: fingerprint,
            claimID: UUID()
        )
        let operations = TransferClaimKeychainOperations()
        try operations.seedLegacy(claim)
        let store = KeychainWorkspaceTransferClaimStore(
            service: "test-transfer",
            operations: operations
        )

        #expect(try store.existingClaim(
            forProfileID: profileID,
            sourceFingerprint: fingerprint
        ) == claim)
        #expect(try store.claim(
            forProfileID: profileID,
            sourceFingerprint: fingerprint
        ) == claim)
    }

    @Test("a legacy unreserved claim does not block a new source")
    func legacyUnreservedClaimDoesNotPoisonChangedSource() throws {
        let profileID = UUID()
        let legacyClaim = WorkspaceTransferClaim(
            profileID: profileID,
            sourceFingerprint: fingerprint,
            claimID: UUID()
        )
        let changed = try #require(WorkspaceSnapshotFingerprint(
            rawValue: "v1:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        ))
        let replacementClaimID = UUID()
        let operations = TransferClaimKeychainOperations()
        try operations.seedLegacy(legacyClaim)
        let store = KeychainWorkspaceTransferClaimStore(
            service: "test-transfer",
            operations: operations,
            makeClaimID: { replacementClaimID }
        )

        let replacement = try store.claim(
            forProfileID: profileID,
            sourceFingerprint: changed
        )

        #expect(replacement.claimID == replacementClaimID)
        #expect(replacement.sourceFingerprint == changed)
        #expect(try store.existingClaim(
            forProfileID: profileID,
            sourceFingerprint: fingerprint
        ) == legacyClaim)
    }
}

private final class InMemoryKeychainSecurityOperations: KeychainSecurityOperating {
    private var data: Data?
    private let updateStatus: OSStatus
    private let addStatus: OSStatus
    private(set) var updateCount = 0
    private(set) var addCount = 0

    init(
        session: AppleSession?,
        updateStatus: OSStatus = errSecSuccess,
        addStatus: OSStatus = errSecSuccess
    ) throws {
        data = try session.map { try JSONEncoder().encode($0) }
        self.updateStatus = updateStatus
        self.addStatus = addStatus
    }

    func add(_ attributes: [CFString: Any]) -> OSStatus {
        addCount += 1
        guard addStatus == errSecSuccess else { return addStatus }
        data = attributes[kSecValueData] as? Data
        return errSecSuccess
    }

    func update(_ query: [CFString: Any], attributes: [CFString: Any]) -> OSStatus {
        updateCount += 1
        guard updateStatus == errSecSuccess else { return updateStatus }
        data = attributes[kSecValueData] as? Data
        return errSecSuccess
    }

    func copyMatching(_ query: [CFString: Any], result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
        guard let data else { return errSecItemNotFound }
        result?.pointee = data as CFData
        return errSecSuccess
    }

    func delete(_ query: [CFString: Any]) -> OSStatus {
        data = nil
        return errSecSuccess
    }
}

private final class TransferClaimKeychainOperations: KeychainSecurityOperating {
    private var dataByAccount: [String: Data] = [:]
    private(set) var lastAddedAttributes: [CFString: Any]?

    func seedLegacy(_ claim: WorkspaceTransferClaim) throws {
        dataByAccount[claim.profileID.uuidString] = try JSONEncoder().encode(claim)
    }

    func add(_ attributes: [CFString: Any]) -> OSStatus {
        guard let account = attributes[kSecAttrAccount] as? String else {
            return errSecParam
        }
        guard dataByAccount[account] == nil else { return errSecDuplicateItem }
        lastAddedAttributes = attributes
        dataByAccount[account] = attributes[kSecValueData] as? Data
        return errSecSuccess
    }

    func update(_ query: [CFString: Any], attributes: [CFString: Any]) -> OSStatus {
        errSecItemNotFound
    }

    func copyMatching(
        _ query: [CFString: Any],
        result: UnsafeMutablePointer<CFTypeRef?>?
    ) -> OSStatus {
        guard let account = query[kSecAttrAccount] as? String,
              let data = dataByAccount[account]
        else { return errSecItemNotFound }
        result?.pointee = data as CFData
        return errSecSuccess
    }

    func delete(_ query: [CFString: Any]) -> OSStatus {
        guard let account = query[kSecAttrAccount] as? String else {
            return errSecParam
        }
        dataByAccount[account] = nil
        return errSecSuccess
    }
}
