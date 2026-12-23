import SpatiaLiteData
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to set up a database that can store and query geometries.

    Use the picker to change how the database is opened, and the toggle to create the spatial \
    metadata. The versions show that SpatiaLite is installed, and they are the same either way. \
    The metadata is only ready when the toggle is on.

    To accomplish this, `installSpatiaLite()` adds SpatiaLite to every connection that a \
    configuration opens, and `SpatialDatabase` does it for you. `initializeSpatialMetadata()` then \
    creates the tables that SpatiaLite needs before you add a geometry column.
    """

struct DatabaseSetup: Equatable {
    var opening = Opening.configuration
    var createsMetadata = false

    enum Opening: String, CaseIterable {
        case configuration = "Configuration"
        case spatialDatabase = "SpatialDatabase"
    }

    func openDatabase() async throws -> any DatabaseWriter {
        let database: any DatabaseWriter
        switch opening {
        case .configuration:
            var configuration = Configuration()
            configuration.installSpatiaLite()
            database = try DatabaseQueue(configuration: configuration)
        case .spatialDatabase:
            database = try SpatialDatabase(path: ":memory:").writer
        }

        if createsMetadata {
            try await database.write { db in
                try db.initializeSpatialMetadata()
            }
        }
        return database
    }
}

@Selection
struct SpatialStatus: Equatable {
    let spatiaLite: String
    let geos: String
    let proj: String
    let metadata: Int

    static var current: some Statement<SpatialStatus> {
        #sql(
            """
            SELECT spatialite_version(), geos_version(), proj_version(), CheckSpatialMetaData()
            """,
            as: SpatialStatus.self
        )
    }
}

struct SetupView: View {
    @State private var setup = DatabaseSetup()
    @FetchOne private var status: SpatialStatus?

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Open with", selection: $setup.opening) {
                    ForEach(DatabaseSetup.Opening.allCases, id: \.self) { opening in
                        Text(opening.rawValue)
                    }
                }
                Toggle("Create the metadata", isOn: $setup.createsMetadata)
            }
            if let status {
                Section("Status") {
                    LabeledContent("SpatiaLite", value: status.spatiaLite)
                    LabeledContent("GEOS", value: status.geos)
                    LabeledContent("PROJ", value: status.proj)
                    LabeledContent("Metadata", value: status.metadata == 3 ? "Ready" : "Missing")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Database setup")
        .task(id: setup) { await setupChanged() }
    }

    private func setupChanged() async {
        await withErrorReporting {
            _ = try await $status.load(SpatialStatus.current, database: setup.openDatabase())
        }
    }
}

#Preview {
    NavigationStack {
        SetupView()
    }
}
