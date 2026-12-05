import Foundation
import SwiftData

enum BoardifyMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [BoardifySchemaV1.self, BoardifySchemaV1_1.self, BoardifySchemaV1_2.self]
    }

    static var stages: [MigrationStage] {
        [migrateV1ToV1_1, migrateV1_1ToV1_2]
    }

    static let migrateV1ToV1_1 = MigrationStage.lightweight(
        fromVersion: BoardifySchemaV1.self,
        toVersion: BoardifySchemaV1_1.self
    )

    /// Additive: the note tag model and its optional relationships on notes and tags.
    static let migrateV1_1ToV1_2 = MigrationStage.lightweight(
        fromVersion: BoardifySchemaV1_1.self,
        toVersion: BoardifySchemaV1_2.self
    )
}
