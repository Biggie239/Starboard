import Foundation
import Testing
@testable import BoardifyCore

/// The Apple workspace a device opened with a connection is remembered with the saved Apple
/// session, so a start without a connection can open it from the local cloud store (B-005).
@MainActor
struct RememberedAppleWorkspaceTests {
    @Test("the opened workspace is kept with the saved session and read back")
    func rememberKeepsWorkspaceWithSession() {
        let store = MemorySessionStore(session: AppleSession(userIdentifier: "stable-apple-user"))
        let memory = SessionOpenedWorkspaceMemory(sessionStore: store)
        let workspaceID = UUID()

        memory.remember(workspaceID)

        #expect(memory.rememberedWorkspaceID() == workspaceID)
        #expect(store.session == AppleSession(userIdentifier: "stable-apple-user", openedWorkspaceID: workspaceID))
    }

    @Test("forgetting the workspace keeps the session")
    func forgettingKeepsSession() {
        let store = MemorySessionStore(session: AppleSession(userIdentifier: "stable-apple-user", openedWorkspaceID: UUID()))
        let memory = SessionOpenedWorkspaceMemory(sessionStore: store)

        memory.remember(nil)

        #expect(memory.rememberedWorkspaceID() == nil)
        #expect(store.session == AppleSession(userIdentifier: "stable-apple-user"))
    }

    @Test("without a saved session nothing is remembered")
    func nothingIsRememberedWithoutSession() {
        let store = MemorySessionStore(session: nil)
        let memory = SessionOpenedWorkspaceMemory(sessionStore: store)

        memory.remember(UUID())

        #expect(memory.rememberedWorkspaceID() == nil)
        #expect(store.session == nil)
        #expect(store.saveCount == 0)
    }

    @Test("remembering the same workspace again does not write the session")
    func sameWorkspaceIsNotWrittenAgain() {
        let workspaceID = UUID()
        let store = MemorySessionStore(session: AppleSession(userIdentifier: "stable-apple-user", openedWorkspaceID: workspaceID))
        let memory = SessionOpenedWorkspaceMemory(sessionStore: store)

        memory.remember(workspaceID)

        #expect(store.saveCount == 0)
    }

    @Test("an unreadable session remembers nothing, so nothing opens without a connection")
    func unreadableSessionRemembersNothing() {
        let store = MemorySessionStore(session: AppleSession(userIdentifier: "stable-apple-user", openedWorkspaceID: UUID()))
        store.failsToLoad = true
        let memory = SessionOpenedWorkspaceMemory(sessionStore: store)

        #expect(memory.rememberedWorkspaceID() == nil)
    }

    @Test("a new sign-in replaces the session without the remembered workspace")
    func signInStartsWithoutRememberedWorkspace() throws {
        let store = MemorySessionStore(session: AppleSession(userIdentifier: "earlier-user", openedWorkspaceID: UUID()))

        try AppleSignInSessionHandler(sessionStore: store).completeSignIn(userIdentifier: "stable-apple-user")

        #expect(SessionOpenedWorkspaceMemory(sessionStore: store).rememberedWorkspaceID() == nil)
    }

    @Test("a session saved by an earlier version still reads, without a remembered workspace")
    func earlierSessionDecodes() throws {
        let data = Data(#"{"userIdentifier":"stable-apple-user"}"#.utf8)

        let session = try JSONDecoder().decode(AppleSession.self, from: data)

        #expect(session == AppleSession(userIdentifier: "stable-apple-user"))
        #expect(session.openedWorkspaceID == nil)
    }

    @Test("the remembered workspace survives encoding")
    func rememberedWorkspaceRoundTrips() throws {
        let session = AppleSession(userIdentifier: "stable-apple-user", openedWorkspaceID: UUID())

        let decoded = try JSONDecoder().decode(AppleSession.self, from: JSONEncoder().encode(session))

        #expect(decoded == session)
    }
}

private final class MemorySessionStore: AppleSessionStoring {
    private(set) var session: AppleSession?
    private(set) var saveCount = 0
    var failsToLoad = false

    init(session: AppleSession?) {
        self.session = session
    }

    func save(_ session: AppleSession) throws {
        saveCount += 1
        self.session = session
    }

    func loadSession() throws -> AppleSession? {
        if failsToLoad { throw KeychainAppleSessionStoreError.invalidData }
        return session
    }

    func removeSession() throws {
        session = nil
    }
}
