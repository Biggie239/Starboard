import Foundation
import SwiftData

enum WorkspaceProfileBootstrapperError: Error, Equatable, Sendable {
    case pendingChanges
    case kindMismatch(expected: ProfileKind, actual: ProfileKind)
    case multipleProfiles(count: Int)
}

@MainActor
final class WorkspaceProfileBootstrapper {
    private let contextSaver: (ModelContext) throws -> Void

    public init(
        contextSaver: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) {
        self.contextSaver = contextSaver
    }

    @discardableResult
    public func bootstrapLocalProfile(
        displayName: LocalProfileBootstrapDisplayName = .systemDefault,
        in container: ModelContainer
    ) throws -> UUID {
        guard !container.mainContext.hasChanges else {
            throw WorkspaceProfileBootstrapperError.pendingChanges
        }

        let context = ModelContext(container)
        let profiles = try context.fetch(FetchDescriptor<Profile>())

        switch profiles.count {
        case 0:
            let profile: Profile
            switch displayName {
            case .systemDefault:
                profile = Profile(
                    kind: .local,
                    displayName: "",
                    usesSystemDefaultDisplayName: true
                )
            case let .custom(name):
                profile = Profile(
                    kind: .local,
                    displayName: name,
                    usesSystemDefaultDisplayName: false
                )
            }
            context.insert(profile)
            do {
                try contextSaver(context)
            } catch {
                context.rollback()
                throw error
            }
            return profile.id

        case 1:
            let profile = profiles[0]
            guard profile.kind == .local else {
                throw WorkspaceProfileBootstrapperError.kindMismatch(
                    expected: .local,
                    actual: profile.kind
                )
            }
            if LocalProfileDisplayNameCompatibility.shouldAdoptAsSystemDefault(profile) {
                profile.usesSystemDefaultDisplayName = true
                profile.displayName = ""
                profile.modifiedAt = .now
                do {
                    try contextSaver(context)
                } catch {
                    context.rollback()
                    throw error
                }
            }
            return profile.id

        default:
            throw WorkspaceProfileBootstrapperError.multipleProfiles(
                count: profiles.count
            )
        }
    }
}
