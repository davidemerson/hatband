import Foundation
import SwiftData
import Testing
@testable import Hatband

@MainActor struct SchemaTests {
    private let allowed: [String: Set<String>] = [
        "OwnerRecord": ["blob"],
        "PersonRecord": ["personaID", "updatedAt", "sealed"],
    ]

    @Test func storedPropertiesAllowlisted() throws {
        let entities = Records.schema.entities
        #expect(entities.count == 2)
        for entity in entities {
            let permitted = try #require(allowed[entity.name], "unexpected entity \(entity.name)")
            let names = Set(entity.storedProperties.map { $0.name })
            #expect(names.isSubset(of: permitted), "\(entity.name) stores \(names)")
            #expect(!names.isEmpty)
        }
    }

    @Test func noRelationships() {
        for entity in Records.schema.entities {
            #expect(entity.relationships.isEmpty, "\(entity.name) has relationships")
        }
    }

    /// Names alone were not a guard: swapping `personaID` from `Data` to
    /// `String` passed the allowlist and would have refused to open every store
    /// already shipped. Pin the types too.
    @Test func storedPropertyTypesArePinned() throws {
        let expected: [String: [String: String]] = [
            "OwnerRecord": ["blob": "Data"],
            "PersonRecord": ["personaID": "Data", "updatedAt": "Date", "sealed": "Data"],
        ]
        for entity in Records.schema.entities {
            let want = try #require(expected[entity.name])
            for property in entity.storedProperties {
                guard let attribute = property as? Schema.Attribute else { continue }
                let got = String(describing: attribute.valueType)
                let wanted = try #require(want[attribute.name], "unexpected \(entity.name).\(attribute.name)")
                #expect(got == wanted, "\(entity.name).\(attribute.name) is \(got), shipped as \(wanted)")
            }
        }
    }

    /// V1 is what 1.0.0 wrote, so it is frozen. If this number moves without a
    /// migration stage beside it, stores on real phones stop opening.
    @Test func versionOneIsFrozen() {
        #expect(RecordsV1.versionIdentifier == Schema.Version(1, 0, 0))
        #expect(RecordsMigration.schemas.count == 1)
        #expect(RecordsMigration.stages.isEmpty)
    }

    /// The reason for landing the plan now: 1.0.0 wrote its stores with a bare
    /// `Schema([...])` and no migration plan, so they carry no version to
    /// migrate from. This opens such a store with the versioned schema and
    /// reads the row back — the thing that must not break when 1.0.1 lands on a
    /// phone that already ran 1.0.0.
    @Test func aStoreWrittenWithoutAPlanStillOpens() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("schema-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Hatband.store")
        let id = Data([1, 2, 3, 4, 5, 6, 7, 8])

        do {  // 1.0.0: unversioned schema, no migration plan.
            let legacy = Schema([OwnerRecord.self, PersonRecord.self])
            let configuration = ModelConfiguration("Hatband", schema: legacy, url: url,
                                                   allowsSave: true, cloudKitDatabase: .none)
            let container = try ModelContainer(for: legacy, configurations: configuration)
            container.mainContext.insert(
                PersonRecord(personaID: id, updatedAt: Date(timeIntervalSince1970: 1), sealed: Data([9])))
            try container.mainContext.save()
        }

        do {  // 1.0.1: versioned schema and a plan, same file.
            let configuration = ModelConfiguration("Hatband", schema: Records.schema, url: url,
                                                   allowsSave: true, cloudKitDatabase: .none)
            let container = try ModelContainer(for: Records.schema, migrationPlan: RecordsMigration.self,
                                               configurations: configuration)
            let rows = try container.mainContext.fetch(FetchDescriptor<PersonRecord>())
            #expect(rows.count == 1, "the row 1.0.0 wrote did not survive")
            #expect(rows.first?.personaID == id)
            #expect(rows.first?.sealed == Data([9]))
        }
    }
}
