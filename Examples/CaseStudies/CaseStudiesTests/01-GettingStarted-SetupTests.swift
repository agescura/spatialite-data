import SQLiteData
import Testing

@testable import CaseStudies

struct SetupTests {
    @Test(arguments: DatabaseSetup.Opening.allCases)
    func installsSpatiaLite(opening: DatabaseSetup.Opening) async throws {
        let status = try await status(DatabaseSetup(opening: opening))
        #expect(
            status
                == SpatialStatus(
                    spatiaLite: "5.1.0",
                    geos: "3.13.1-CAPI-1.19.2",
                    proj: "Rel. 9.5.1, December 1st, 2024",
                    metadata: 0
                )
        )
    }

    @Test(arguments: DatabaseSetup.Opening.allCases)
    func createsTheMetadata(opening: DatabaseSetup.Opening) async throws {
        let status = try await status(DatabaseSetup(opening: opening, createsMetadata: true))
        #expect(status?.metadata == 3)
    }

    private func status(_ setup: DatabaseSetup) async throws -> SpatialStatus? {
        try await setup.openDatabase().read { db in
            try SpatialStatus.current.fetchOne(db)
        }
    }
}
