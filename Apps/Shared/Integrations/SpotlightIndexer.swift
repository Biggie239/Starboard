import BoardifyCore
import CoreSpotlight

/// Puts projects, tasks and notes into Spotlight as app entities, so a hit opens through the
/// entity's open action.
@MainActor
final class CoreSpotlightIndexer: SpotlightIndexing {
    func removeAll() async throws {
        try await CSSearchableIndex.default().deleteAllSearchableItems()
    }

    func index(_ batch: SpotlightIndexBatch) async throws {
        let index = CSSearchableIndex.default()
        if batch.projects.isEmpty == false {
            try await index.indexAppEntities(batch.projects.map(ProjectEntity.init))
        }
        if batch.tasks.isEmpty == false {
            try await index.indexAppEntities(batch.tasks.map(TaskEntity.init))
        }
        if batch.notes.isEmpty == false {
            try await index.indexAppEntities(batch.notes.map(NoteEntity.init))
        }
    }

    func remove(_ entries: [SpotlightIndexEntry]) async throws {
        let index = CSSearchableIndex.default()
        let ids = Dictionary(grouping: entries, by: \.kind).mapValues { $0.map(\.id) }
        if let projects = ids[.project] {
            try await index.deleteAppEntities(identifiedBy: projects, ofType: ProjectEntity.self)
        }
        if let tasks = ids[.task] {
            try await index.deleteAppEntities(identifiedBy: tasks, ofType: TaskEntity.self)
        }
        if let notes = ids[.note] {
            try await index.deleteAppEntities(identifiedBy: notes, ofType: NoteEntity.self)
        }
    }
}
