import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to remove what an app does not need any more: a spatial index, a \
    geometry column, a table or a network of streets.

    Use the picker to choose what to remove, and the toggle to do it with only one line of SQL. The \
    list shows what the database had, and what is still there. With only SQL, there are tables and \
    triggers left that nobody uses, and SpatiaLite does not know that something is missing. That is \
    why the places cannot be saved again. This database is in the memory, so nothing of the app is \
    lost.

    To accomplish this, `dropSpatialIndex(of:in:)`, `dropGeometryColumn(_:from:)` and \
    `dropSpatialTable(_:)` remove everything that SpatiaLite made, and `drop()` does it with a \
    network. Call them in a migration. The first three take names, because the type of the table may \
    have already lost the property.
    """

struct DatabaseRemoval: Hashable {
    var thing = Thing.column
    var isOnlySQL = false

    enum Thing: String, CaseIterable {
        case index = "The spatial index"
        case column = "The geometry column"
        case table = "The table"
        case network = "The network"
    }

    struct Result: Equatable {
        var objects: [DatabaseObject]
        var left: [DatabaseObject]
        var canBeMadeAgain: Bool
    }

    func result() async throws -> Result {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        let objects = try await database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try thing.make(db)
            return try thing.objects.fetchAll(db)
        }
        let left = try await database.write { db in
            if isOnlySQL {
                try #sql("\(raw: thing.onlySQL)").execute(db)
            } else {
                try thing.remove(db)
            }
            return try thing.objects.fetchAll(db)
        }
        let canBeMadeAgain = (try? await database.write { try thing.makeAgain($0) }) != nil
        return Result(objects: objects, left: left, canBeMadeAgain: canBeMadeAgain)
    }
}

extension DatabaseRemoval.Thing {
    /// The table of "Store geometries", or the network of "Find a route".
    func make(_ db: Database) throws {
        switch self {
        case .index, .column, .table:
            try SavedPlace.createTable(db)
        case .network:
            try Corner.createTable(db)
            try Street.createTable(db)
            try Street.createNetwork(db)
        }
    }

    // The SQL that removes the network. The 1 says that it is not an error if there is none:
    //
    // SELECT DropTable(NULL, 'routing_streets_network', 1)
    //   + DropTable(NULL, 'routing_streets_network_data', 1) > 0
    func remove(_ db: Database) throws {
        switch self {
        case .index: try db.dropSpatialIndex(of: "location", in: "savedPlaces")
        case .column: try db.dropGeometryColumn("location", from: "savedPlaces")
        case .table: try db.dropSpatialTable("savedPlaces")
        case .network: _ = try Street.network.drop().fetchOne(db)
        }
    }

    /// What is not enough.
    var onlySQL: String {
        switch self {
        case .index: #"DROP TABLE "idx_savedPlaces_location""#
        case .column: #"ALTER TABLE "savedPlaces" DROP COLUMN "location""#
        case .table: #"DROP TABLE "savedPlaces""#
        case .network: #"DROP TABLE "routing_streets_network""#
        }
    }

    /// A later version of the app wants it back, and uses it.
    func makeAgain(_ db: Database) throws {
        switch self {
        case .index:
            _ = try SavedPlace.createSpatialIndex(\.location).fetchOne(db)
        case .column:
            _ = try SavedPlace.addGeometryColumn(\.location).fetchOne(db)
            _ = try SavedPlace.createSpatialIndex(\.location).fetchOne(db)
        case .table:
            try SavedPlace.createTable(db)
        case .network:
            return try Street.createNetwork(db)
        }
        try SavedPlace.save(.parkGuell).execute(db)
    }

    // The SQL for a table:
    //
    // SELECT "name", "type" FROM "sqlite_master"
    // WHERE "name" LIKE '%savedPlaces%' ORDER BY "type", "name"
    var objects: SQLQueryExpression<DatabaseObject> {
        let names = self == .network ? "routing_streets%" : "%savedPlaces%"
        return #sql(
            """
            SELECT "name", "type" FROM "sqlite_master"
            WHERE "name" LIKE \(bind: names) ORDER BY "type", "name"
            """
        )
    }
}

/// A table or a trigger.
@Selection
struct DatabaseObject: Hashable {
    let name: String
    let type: String
}

struct RemovingView: View {
    @State private var removal = DatabaseRemoval()
    @State private var result: DatabaseRemoval.Result?

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Remove", selection: $removal.thing) {
                    ForEach(DatabaseRemoval.Thing.allCases, id: \.self) { thing in
                        Text(thing.rawValue)
                    }
                }
                Toggle("With only SQL", isOn: $removal.isOnlySQL)
                if removal.isOnlySQL {
                    Text(removal.thing.onlySQL)
                        .font(.caption.monospaced())
                }
                if let result {
                    LabeledContent("Make it again", value: result.canBeMadeAgain ? "It works" : "It fails")
                }
            }
            if let result {
                section("Removed", objects: result.objects.filter { !result.left.contains($0) })
                section("Still there", objects: result.left)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Remove geometries")
        .task(id: removal) { await removalChanged() }
    }

    private func section(_ title: String, objects: [DatabaseObject]) -> some View {
        Section(title) {
            if objects.isEmpty {
                Text("Nothing")
                    .foregroundStyle(.secondary)
            }
            ForEach(objects, id: \.self) { object in
                LabeledContent(object.name, value: object.type)
            }
        }
    }

    private func removalChanged() async {
        await withErrorReporting {
            result = try await removal.result()
        }
    }
}

#Preview {
    NavigationStack {
        RemovingView()
    }
}
