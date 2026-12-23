import Dependencies
import SQLiteData
import Testing

@testable import CaseStudies

struct NearbyTests {
    @Test(
        arguments: [
            (250.0, ["Plaça de Catalunya"]),
            (500, ["Plaça de Catalunya", "Palau de la Música"]),
            (
                1_000,
                [
                    "Plaça de Catalunya", "Palau de la Música", "La Boqueria", "Catedral",
                    "Casa Batlló",
                ]
            ),
        ] as [(Double, Set<String>)]
    )
    func placesInsideTheRadius(meters: Double, names: Set<String>) throws {
        let places = try nearby(.catalunya, meters: meters)
        #expect(Set(places.map(\.name)) == names)
    }

    @Test func closestFirst() throws {
        let distances = try nearby(.catalunya, meters: 1_000).map(\.distance)
        #expect(distances == distances.sorted())
        #expect(distances.first == 0)
    }

    private func nearby(_ center: Center, meters: Double) throws -> [NearbyPlace] {
        try withDependencies {
            try $0.bootstrapDatabase()
        } operation: {
            @Dependency(\.defaultDatabase) var database
            return try database.read { db in
                try Place.nearby(center.coordinate, meters: meters).fetchAll(db)
            }
        }
    }
}
