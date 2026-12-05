import Foundation

/// Which canonical Apple workspace the device's cloud store belongs to (B-005, review of #64).
public enum CloudStoreBindingState: Equatable, Sendable {
    /// The store belongs to this canonical Apple workspace.
    case bound(UUID)
    /// Neither store files nor a binding exist yet, so the first confirmed workspace binds it.
    case newStore
    /// Store files without a binding, left by a version before it: whose workspace they hold
    /// is unknown, so they never open.
    case unboundExistingStore
}

/// `Cloud.store` is one file per device, so it holds exactly one Apple workspace and never
/// opens for another.
@MainActor
public protocol CloudStoreBinding {
    /// Throws when the binding cannot be read.
    func state() throws -> CloudStoreBindingState
    func bind(to workspaceID: UUID) throws
}

/// Keeps the binding in `Cloud.store-binding` next to the store, so signing out removes it
/// together with the store (`ScopedCloudStoreCacheCleaner`).
public struct FileCloudStoreBinding: CloudStoreBinding {
    private struct Contents: Codable {
        let workspaceID: UUID
    }

    private let storeURL: URL
    private let bindingURL: URL

    public init(storeURL: URL) {
        self.storeURL = storeURL
        bindingURL = Self.bindingURL(forStoreAt: storeURL)
    }

    static func bindingURL(forStoreAt storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent()
            .appendingPathComponent("\(storeURL.lastPathComponent)-binding")
    }

    public func state() throws -> CloudStoreBindingState {
        let data: Data
        do {
            data = try Data(contentsOf: bindingURL)
        } catch CocoaError.fileReadNoSuchFile {
            return try hasStoreFiles() ? .unboundExistingStore : .newStore
        }
        return .bound(try JSONDecoder().decode(Contents.self, from: data).workspaceID)
    }

    public func bind(to workspaceID: UUID) throws {
        try FileManager.default.createDirectory(
            at: bindingURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode(Contents(workspaceID: workspaceID)).write(to: bindingURL, options: .atomic)
    }

    /// Any file the sign-out would remove as part of the store counts, not only the store
    /// itself: SQLite side files and the external-storage folder hold its content too.
    private func hasStoreFiles() throws -> Bool {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(
                atPath: storeURL.deletingLastPathComponent().path
            )
        } catch CocoaError.fileReadNoSuchFile {
            return false
        }
        return names.contains { name in
            name != bindingURL.lastPathComponent
                && CloudStoreFiles.belongToStore(named: storeURL.lastPathComponent, fileName: name)
        }
    }
}

/// The files of a SwiftData store: the store, everything named after it such as the SQLite
/// side files, and its external-storage folder. One rule for the sign-out cleanup and for
/// recognizing a store left without a binding.
enum CloudStoreFiles {
    static func belongToStore(named storeFileName: String, fileName: String) -> Bool {
        fileName == storeFileName
            || fileName.hasPrefix("\(storeFileName)-")
            || fileName == ".\(storeFileName)_SUPPORT"
    }
}
