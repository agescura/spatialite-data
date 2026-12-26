#if os(macOS)
    import Dependencies
    import Foundation
    import class GRDB.Row
    import struct GRDB.DatabaseValue
    import SpatiaLiteData
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to run any SQL on the database of the app, without the \
        danger of changing it.

        Choose an example or write a query, and press Command-Return. The table shows the result, \
        with the geometries as GeoJSON instead of bytes. If the SQL has a mistake, the message of \
        SQLite appears. The last example tries to delete the places, and it fails.

        To accomplish this, `SpatialDatabase` opens the same file for a second time, with a \
        configuration that is read-only. It installs SpatiaLite too, so all of its functions work. \
        The columns of a query are not known until it runs, so the rows are read one value at a time, \
        and `Geometry(spatiaLiteBlob:)` tries to read each group of bytes as a shape.
        """

    enum SQLExample: String, CaseIterable, Identifiable {
        case distances = "Distances between places"
        case areas = "Area of the districts"
        case systems = "Coordinates in meters"
        case delete = "Delete the places"

        var id: Self { self }

        var sql: String {
            switch self {
            case .distances:
                """
                SELECT a.name, b.name, round(ST_Distance(a.location, b.location, 1)) AS meters
                FROM places a JOIN places b ON a.id < b.id
                ORDER BY meters
                """
            case .areas:
                """
                SELECT name, round(ST_Area(ST_Transform(boundary, 32631)) / 10000) AS hectares, boundary
                FROM districts
                """
            case .systems:
                """
                SELECT name, ST_X(meters) AS x, ST_Y(meters) AS y
                FROM (SELECT name, ST_Transform(location, 32631) AS meters FROM places)
                """
            case .delete:
                "DELETE FROM places"
            }
        }
    }

    nonisolated struct SQLResult: Equatable {
        struct Line: Identifiable, Equatable {
            let id: Int
            let values: [String]
        }

        var columns: [String] = []
        var lines: [Line] = []
    }

    nonisolated extension SQLResult {
        /// Runs one statement, and reads its first thousand rows.
        init(sql: String, in db: Database) throws {
            let statement = try db.makeStatement(sql: sql)
            let rows = try Row.fetchCursor(statement)
            columns = statement.columnNames
            while lines.count < 1_000, let row = try rows.next() {
                lines.append(Line(id: lines.count, values: row.databaseValues.map(Self.text)))
            }
        }

        private static func text(_ value: DatabaseValue) -> String {
            switch value.storage {
            case .null: "NULL"
            case .int64(let number): "\(number)"
            case .double(let number): "\(number)"
            case .string(let text): text
            case .blob(let data): geoJSON([UInt8](data)) ?? "\(data.count) bytes"
            }
        }

        private static func geoJSON(_ bytes: [UInt8]) -> String? {
            func read<Shape: GeometryShape>(_ shape: Shape.Type) -> String? {
                try? Geometry<Shape>(spatiaLiteBlob: bytes).geoJSONString()
            }
            let shapes: [any GeometryShape.Type] = [
                SpatiaLiteQueries.Point.self, PointZ.self, MultiPoint.self, MultiPointZ.self,
                LineString.self, LineStringZ.self, MultiLineString.self, MultiLineStringZ.self,
                SpatiaLiteQueries.Polygon.self, PolygonZ.self, MultiPolygon.self, MultiPolygonZ.self,
                GeometryCollection.self,
            ]
            return shapes.lazy.compactMap { read($0) }.first
        }
    }

    @Observable
    final class SQLConsoleModel {
        var sql = SQLExample.distances.sql
        private(set) var result = SQLResult()
        private(set) var errorMessage: String?

        @ObservationIgnored @Dependency(\.defaultDatabase) private var database
        @ObservationIgnored private var console: SpatialDatabase?

        init() {
            // Without this, `TextEditor` changes ' and -- for characters that are not SQL.
            for key in ["NSAutomaticQuoteSubstitutionEnabled", "NSAutomaticDashSubstitutionEnabled"] {
                UserDefaults.standard.set(false, forKey: key)
            }
        }

        func exampleChosen(_ example: SQLExample) async {
            sql = example.sql
            await runButtonTapped()
        }

        func runButtonTapped() async {
            do {
                let console = try console ?? openConsole()
                self.console = console
                result = try await Self.run(sql, in: console)
                errorMessage = nil
            } catch {
                result = SQLResult()
                errorMessage = (error as? DatabaseError)?.message ?? error.localizedDescription
            }
        }

        private func openConsole() throws -> SpatialDatabase {
            var configuration = Configuration()
            configuration.readonly = true
            return try SpatialDatabase(path: database.path, configuration: configuration)
        }

        /// A query can take long, so it does not run in the main actor.
        @concurrent
        nonisolated private static func run(
            _ sql: String,
            in console: SpatialDatabase
        ) async throws -> SQLResult {
            try console.read { db in
                try SQLResult(sql: sql, in: db)
            }
        }
    }

    struct SQLConsoleView: View {
        @State private var model = SQLConsoleModel()

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                AboutView(readMe: readMe)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
                TextEditor(text: $model.sql)
                    .font(.body.monospaced())
                    .frame(height: 120)
                    .padding(.horizontal, 10)
                Table(model.result.lines) {
                    TableColumnForEach(Array(model.result.columns.enumerated()), id: \.offset) { column in
                        TableColumn(column.element) { line in
                            Text(line.values[column.offset])
                                .textSelection(.enabled)
                        }
                    }
                }
                // A table does not change its columns after it appears.
                .id(model.result.columns)
                Group {
                    if let errorMessage = model.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    } else {
                        Text("^[\(model.result.lines.count) row](inflect: true)")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .toolbar {
                Menu("Examples") {
                    ForEach(SQLExample.allCases) { example in
                        Button(example.rawValue) { Task { await model.exampleChosen(example) } }
                    }
                }
                Button("Run", systemImage: "play") { Task { await model.runButtonTapped() } }
                    .keyboardShortcut(.return)
            }
            .navigationTitle("SQL console")
            .task { await model.runButtonTapped() }
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            SQLConsoleView()
        }
    }
#endif
