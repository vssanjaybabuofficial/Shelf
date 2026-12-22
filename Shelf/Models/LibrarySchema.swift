import Foundation
import SwiftData

/// The models as first shipped. Before changing a stored property, copy the old models into this
/// enum, add a V2 for the new ones, and describe the step in `LibraryMigrationPlan.stages`.
enum LibrarySchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Book.self, ShelfSection.self, BookAnnotation.self, Bookmark.self]
    }
}

enum LibraryMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [LibrarySchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

enum LibraryDatabase {
    /// Goes up with every new schema version. Written into backups.
    static let schemaVersion = 1

    /// Opens the library database. Throws, and leaves the files alone, when it is damaged.
    static func open(at url: URL) throws -> ModelContainer {
        // Core Data may move a damaged file aside and start an empty one, so look first.
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try SQLiteDatabase.checkIntegrity(of: url)
        }
        return try container(ModelConfiguration(url: url, cloudKitDatabase: .none))
    }

    static func inMemory() throws -> ModelContainer {
        try container(ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private static func container(_ configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: LibrarySchemaV1.self),
            migrationPlan: LibraryMigrationPlan.self,
            configurations: configuration
        )
    }
}
