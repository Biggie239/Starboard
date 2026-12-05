import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct WorkspaceProfileBootstrapperTests {
    @Test("an empty local workspace receives one local profile")
    @MainActor
    func emptyLocalWorkspaceReceivesLocalProfile() throws {
        let container = try makeContainer()
        let bootstrapper = WorkspaceProfileBootstrapper()

        let profileID = try bootstrapper.bootstrapLocalProfile(in: container)
        let profiles = try container.mainContext.fetch(FetchDescriptor<Profile>())
        let profile = try #require(profiles.first)

        #expect(profiles.count == 1)
        #expect(profile.id == profileID)
        #expect(profile.kind == .local)
        #expect(profile.usesSystemDefaultDisplayName == true)
        #expect(profile.displayName.isEmpty)
    }

    @Test("creating a profile explicitly saves the context once")
    @MainActor
    func creatingProfileSavesExplicitly() throws {
        let container = try makeContainer()
        var saveCount = 0
        let bootstrapper = WorkspaceProfileBootstrapper { context in
            saveCount += 1
            try context.save()
        }

        _ = try bootstrapper.bootstrapLocalProfile(in: container)

        #expect(saveCount == 1)
        #expect(
            try container.mainContext.fetch(FetchDescriptor<Profile>()).count == 1
        )
    }

    @Test("repeating bootstrap keeps the profile ID and user-changed display name")
    @MainActor
    func repeatedBootstrapIsIdempotent() throws {
        let container = try makeContainer()
        let bootstrapper = WorkspaceProfileBootstrapper()

        let firstID = try bootstrapper.bootstrapLocalProfile(in: container)
        let profile = try #require(
            container.mainContext.fetch(FetchDescriptor<Profile>()).first
        )
        profile.displayName = "Mein eigener Workspace"
        profile.usesSystemDefaultDisplayName = false
        try container.mainContext.save()

        let secondID = try bootstrapper.bootstrapLocalProfile(
            displayName: .custom("Würde überschrieben"),
            in: container
        )
        let profiles = try container.mainContext.fetch(FetchDescriptor<Profile>())

        #expect(secondID == firstID)
        #expect(profiles.count == 1)
        #expect(profiles.first?.displayName == "Mein eigener Workspace")
        #expect(profiles.first?.usesSystemDefaultDisplayName == false)
    }

    @Test("legacy German bootstrap names are adopted as the system default once")
    @MainActor
    func legacyGermanBootstrapNameIsAdopted() throws {
        let container = try makeContainer()
        container.mainContext.insert(
            Profile(kind: .local, displayName: "Lokales Profil", usesSystemDefaultDisplayName: nil)
        )
        try container.mainContext.save()
        let bootstrapper = WorkspaceProfileBootstrapper()

        _ = try bootstrapper.bootstrapLocalProfile(in: container)
        let profile = try #require(
            container.mainContext.fetch(FetchDescriptor<Profile>()).first
        )

        #expect(profile.usesSystemDefaultDisplayName == true)
        #expect(profile.displayName.isEmpty)
    }

    @Test("an existing profile of the wrong kind fails without mutation")
    @MainActor
    func existingProfileOfWrongKindIsRejected() throws {
        let container = try makeContainer()
        let existing = Profile(kind: .apple, displayName: "Bestehender Name")
        container.mainContext.insert(existing)
        try container.mainContext.save()
        let bootstrapper = WorkspaceProfileBootstrapper()

        #expect(
            throws: WorkspaceProfileBootstrapperError.kindMismatch(
                expected: .local,
                actual: .apple
            )
        ) {
            _ = try bootstrapper.bootstrapLocalProfile(
                displayName: .custom("Darf nicht entstehen"),
                in: container
            )
        }

        let profiles = try container.mainContext.fetch(FetchDescriptor<Profile>())
        #expect(profiles.count == 1)
        #expect(profiles.first?.id == existing.id)
        #expect(profiles.first?.kind == .apple)
        #expect(profiles.first?.displayName == "Bestehender Name")
    }

    @Test("multiple profiles fail explicitly without mutation")
    @MainActor
    func multipleProfilesAreRejected() throws {
        let container = try makeContainer()
        let first = Profile(kind: .local, displayName: "Erstes Profil")
        let second = Profile(kind: .local, displayName: "Zweites Profil")
        container.mainContext.insert(first)
        container.mainContext.insert(second)
        try container.mainContext.save()
        let bootstrapper = WorkspaceProfileBootstrapper()

        #expect(
            throws: WorkspaceProfileBootstrapperError.multipleProfiles(count: 2)
        ) {
            _ = try bootstrapper.bootstrapLocalProfile(
                displayName: .custom("Darf nicht entstehen"),
                in: container
            )
        }

        let profiles = try container.mainContext.fetch(FetchDescriptor<Profile>())
        #expect(profiles.count == 2)
        #expect(Set(profiles.map(\.displayName)) == ["Erstes Profil", "Zweites Profil"])
    }

    @Test("a save failure rolls back the inserted profile and preserves its error")
    @MainActor
    func saveFailureRollsBackAndRethrows() throws {
        let container = try makeContainer()
        let bootstrapper = WorkspaceProfileBootstrapper { _ in
            throw WorkspaceProfileBootstrapperTestError.saveFailed
        }

        #expect(throws: WorkspaceProfileBootstrapperTestError.saveFailed) {
            _ = try bootstrapper.bootstrapLocalProfile(
                displayName: .custom("Darf nicht gespeichert werden"),
                in: container
            )
        }
        #expect(
            try container.mainContext.fetch(FetchDescriptor<Profile>()).isEmpty
        )

        let succeedingBootstrapper = WorkspaceProfileBootstrapper()
        _ = try succeedingBootstrapper.bootstrapLocalProfile(
            displayName: .custom("Nach dem Rollback"),
            in: container
        )
        #expect(
            try container.mainContext.fetch(FetchDescriptor<Profile>()).count == 1
        )
    }

    @Test("pending unrelated changes reject bootstrap without mutation")
    @MainActor
    func pendingUnrelatedChangesAreRejectedWithoutMutation() throws {
        let container = try makeContainer()
        let pendingProject = Project(title: "Noch nicht gespeichert")
        container.mainContext.insert(pendingProject)
        var saveAttempted = false
        let bootstrapper = WorkspaceProfileBootstrapper { _ in
            saveAttempted = true
        }

        #expect(throws: WorkspaceProfileBootstrapperError.pendingChanges) {
            _ = try bootstrapper.bootstrapLocalProfile(
                displayName: .custom("Darf nicht gespeichert werden"),
                in: container
            )
        }

        #expect(!saveAttempted)
        #expect(container.mainContext.hasChanges)
        #expect(
            try container.mainContext.fetch(FetchDescriptor<Project>()).first?.id
                == pendingProject.id
        )
        #expect(
            try container.mainContext.fetch(FetchDescriptor<Profile>()).isEmpty
        )
    }

    @Test("a pending profile prevents bootstrap from creating a duplicate")
    @MainActor
    func pendingProfileIsRejectedWithoutCreatingDuplicate() throws {
        let container = try makeContainer()
        let pendingProfile = Profile(
            kind: .local,
            displayName: "Noch nicht gespeichert"
        )
        container.mainContext.insert(pendingProfile)
        let bootstrapper = WorkspaceProfileBootstrapper()

        #expect(throws: WorkspaceProfileBootstrapperError.pendingChanges) {
            _ = try bootstrapper.bootstrapLocalProfile(
                displayName: .custom("Darf nicht entstehen"),
                in: container
            )
        }

        let profiles = try container.mainContext.fetch(FetchDescriptor<Profile>())
        #expect(container.mainContext.hasChanges)
        #expect(profiles.count == 1)
        #expect(profiles.first?.id == pendingProfile.id)
    }
}

@MainActor
private func makeContainer() throws -> ModelContainer {
    let factory = WorkspaceStoreFactory(
        locations: WorkspaceStoreLocations(
            rootDirectory: FileManager.default.temporaryDirectory
        )
    )
    return try factory.makeInMemoryContainer()
}

private enum WorkspaceProfileBootstrapperTestError: Error {
    case saveFailed
}
