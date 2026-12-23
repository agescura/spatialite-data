#if os(visionOS)
    import RealityKit
    import SpatiaLiteQueries
    import SQLiteData
    import Testing

    @testable import CaseStudies

    struct TrackReliefTests {
        @Test func movesTheHikeToTheOrigin() throws {
            try withDatabase { db in
                let path = try #require(try Hike.simplifiedPath(id: 1, tolerance: 0).fetchOne(db))
                let track = TrackRelief(path)
                let points = track.lines.joined()
                let xs = points.map(\.x)
                let zs = points.map(\.z)
                #expect(track.lines.map(\.count) == [3, 4])
                #expect(points.map(\.y) == [120, 135, 182, 160, 150, 190, 262])
                #expect(abs(xs.min()! + xs.max()!) < 0.01)
                #expect(abs(zs.min()! + zs.max()!) < 0.01)
                // The hike ends in the north, which is at the back.
                #expect(track.lines[1][3].z < track.lines[0][0].z)
                #expect(abs(track.width - 1_118) < 1)
            }
        }

        @Test func keepsTheDistances() throws {
            try withDatabase { db in
                let path = try #require(try Hike.projectedPath(id: 2).fetchOne(db))
                let line = try #require(TrackRelief(path).lines.first)
                let meters = zip(line, line.dropFirst())
                    .map { start, end in length(SIMD2(end.x - start.x, end.z - start.z)) }
                    .reduce(0, +)
                #expect(abs(Double(meters) - ElevationProfile(path).meters) < 0.1)
            }
        }

        @Test func simplifiesAndKeepsTheElevation() throws {
            try withDatabase { db in
                let elevations = try [0.0, 30, 100, 400].map { tolerance in
                    try Hike.simplifiedPath(id: 2, tolerance: tolerance).fetchOne(db)?
                        .coordinates.joined().map(\.elevation)
                }
                #expect(elevations[0] == [45, 80, 120, 173, 90, 15])
                #expect(elevations[1] == [45, 80, 120, 173, 15])
                #expect(elevations[2] == [45, 120, 173, 15])
                #expect(elevations[3] == [45, 173, 15])
            }
        }

        @Test func drawsAWall() throws {
            let ribbon = MeshDescriptor(ribbon: [[0, 10, 0], [100, 20, 0], [100, 5, -50]])
            let mesh = try MeshResource.generate(from: [ribbon])
            #expect(ribbon.positions.count == 8)
            #expect(length(mesh.bounds.min - [0, 0, -50]) < 0.001)
            #expect(length(mesh.bounds.max - [100, 20, 0]) < 0.001)
        }

        @Test func generatesTheSQLInTheComment() {
            #expect(
                Hike.simplifiedPath(id: 2, tolerance: 100).query.debugDescription == """
                    SELECT CastToMulti(ST_SimplifyPreserveTopology(\
                    ST_Transform("hikes"."path", 25831), 100.0))
                    FROM "hikes"
                    WHERE (("hikes"."id") = (2))
                    """
            )
        }
    }
#endif
