import Foundation
import SwiftData

/// The owner blob: profile, personas and settings, plaintext inside the
/// Class A store.
@Model final class OwnerRecord {
    var blob: Data

    init(blob: Data) {
        self.blob = blob
    }
}

/// One scanned person: sealed body, plus the two columns the app sorts
/// and matches on.
@Model final class PersonRecord {
    var personaID: Data
    var updatedAt: Date
    var sealed: Data

    init(personaID: Data, updatedAt: Date, sealed: Data) {
        self.personaID = personaID
        self.updatedAt = updatedAt
        self.sealed = sealed
    }
}

/// What 1.0.0 shipped, and therefore what is on real phones: two entities,
/// five non-optional primitives, no relationships, no unique constraints. It is
/// frozen. A stage that does not describe exactly this will refuse to open the
/// stores already out there.
enum RecordsV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [OwnerRecord.self, PersonRecord.self] }
}

/// No stages yet, and that is the point of adding it now. Stores written
/// without a plan carry no version to migrate *from*, so the first schema
/// change would have nothing to stand on. Landing the plan while V1 is the only
/// shape there has ever been makes it provable rather than a guess.
///
/// `personaID` stays `Data` for the same reason. Making it a hex `String` with
/// `@Attribute(.unique)` would let `Store.person(id:)` use `#Predicate` instead
/// of scanning, but 1.0.0 is already built, so that is a V2 stage with a real
/// migration, not a free change.
enum RecordsMigration: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [RecordsV1.self] }
    static var stages: [MigrationStage] { [] }
}

enum Records {
    static let schema = Schema(versionedSchema: RecordsV1.self)
}
