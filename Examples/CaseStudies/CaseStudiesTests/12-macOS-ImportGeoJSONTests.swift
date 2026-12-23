#if os(macOS)
    import Foundation
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct ImportGeoJSONTests {
        @Test func importsAFile() async throws {
            try await withDatabaseWriter { _ in
                let model = ImportGeoJSONModel()
                try await withFile(GeoJSONFeature.sample) { file in
                    await model.filesChosen([file])
                    await model.orderChanged()
                }
                #expect(model.message == "3 shapes imported.")
                #expect(
                    model.shapes.map(\.name) == [
                        "Barceloneta beach", "Metro stations", "Parc de la Ciutadella",
                    ]
                )
                #expect(model.shapes.map { Int($0.length.rounded()) } == [1_204, 0, 0])
                #expect(model.shapes.map { Int($0.area.rounded()) } == [0, 0, 232_970])
            }
        }

        @Test func sortsInTheDatabase() async throws {
            try await withDatabaseWriter { database in
                let model = ImportGeoJSONModel()
                await model.sampleButtonTapped()
                model.order = [KeyPathComparator(\.length, order: .reverse)]
                await model.orderChanged()
                #expect(model.shapes.first?.name == "Barceloneta beach")
                model.order = [KeyPathComparator(\.area, order: .reverse)]
                await model.orderChanged()
                #expect(model.shapes.first?.name == "Parc de la Ciutadella")
            }
        }

        @Test func doesNotImportAFileWithAnUnreadableShape() async throws {
            try await withDatabaseWriter { database in
                let model = ImportGeoJSONModel()
                try await withFile(
                    """
                    {"type":"FeatureCollection","features":[\
                    {"type":"Feature","properties":{"name":"Good"},\
                    "geometry":{"type":"Point","coordinates":[2.17,41.387]}},\
                    {"type":"Feature","properties":{"name":"Bad"},\
                    "geometry":{"type":"Circle","coordinates":[2.17,41.387]}}]}
                    """
                ) { file in
                    await model.filesChosen([file])
                }
                let count = try await database.read { db in try ImportedShape.fetchCount(db) }
                #expect(count == 0)
                #expect(model.message == "“Bad” cannot be read, so nothing was imported.")
            }
        }

        @Test func doesNotImportOtherFiles() async throws {
            try await withDatabaseWriter { _ in
                let model = ImportGeoJSONModel()
                try await withFile("name,latitude,longitude") { file in
                    await model.filesChosen([file])
                }
                #expect(model.message == "This file is not GeoJSON.")
            }
        }

        @Test func readsFeaturesAndGeometries() throws {
            let point = #"{"type":"Point","coordinates":[2.5,41.5,120]}"#
            let texts = [
                point,
                #"{"type":"Feature","properties":null,"geometry":\#(point)}"#,
                #"{"type":"Feature","properties":{"name":"Nowhere"},"geometry":null}"#,
            ]
            let features = try texts.map { try GeoJSONFeature.reading(Data($0.utf8)) }
            #expect(features.map(\.count) == [1, 1, 0])
            #expect(features[1][0].name == "Shape 1")
            let shape = try withDatabaseWriter { database in
                try database.write { db in
                    try ImportedShape.importing(features[1][0]).execute(db)
                    return try ImportedShape.fetchOne(db)?.shape
                }
            }
            // The column has no elevation.
            #expect(
                shape?.coordinates == [.point(Coordinate(latitude: 41.5, longitude: 2.5))]
            )
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                ImportedShape.importing(GeoJSONFeature(name: "A park", geometry: "…"))
                    .query.debugDescription == """
                    INSERT INTO "importedShapes"
                    ("name", "shape")
                    VALUES
                    ('A park', CastToXY(CastToGeometryCollection(SetSRID(GeomFromGeoJSON('…'), 4326))))
                    """
            )
            #expect(
                ImportedShape.measured(by: KeyPathComparator(\.area, order: .reverse))
                    .query.debugDescription == """
                    SELECT "importedShapes"."id" AS "id", "importedShapes"."name" AS "name", \
                    ST_Length("importedShapes"."shape", 1) AS "length", \
                    ST_Area(ST_Transform("importedShapes"."shape", 6933)) AS "area"
                    FROM "importedShapes"
                    ORDER BY "area" DESC, "id"
                    """
            )
        }

        private func withFile(_ text: String, _ operation: (URL) async throws -> Void) async throws {
            let file = URL.temporaryDirectory.appending(path: "\(UUID()).geojson")
            try Data(text.utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            try await operation(file)
        }
    }
#endif
