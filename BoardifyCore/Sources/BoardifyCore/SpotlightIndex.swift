import Foundation
import OSLog

/// One item as Spotlight holds it: its scoped id, kind and a fingerprint of what Spotlight shows.
public struct SpotlightIndexEntry: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case project
        case task
        case note
    }

    public let id: String
    public let kind: Kind
    public let fingerprint: String

    public init(id: String, kind: Kind, fingerprint: String) {
        self.id = id
        self.kind = kind
        self.fingerprint = fingerprint
    }
}

/// What this device last put into Spotlight, kept to change only what differs.
public struct SpotlightIndexManifest: Codable, Equatable, Sendable {
    /// Raise when what an entry shows in Spotlight changes; the next run then rebuilds.
    public static let currentVersion = 1

    public var version: Int
    public var scope: WorkspaceScope
    public var entries: [SpotlightIndexEntry]

    public init(version: Int = currentVersion, scope: WorkspaceScope, entries: [SpotlightIndexEntry]) {
        self.version = version
        self.scope = scope
        self.entries = entries
    }
}

public enum SpotlightIndexPlan: Equatable, Sendable {
    case upToDate
    /// Clear everything Boardify indexed, then index these.
    case rebuild([SpotlightIndexEntry])
    case update(index: [SpotlightIndexEntry], remove: [SpotlightIndexEntry])
}

public enum SpotlightIndexPlanner {
    /// A missing manifest, another workspace or an older index version rebuilds; otherwise only
    /// new, changed and removed entries are touched.
    public static func plan(
        manifest: SpotlightIndexManifest?,
        scope: WorkspaceScope,
        current: [SpotlightIndexEntry],
        forceRebuild: Bool
    ) -> SpotlightIndexPlan {
        guard forceRebuild == false,
              let manifest,
              manifest.version == SpotlightIndexManifest.currentVersion,
              manifest.scope == scope
        else {
            return .rebuild(current)
        }
        let previous = Dictionary(manifest.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let currentIDs = Set(current.map(\.id))
        let toIndex = current.filter { previous[$0.id] != $0 }
        let toRemove = manifest.entries.filter { currentIDs.contains($0.id) == false }
        if toIndex.isEmpty, toRemove.isEmpty {
            return .upToDate
        }
        return .update(index: toIndex, remove: toRemove)
    }
}

/// The items one Spotlight call indexes.
public struct SpotlightIndexBatch: Equatable, Sendable {
    public let projects: [IntegrationProjectItem]
    public let tasks: [IntegrationTaskItem]
    public let notes: [IntegrationNoteItem]
}

/// Talks to Spotlight; the app implements it with CoreSpotlight and its entities.
@MainActor
public protocol SpotlightIndexing: AnyObject {
    /// Removes everything Boardify ever indexed on this device.
    func removeAll() async throws
    func index(_ batch: SpotlightIndexBatch) async throws
    func remove(_ entries: [SpotlightIndexEntry]) async throws
}

public enum SpotlightManifestStoreError: Error, Equatable, Sendable {
    case unwritable
}

/// Keeps the manifest in the app's own container.
public struct SpotlightManifestStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func read() -> SpotlightIndexManifest? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(SpotlightIndexManifest.self, from: data)
    }

    public func write(_ manifest: SpotlightIndexManifest) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode(manifest).write(to: fileURL, options: .atomic)
    }

    public func remove() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }
}

extension SpotlightManifestStore: AppleWorkspaceArtifactCleaning {
    /// Without a manifest the next run clears everything Boardify indexed before indexing the
    /// local workspace, so no Apple entry stays in Spotlight after sign-out.
    public func removeAppleArtifacts() throws {
        try remove()
    }
}

/// Keeps Spotlight in step with the workspace the integration gate allows: projects, tasks
/// (open and done) and notes with their text start. While the gate refuses, an index with its
/// manifest stays as it is; without a manifest, as after sign-out, it is cleared all the same.
/// A failed run keeps the old manifest, so the next run tries again.
@MainActor
public final class SpotlightIndexCoordinator {
    /// Changes arriving within this pause are indexed together.
    public static let coalescingInterval = Duration.seconds(2)
    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "Spotlight")

    private let catalog: IntegrationCatalog
    private let indexer: any SpotlightIndexing
    private let store: SpotlightManifestStore

    public init(catalog: IntegrationCatalog, indexer: any SpotlightIndexing, store: SpotlightManifestStore) {
        self.catalog = catalog
        self.indexer = indexer
        self.store = store
    }

    public func refresh(forceRebuild: Bool) async {
        let snapshot: IntegrationIndexSnapshot
        do throws(IntegrationLookupError) {
            snapshot = try await catalog.indexSnapshot()
        } catch {
            // Not ready, refused or unreadable: the index stays until the next change, unless
            // nothing says what it holds. Then it may still hold a signed-out profile.
            if store.read() == nil {
                await clearWithoutManifest()
            }
            return
        }
        let current = Self.entries(for: snapshot)
        let plan = SpotlightIndexPlanner.plan(
            manifest: store.read(),
            scope: snapshot.scope,
            current: current,
            forceRebuild: forceRebuild
        )
        do {
            switch plan {
            case .upToDate:
                return
            case let .rebuild(entries):
                try await indexer.removeAll()
                try await index(entries, from: snapshot)
            case let .update(toIndex, toRemove):
                if toRemove.isEmpty == false {
                    try await indexer.remove(toRemove)
                }
                if toIndex.isEmpty == false {
                    try await index(toIndex, from: snapshot)
                }
            }
            try store.write(SpotlightIndexManifest(scope: snapshot.scope, entries: current))
        } catch {
            Self.logger.error("Spotlight not updated: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        }
    }

    /// Refreshes after every reported change, once per pause, given a feed subscription that
    /// keeps only the newest event. A new workspace, as after sign-out, is indexed right away.
    /// Runs until the task is cancelled.
    public func run(
        events: AsyncStream<WorkspaceChangeEvent>,
        pause: @escaping @MainActor (Duration) async -> Void = { interval in try? await Task.sleep(for: interval) }
    ) async {
        for await event in events {
            if event.kind != .rebuilt {
                await pause(Self.coalescingInterval)
            }
            guard Task.isCancelled == false else { return }
            await refresh(forceRebuild: false)
        }
    }

    private func clearWithoutManifest() async {
        do {
            try await indexer.removeAll()
        } catch {
            Self.logger.error("Spotlight not cleared: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        }
    }

    private func index(_ entries: [SpotlightIndexEntry], from snapshot: IntegrationIndexSnapshot) async throws {
        let wanted = Set(entries.map(\.id))
        let batch = SpotlightIndexBatch(
            projects: snapshot.projects.filter { wanted.contains($0.id.stringValue) },
            tasks: snapshot.tasks.filter { wanted.contains($0.id.stringValue) },
            notes: snapshot.notes.filter { wanted.contains($0.id.stringValue) }
        )
        guard batch.projects.isEmpty == false || batch.tasks.isEmpty == false || batch.notes.isEmpty == false else {
            return
        }
        try await indexer.index(batch)
    }

    static func entries(for snapshot: IntegrationIndexSnapshot) -> [SpotlightIndexEntry] {
        let separator = "\u{1F}"
        let projects = snapshot.projects.map {
            SpotlightIndexEntry(id: $0.id.stringValue, kind: .project, fingerprint: $0.title)
        }
        let tasks = snapshot.tasks.map {
            SpotlightIndexEntry(
                id: $0.id.stringValue,
                kind: .task,
                fingerprint: [$0.title, $0.projectTitle, $0.isCompleted ? "done" : "open"].joined(separator: separator)
            )
        }
        let notes = snapshot.notes.map {
            SpotlightIndexEntry(
                id: $0.id.stringValue,
                kind: .note,
                fingerprint: [$0.title, $0.projectTitle, $0.textStart].joined(separator: separator)
            )
        }
        return projects + tasks + notes
    }
}
