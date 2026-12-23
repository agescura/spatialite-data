#if StrictDecoding
import GRDB
import SQLiteData
import Testing

// Only runs with 'swift test --traits StrictDecoding'.
struct StrictDecodingTests {
    @Test func theTraitReachesSQLiteData() throws {
        let database = try DatabaseQueue()

        #expect(throws: (any Error).self) {
            try database.read { db in
                try #sql("SELECT 'abc'", as: Int.self).fetchOne(db)
            }
        }
    }
}
#endif
