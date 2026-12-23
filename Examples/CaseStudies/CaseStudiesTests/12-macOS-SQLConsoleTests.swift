#if os(macOS)
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct SQLConsoleTests {
        @Test func runsTheExamples() async throws {
            try await withDatabaseWriter { _ in
                let model = SQLConsoleModel()
                await model.runButtonTapped()
                #expect(model.errorMessage == nil)
                #expect(model.result.columns == ["name", "name", "meters"])
                #expect(model.result.lines.count == 28)
                await model.exampleChosen(.systems)
                #expect(model.result.lines.count == 8)
                #expect(model.result.lines[0].values[0] == "Plaça de Catalunya")
                #expect(model.result.lines[0].values[1].hasPrefix("430605.306"))
                #expect(model.result.lines[0].values[2].hasPrefix("4582051.505"))
            }
        }

        @Test func showsAGeometryAsGeoJSON() async throws {
            try await withDatabaseWriter { _ in
                let model = SQLConsoleModel()
                model.sql = "SELECT location, x'0102', NULL, 1, 2.5 FROM places WHERE id = 1"
                await model.runButtonTapped()
                #expect(
                    model.result.lines.map(\.values) == [
                        [
                            #"{"type":"Point","coordinates":[2.17,41.387]}"#,
                            "2 bytes", "NULL", "1", "2.5",
                        ]
                    ]
                )
            }
        }

        @Test func cannotWrite() async throws {
            try await withDatabaseWriter { database in
                let model = SQLConsoleModel()
                await model.exampleChosen(.delete)
                let count = try await database.read { db in try Place.fetchCount(db) }
                #expect(count == 8)
                #expect(model.errorMessage == "attempt to write a readonly database")
            }
        }

        @Test func showsAMistake() async throws {
            try await withDatabaseWriter { _ in
                let model = SQLConsoleModel()
                model.sql = "SELECT nme FROM places"
                await model.runButtonTapped()
                #expect(model.errorMessage == "no such column: nme")
                #expect(model.result.lines.isEmpty)
                model.sql = "SELECT 1"
                await model.runButtonTapped()
                #expect(model.errorMessage == nil)
            }
        }

        @Test func seesTheChangesOfTheApp() async throws {
            try await withDatabaseWriter { database in
                let model = SQLConsoleModel()
                model.sql = "SELECT count(*) FROM places"
                await model.runButtonTapped()
                #expect(model.result.lines.first?.values == ["8"])
                try await database.write { db in try Place.find(1).delete().execute(db) }
                await model.runButtonTapped()
                #expect(model.result.lines.first?.values == ["7"])
            }
        }
    }
#endif
