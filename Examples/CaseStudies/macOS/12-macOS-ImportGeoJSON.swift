#if os(macOS)
    import AppKit
    import Dependencies
    import Foundation
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI
    import UniformTypeIdentifiers

    private let readMe = """
        This case study demonstrates how to import GeoJSON files, with any mix of points, lines and \
        areas, and how to sort them by a measure.

        Drag files to the window, open them with the button, or import the sample. Every shape is a \
        row of the table. Click a header to sort by name, length or area. The context menu of a row \
        copies its shape as GeoJSON or deletes it. If a file has a shape that cannot be read, nothing \
        of that file is imported.

        To accomplish this, the file is divided into features in Swift, because `fromGeoJSON(_:)` \
        reads their shapes but not their names. The column stores a `GeometryCollection`, where any shape \
        fits. `length()` and `area()` are only for lines and for areas, so here they are written with \
        `#sql`. The area is measured in a projection that keeps the areas all over the world, the \
        6933. The database does the sorting, and not the table.
        """

    @Table
    struct ImportedShape: Identifiable, Equatable {
        let id: Int
        var name = ""
        var shape: Geometry<GeometryCollection>
    }

    extension ImportedShape {
        static func createTable(_ db: Database) throws {
            try #sql(
                """
                CREATE TABLE "importedShapes" (
                    "id" INTEGER PRIMARY KEY NOT NULL,
                    "name" TEXT NOT NULL DEFAULT ''
                )
                """
            )
            .execute(db)
            // The 1 at the end means that a shape cannot be NULL.
            _ = try #sql(
                """
                SELECT AddGeometryColumn(
                    'importedShapes', 'shape', 4326, 'GEOMETRYCOLLECTION', 'XY', 1
                )
                """,
                as: Bool.self
            )
            .fetchOne(db)
        }

        // The SQL, where '…' is the geometry of a feature:
        //
        // INSERT INTO "importedShapes"
        // ("name", "shape")
        // VALUES
        // ('A park', CastToXY(CastToGeometryCollection(SetSRID(GeomFromGeoJSON('…'), 4326))))
        static func importing(_ feature: GeoJSONFeature) -> InsertOf<ImportedShape> {
            let shape = Geometry<GeometryCollection>.fromGeoJSON(feature.geometry)
            return ImportedShape.insert {
                ($0.name, $0.shape)
            } values: {
                (feature.name, #sql("CastToXY(\(shape))", as: Geometry<GeometryCollection>.self))
            }
        }
    }

    @Selection
    struct MeasuredShape: Identifiable, Equatable {
        let id: Int
        let name: String
        let length: Double
        let area: Double
    }

    extension ImportedShape {
        // The SQL when the largest one goes first:
        //
        // SELECT "importedShapes"."id" AS "id", "importedShapes"."name" AS "name",
        //   ST_Length("importedShapes"."shape", 1) AS "length",
        //   ST_Area(ST_Transform("importedShapes"."shape", 6933)) AS "area"
        // FROM "importedShapes"
        // ORDER BY "area" DESC, "id"
        static func measured(
            by order: KeyPathComparator<MeasuredShape>
        ) -> Select<MeasuredShape, ImportedShape, ()> {
            let column: QueryFragment =
                switch order.keyPath {
                case \MeasuredShape.length: "\(quote: "length")"
                case \MeasuredShape.area: "\(quote: "area")"
                default: "\(quote: "name")"
                }
            let direction: QueryFragment = order.order == .forward ? "ASC" : "DESC"
            return
                ImportedShape
                .order { _ in SQLQueryExpression("\(column) \(direction), \(quote: "id")") }
                .select {
                    MeasuredShape.Columns(
                        id: $0.id,
                        name: $0.name,
                        length: #sql("ST_Length(\($0.shape), 1)"),
                        area: #sql("ST_Area(ST_Transform(\($0.shape), 6933))")
                    )
                }
        }
    }

    struct GeoJSONFeature: Equatable {
        var name: String
        var geometry: String
    }

    extension GeoJSONFeature {
        /// A file has a collection of features, a feature, or only a geometry.
        static func reading(_ data: Data) throws -> [GeoJSONFeature] {
            guard
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let type = object["type"] as? String
            else { throw ImportError.notGeoJSON }

            let features =
                switch type {
                case "FeatureCollection": object["features"] as? [[String: Any]] ?? []
                case "Feature": [object]
                default: [["geometry": object]]
                }
            return try features.enumerated().compactMap { index, feature in
                // A feature without a place is valid, but there is nothing to import.
                guard let geometry = feature["geometry"] as? [String: Any] else { return nil }
                let properties = feature["properties"] as? [String: Any]
                return GeoJSONFeature(
                    name: properties?["name"] as? String ?? "Shape \(index + 1)",
                    geometry: String(
                        decoding: try JSONSerialization.data(withJSONObject: geometry),
                        as: UTF8.self
                    )
                )
            }
        }

        static let sample = """
            {
              "type": "FeatureCollection",
              "features": [
                {
                  "type": "Feature",
                  "properties": { "name": "Barceloneta beach" },
                  "geometry": {
                    "type": "LineString",
                    "coordinates": [[2.1893, 41.3751], [2.1925, 41.3792], [2.1969, 41.3843]]
                  }
                },
                {
                  "type": "Feature",
                  "properties": { "name": "Parc de la Ciutadella" },
                  "geometry": {
                    "type": "Polygon",
                    "coordinates": [[
                      [2.1826, 41.3885], [2.1870, 41.3853], [2.1905, 41.3874],
                      [2.1852, 41.3919], [2.1826, 41.3885]
                    ]]
                  }
                },
                {
                  "type": "Feature",
                  "properties": { "name": "Metro stations" },
                  "geometry": {
                    "type": "MultiPoint",
                    "coordinates": [[2.1700, 41.3870], [2.1825, 41.3895]]
                  }
                }
              ]
            }
            """
    }

    enum ImportError: LocalizedError {
        case notGeoJSON
        case unreadableShape(name: String)

        var errorDescription: String? {
            switch self {
            case .notGeoJSON: "This file is not GeoJSON."
            case .unreadableShape(let name): "“\(name)” cannot be read, so nothing was imported."
            }
        }
    }

    @Observable
    final class ImportGeoJSONModel {
        var isImporterPresented = false
        var order = [KeyPathComparator(\MeasuredShape.name)]
        private(set) var message = "Drag GeoJSON files here."

        @ObservationIgnored @FetchAll var shapes: [MeasuredShape]
        @ObservationIgnored @Dependency(\.defaultDatabase) private var database

        func orderChanged() async {
            guard let order = order.first else { return }
            await withErrorReporting {
                _ = try await $shapes.load(ImportedShape.measured(by: order))
            }
        }

        func openButtonTapped() {
            isImporterPresented = true
        }

        func sampleButtonTapped() async {
            await importShapes { try GeoJSONFeature.reading(Data(GeoJSONFeature.sample.utf8)) }
        }

        func filesChosen(_ urls: [URL]) async {
            for url in urls {
                await importShapes {
                    // The app can only read the files that you choose, and only between these two calls.
                    let isAccessing = url.startAccessingSecurityScopedResource()
                    defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
                    return try GeoJSONFeature.reading(Data(contentsOf: url))
                }
            }
        }

        func copyButtonTapped(_ ids: Set<MeasuredShape.ID>) async {
            await withErrorReporting {
                let shapes = try await database.read { db in
                    try ImportedShape.where { $0.id.in(ids) }.select { $0.shape.geoJSON() }.fetchAll(db)
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(shapes.joined(separator: "\n"), forType: .string)
            }
        }

        func deleteButtonTapped(_ ids: Set<MeasuredShape.ID>) async {
            await withErrorReporting {
                try await database.write { db in
                    try ImportedShape.where { $0.id.in(ids) }.delete().execute(db)
                }
            }
        }

        private func importShapes(from features: () throws -> [GeoJSONFeature]) async {
            do {
                let features = try features()
                // Everything is one transaction: with an error in the middle, no shape is saved.
                try await database.write { db in
                    for feature in features {
                        do {
                            try ImportedShape.importing(feature).execute(db)
                        } catch let error as DatabaseError
                            where error.resultCode == .SQLITE_CONSTRAINT
                        {
                            throw ImportError.unreadableShape(name: feature.name)
                        }
                    }
                }
                message = "\(features.count) shapes imported."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    struct ImportGeoJSONView: View {
        @State private var model = ImportGeoJSONModel()

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                AboutView(readMe: readMe)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
                Table(model.shapes, sortOrder: $model.order) {
                    TableColumn("Name", value: \.name)
                    TableColumn("Length", value: \.length) { shape in
                        Text(shape.length == 0 ? "–" : "\(Int(shape.length.rounded())) m")
                    }
                    TableColumn("Area", value: \.area) { shape in
                        Text(shape.area == 0 ? "–" : "\(Int(shape.area.rounded())) m²")
                    }
                }
                .contextMenu(forSelectionType: MeasuredShape.ID.self) { ids in
                    if !ids.isEmpty {
                        Button("Copy as GeoJSON") { Task { await model.copyButtonTapped(ids) } }
                        Button("Delete", role: .destructive) {
                            Task { await model.deleteButtonTapped(ids) }
                        }
                    }
                }
                Text(model.message)
                    .foregroundStyle(.secondary)
                    .padding()
            }
            .dropDestination(for: URL.self) { urls, _ in
                Task { await model.filesChosen(urls) }
                return true
            }
            .fileImporter(
                isPresented: $model.isImporterPresented,
                allowedContentTypes: [.geoJSON, .json],
                allowsMultipleSelection: true
            ) { result in
                withErrorReporting {
                    let urls = try result.get()
                    Task { await model.filesChosen(urls) }
                }
            }
            .toolbar {
                Button("Import a sample") { Task { await model.sampleButtonTapped() } }
                Button("Open…") { model.openButtonTapped() }
                    .keyboardShortcut("o")
            }
            .navigationTitle("Import GeoJSON files")
            .task(id: model.order) { await model.orderChanged() }
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            ImportGeoJSONView()
        }
    }
#endif
