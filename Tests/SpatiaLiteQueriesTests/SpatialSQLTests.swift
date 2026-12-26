#if canImport(InlineSnapshotTesting)
import InlineSnapshotTesting
import SpatiaLiteQueries
import StructuredQueries
import StructuredQueriesTestSupport
import Testing

@Table struct Track: Identifiable, Equatable {
    let id: Int
    var name = ""
    var geometry: Geometry<MultiLineString>
}

@Table struct Street {
    let id: Int
    var geometry: Geometry<LineString>
}

@Table struct Sample {
    let id: Int
    var latitude: Double
    var longitude: Double
}

@Table struct Parcel {
    let id: Int
    var geometry: SpatialGeometry<Polygon, ETRS89UTM31N>
}

@Selection struct TrackShape: Equatable {
    let id: Int
    let geoJSON: String
}

struct SpatialSQLTests {
    let center = Coordinate(latitude: 41.39, longitude: 2.166)

    @Test func filtersWithTheSpatialIndexBeforeTheExactPredicate() {
        let srid = SRID.utm(around: center)

        assertInlineSnapshot(
            of: Track.where {
                $0.geometry.spatialIndexIntersects(.circle(center: center, meters: 100))
                    && $0.geometry.transform(to: srid)
                        .intersects(Geometry<Point>(center).transform(to: srid).buffer(meters: 100))
            }
            .select(\.id),
            as: .sql
        ) {
            """
            SELECT "tracks"."id"
            FROM "tracks"
            WHERE ((("tracks"."rowid" IN (SELECT "pkid" FROM (SELECT BuildCircleMbr(2.166, 41.39, 0.0012054620161189755, 4326) AS "frame") CROSS JOIN "idx_tracks_geometry" WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7) AND "tracks"."rowid" IS NOT NULL)) AND (ST_Intersects(ST_Transform("tracks"."geometry", 32631), ST_Buffer(ST_Transform(MakePoint(2.166, 41.39, 4326), 32631), 100.0)) = 1))
            """
        }
    }

    @Test func projectsGeometriesIntoValuesTheAppCanRead() {
        assertInlineSnapshot(
            of: Track.select {
                TrackShape.Columns(id: $0.id, geoJSON: $0.geometry.geoJSON())
            },
            as: .sql
        ) {
            """
            SELECT "tracks"."id" AS "id", AsGeoJSON("tracks"."geometry", 6) AS "geoJSON"
            FROM "tracks"
            """
        }
    }

    @Test func measuresGeodesicAndProjectedLengths() {
        assertInlineSnapshot(
            of: Track.select {
                ($0.geometry.length(), $0.geometry.transform(to: SRID.utm(around: center)).simplify(tolerance: 2).length())
            },
            as: .sql
        ) {
            """
            SELECT ST_Length("tracks"."geometry", 1), ST_Length(ST_SimplifyPreserveTopology(ST_Transform("tracks"."geometry", 32631), 2.0))
            FROM "tracks"
            """
        }
    }

    @Test func insertsGeometriesFromWKB() {
        let track = Track(
            id: 1,
            name: "Gràcia",
            geometry: Geometry([[Coordinate(latitude: 0, longitude: 0), Coordinate(latitude: 1, longitude: 1)]])
        )

        assertInlineSnapshot(of: Track.insert { track }, as: .sql) {
            #"""
            INSERT INTO "tracks"
            ("id", "name", "geometry")
            VALUES
            (1, 'Gràcia', GeomFromWKB('\u{01}\u{05}\0\0\0\u{01}\0\0\0\u{01}\u{02}\0\0\0\u{02}\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0�?\0\0\0\0\0\0�?', 4326))
            """#
        }
    }

    @Test func searchesWithinABox() {
        assertInlineSnapshot(
            of: Track.where {
                $0.geometry.spatialIndexIntersects(
                    .box(
                        southWest: Coordinate(latitude: 41, longitude: 2),
                        northEast: Coordinate(latitude: 42, longitude: 3)
                    )
                )
            }
            .select(\.id),
            as: .sql
        ) {
            """
            SELECT "tracks"."id"
            FROM "tracks"
            WHERE (("tracks"."rowid" IN (SELECT "pkid" FROM (SELECT BuildMbr(2.0, 41.0, 3.0, 42.0, 4326) AS "frame") CROSS JOIN "idx_tracks_geometry" WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7) AND "tracks"."rowid" IS NOT NULL))
            """
        }
    }

    @Test func searchesWithinTheBoundsOfAnotherTable() {
        assertInlineSnapshot(
            of: Zone.join(SavedSpot.all) { $1.geometry.spatialIndexIntersects(.bounds(of: $0.geometry)) }
                .select { ($0.id, $1.id) },
            as: .sql
        ) {
            """
            SELECT "zones"."id", "savedSpots"."id"
            FROM "zones"
            JOIN "savedSpots" ON ("savedSpots"."rowid" IN (SELECT "pkid" FROM (SELECT "zones"."geometry" AS "frame") CROSS JOIN "idx_savedSpots_geometry" WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7) AND "savedSpots"."rowid" IS NOT NULL)
            """
        }
    }

    @Test func aggregatesTracksIntoOneArea() {
        assertInlineSnapshot(
            of: Track.select {
                $0.geometry.transform(to: SRID.utm(around: center)).union().buffer(meters: 15).transformToWGS84().wkt()
            },
            as: .sql
        ) {
            """
            SELECT AsText(ST_Transform((SELECT CASE WHEN MbrMaxX("g1") < 1e999 THEN ST_Buffer("g1", 15.0) END FROM (SELECT ST_Union(ST_Transform("tracks"."geometry", 32631)) AS "g1")), 4326))
            FROM "tracks"
            """
        }
    }

    @Test func isWithinCombinesTheIndexAndTheExactCheck() {
        assertInlineSnapshot(
            of: Track.where { $0.geometry.isWithin(meters: 100, of: center) }.select(\.id),
            as: .sql
        ) {
            """
            SELECT "tracks"."id"
            FROM "tracks"
            WHERE ((("tracks"."rowid" IN (SELECT "pkid" FROM (SELECT BuildCircleMbr(2.166, 41.39, 0.0012054620161189755, 4326) AS "frame") CROSS JOIN "idx_tracks_geometry" WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7) AND "tracks"."rowid" IS NOT NULL)) AND (ST_Intersects(ST_Transform("tracks"."geometry", 32631), ST_Buffer(ST_Transform(MakePoint(2.166, 41.39, 4326), 32631), 100.0)) = 1))
            """
        }
    }

    @Test func searchesNearTheLinesOfAnotherTable() {
        assertInlineSnapshot(
            of: Track
                .join(SavedSpot.all) { tracks, savedSpots in
                    savedSpots.geometry.isWithin(meters: 100, of: tracks.geometry, in: SRID.utm(around: center))
                }
                .select { ($0.id, $1.id) },
            as: .sql
        ) {
            """
            SELECT "tracks"."id", "savedSpots"."id"
            FROM "tracks"
            JOIN "savedSpots" ON (("savedSpots"."rowid" IN (SELECT "pkid" FROM (SELECT ShiftCoords("frame", "turn", 0) AS "frame" FROM (SELECT ST_Expand("tracks"."geometry", ifnull(CASE WHEN MbrMaxX("tracks"."geometry") - MbrMinX("tracks"."geometry") < 180 THEN degrees(asin(1.578422584383618e-05 / cos(radians(max(abs(MbrMinY("tracks"."geometry")), abs(MbrMaxY("tracks"."geometry"))))))) END, 360)) AS "frame") CROSS JOIN (SELECT 0 AS "turn" UNION ALL SELECT 360 UNION ALL SELECT -360)) CROSS JOIN "idx_savedSpots_geometry" WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7) AND "savedSpots"."rowid" IS NOT NULL)) AND ((SELECT CASE WHEN MbrMaxX("g1") + MbrMaxX("g2") < 1e999 THEN ST_Distance("g1", "g2") <= 100.0 ELSE 0 END FROM (SELECT ST_Transform("savedSpots"."geometry", 32631) AS "g1", ST_Transform("tracks"."geometry", 32631) AS "g2")))
            """
        }
    }

    @Test func pointsUseTheGeodesicDistance() {
        assertInlineSnapshot(
            of: SavedSpot.where { $0.name.eq("Home") }.nearest(3, to: center, within: 50, by: \.geometry).select(\.id),
            as: .sql
        ) {
            """
            SELECT "savedSpots"."id"
            FROM "savedSpots"
            WHERE (("savedSpots"."name") = ('Home')) AND ((("savedSpots"."rowid" IN (SELECT "pkid" FROM (SELECT BuildCircleMbr(2.166, 41.39, 0.0006027310080449085, 4326) AS "frame") CROSS JOIN "idx_savedSpots_geometry" WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7) AND "savedSpots"."rowid" IS NOT NULL)) AND (PtDistWithin("savedSpots"."geometry", MakePoint(2.166, 41.39, 4326), 50.0, 1)))
            ORDER BY ST_Distance("savedSpots"."geometry", MakePoint(2.166, 41.39, 4326), 1)
            LIMIT 3
            """
        }
    }

    @available(*, deprecated)
    @Test func pointsCanAskForTheNearestNeighbours() {
        assertInlineSnapshot(
            of: SavedSpot.where { $0.geometry.isNearest(3, to: center, within: 50) }.select(\.id),
            as: .sql
        ) {
            """
            SELECT "savedSpots"."id"
            FROM "savedSpots"
            WHERE ((("savedSpots"."rowid" IN (SELECT "fid" FROM "KNN2" WHERE "f_table_name" = 'savedSpots' AND "f_geometry_column" = 'geometry' AND "ref_geometry" = MakePoint(2.166, 41.39, 4326) AND "radius" = 0.0006027310080449085 AND "max_items" = 3) AND "savedSpots"."rowid" IS NOT NULL)) AND (PtDistWithin("savedSpots"."geometry", MakePoint(2.166, 41.39, 4326), 50.0, 1)))
            """
        }
    }

    @Test func respectsTableAliases() {
        enum Other: AliasName {}

        assertInlineSnapshot(
            of: Track.as(Other.self).where {
                $0.geometry.spatialIndexIntersects(.circle(center: center, meters: 100))
            }
            .select(\.id),
            as: .sql
        ) {
            """
            SELECT "others"."id"
            FROM "tracks" AS "others"
            WHERE (("others"."rowid" IN (SELECT "pkid" FROM (SELECT BuildCircleMbr(2.166, 41.39, 0.0012054620161189755, 4326) AS "frame") CROSS JOIN "idx_tracks_geometry" WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7) AND "others"."rowid" IS NOT NULL))
            """
        }
    }

    @Test func buildsPointsFromColumns() {
        let srid = SRID.utm(around: center)

        assertInlineSnapshot(
            of: Sample.select {
                Geometry<Point>.make(latitude: $0.latitude, longitude: $0.longitude)
                    .transform(to: srid)
                    .distance(to: Geometry<Point>(center).transform(to: srid))
                    .max()
            },
            as: .sql
        ) {
            """
            SELECT max(ST_Distance(ST_Transform(MakePoint("samples"."longitude", "samples"."latitude", 4326), 32631), ST_Transform(MakePoint(2.166, 41.39, 4326), 32631)))
            FROM "samples"
            """
        }
    }

    @Test func reversesLines() {
        assertInlineSnapshot(
            of: Track.select { $0.geometry.reverse().asGeometry() },
            as: .sql
        ) {
            """
            SELECT ST_Reverse("tracks"."geometry")
            FROM "tracks"
            """
        }
    }

    @Test func outlinesAndContainsAreas() {
        assertInlineSnapshot(
            of: Zone.select { ($0.geometry.exteriorRing().asGeometry(), $0.geometry.contains(Geometry<Point>(center)).max()) },
            as: .sql
        ) {
            """
            SELECT ST_ExteriorRing("zones"."geometry"), max(ST_Contains("zones"."geometry", MakePoint(2.166, 41.39, 4326)) = 1)
            FROM "zones"
            """
        }
    }

    @Test func simplifiesForDisplayInDegrees() {
        assertInlineSnapshot(
            of: Zone.select { $0.geometry.simplify(degrees: 0.00005).geoJSON() },
            as: .sql
        ) {
            """
            SELECT AsGeoJSON(ST_SimplifyPreserveTopology("zones"."geometry", 5e-05), 6)
            FROM "zones"
            """
        }
    }

    @Test func readsTheEndsOfAStreet() {
        assertInlineSnapshot(
            of: Street.select { ($0.geometry.startPoint().asGeometry(), $0.geometry.endPoint().asGeometry()) },
            as: .sql
        ) {
            """
            SELECT ST_StartPoint("streets"."geometry"), ST_EndPoint("streets"."geometry")
            FROM "streets"
            """
        }
    }

    @Test func looksForTheClosestPointOfAStreetInMeters() {
        assertInlineSnapshot(
            of: Street.select { $0.geometry.closestPoint(to: Geometry<Point>(center)).asGeometry() },
            as: .sql
        ) {
            """
            SELECT CASE CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) BETWEEN MbrMaxX("streets"."geometry") - 180 AND MbrMinX("streets"."geometry") + 180 THEN 0 ELSE ST_Distance(CASE ST_Intersects("streets"."geometry", ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)) WHEN 1 THEN ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0) WHEN 0 THEN ifnull(ScaleCoords(ifnull(ST_Line_Interpolate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), CASE WHEN ST_Length("streets"."geometry") < 1e999 THEN Line_Locate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), ScaleCoords(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0), (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1)) END), ST_ClosestPoint(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), ScaleCoords(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0), (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1))), 1 / (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)) END, ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0), 1) < ST_Distance(CASE ST_Intersects("streets"."geometry", MakePoint(2.166, 41.39, 4326)) WHEN 1 THEN MakePoint(2.166, 41.39, 4326) WHEN 0 THEN ifnull(ScaleCoords(ifnull(ST_Line_Interpolate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), CASE WHEN ST_Length("streets"."geometry") < 1e999 THEN Line_Locate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), ScaleCoords(MakePoint(2.166, 41.39, 4326), (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1)) END), ST_ClosestPoint(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), ScaleCoords(MakePoint(2.166, 41.39, 4326), (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1))), 1 / (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), MakePoint(2.166, 41.39, 4326)) END, MakePoint(2.166, 41.39, 4326), 1) END WHEN 1 THEN CASE ST_Intersects("streets"."geometry", ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)) WHEN 1 THEN ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0) WHEN 0 THEN ifnull(ScaleCoords(ifnull(ST_Line_Interpolate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), CASE WHEN ST_Length("streets"."geometry") < 1e999 THEN Line_Locate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), ScaleCoords(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0), (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1)) END), ST_ClosestPoint(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), ScaleCoords(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0), (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1))), 1 / (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)) END ELSE CASE ST_Intersects("streets"."geometry", MakePoint(2.166, 41.39, 4326)) WHEN 1 THEN MakePoint(2.166, 41.39, 4326) WHEN 0 THEN ifnull(ScaleCoords(ifnull(ST_Line_Interpolate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), CASE WHEN ST_Length("streets"."geometry") < 1e999 THEN Line_Locate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), ScaleCoords(MakePoint(2.166, 41.39, 4326), (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1)) END), ST_ClosestPoint(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), ScaleCoords(MakePoint(2.166, 41.39, 4326), (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1))), 1 / (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), MakePoint(2.166, 41.39, 4326)) END END
            FROM "streets"
            """
        }
    }

    @Test func measuresToTheClosestPointOfAStreet() {
        assertInlineSnapshot(
            of: Street.select { $0.geometry.distance(to: Geometry<Point>(center)) },
            as: .sql
        ) {
            """
            SELECT min(ST_Distance(CASE ST_Intersects("streets"."geometry", MakePoint(2.166, 41.39, 4326)) WHEN 1 THEN MakePoint(2.166, 41.39, 4326) WHEN 0 THEN ifnull(ScaleCoords(ifnull(ST_Line_Interpolate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), CASE WHEN ST_Length("streets"."geometry") < 1e999 THEN Line_Locate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), ScaleCoords(MakePoint(2.166, 41.39, 4326), (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1)) END), ST_ClosestPoint(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), ScaleCoords(MakePoint(2.166, 41.39, 4326), (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1))), 1 / (cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(MakePoint(2.166, 41.39, 4326)))), 2))), 1), MakePoint(2.166, 41.39, 4326)) END, MakePoint(2.166, 41.39, 4326), 1), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) BETWEEN MbrMaxX("streets"."geometry") - 180 AND MbrMinX("streets"."geometry") + 180 THEN 1e999 ELSE ST_Distance(CASE ST_Intersects("streets"."geometry", ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)) WHEN 1 THEN ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0) WHEN 0 THEN ifnull(ScaleCoords(ifnull(ST_Line_Interpolate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), CASE WHEN ST_Length("streets"."geometry") < 1e999 THEN Line_Locate_Point(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), ScaleCoords(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0), (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1)) END), ST_ClosestPoint(ScaleCoords("streets"."geometry", (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), ScaleCoords(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0), (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1))), 1 / (cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))) * (1 + 0.00673949674 * pow(cos(radians(ST_Y(ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)))), 2))), 1), ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0)) END, ShiftCoords(MakePoint(2.166, 41.39, 4326), CASE WHEN ST_X(MakePoint(2.166, 41.39, 4326)) < 0 THEN 360 ELSE -360 END, 0), 1) END)
            FROM "streets"
            """
        }
    }

    @Test func measuresTheSameFromAPointToAStreet() {
        #expect(
            Geometry<Point>(center).distance(to: Street.columns.geometry).queryFragment
                == Street.columns.geometry.distance(to: Geometry<Point>(center)).queryFragment
        )
    }

    @Test func looksForTheClosestPointInTheUnitsOfOtherReferenceSystems() {
        let srid = SRID.utm(around: center)

        assertInlineSnapshot(
            of: Street.select {
                $0.geometry.transform(to: srid).closestPoint(to: $0.geometry.transform(to: srid)).transformToWGS84()
                    .asGeometry()
            },
            as: .sql
        ) {
            """
            SELECT ST_Transform((SELECT CASE ST_Intersects("g1", "g2") WHEN 1 THEN ST_PointOnSurface(ST_Intersection("g1", "g2")) WHEN 0 THEN ST_ClosestPoint("g1", "g2") END FROM (SELECT ST_Transform("streets"."geometry", 32631) AS "g1", ST_Transform("streets"."geometry", 32631) AS "g2")), 4326)
            FROM "streets"
            """
        }
        assertInlineSnapshot(
            of: Parcel.select {
                $0.geometry.closestPoint(
                    to: SpatialGeometry<Point, ETRS89UTM31N>(Coordinate(latitude: 4_581_900, longitude: 430_600))
                )
                .asGeometry()
            },
            as: .sql
        ) {
            """
            SELECT CASE ST_Intersects("parcels"."geometry", MakePoint(430600.0, 4581900.0, 25831)) WHEN 1 THEN MakePoint(430600.0, 4581900.0, 25831) WHEN 0 THEN ifnull(ST_ClosestPoint("parcels"."geometry", MakePoint(430600.0, 4581900.0, 25831)), MakePoint(430600.0, 4581900.0, 25831)) END
            FROM "parcels"
            """
        }
    }

    @Test func wrapsPointsInAHullOrABuffer() {
        let srid = SRID.utm(around: center)

        assertInlineSnapshot(
            of: Sample.select {
                Geometry<Point>.make(latitude: $0.latitude, longitude: $0.longitude).transform(to: srid).collect()
                    .concaveHull()
                    .ifNull(
                        Geometry<Point>.make(latitude: $0.latitude, longitude: $0.longitude).transform(to: srid).collect()
                            .buffer(meters: 25)
                    )
                    .area()
            },
            as: .sql
        ) {
            """
            SELECT ST_Area(COALESCE(ConcaveHull(CastToMultiPoint(ST_Collect(ST_Transform(MakePoint("samples"."longitude", "samples"."latitude", 4326), 32631))), 3.0), ST_Buffer(CastToMultiPoint(ST_Collect(ST_Transform(MakePoint("samples"."longitude", "samples"."latitude", 4326), 32631))), 25.0)))
            FROM "samples"
            """
        }
    }

    @Test func comparesTheShapeAndTheEndsOfTracks() {
        let srid = SRID.utm(around: center)

        assertInlineSnapshot(
            of: Track.select {
                (
                    $0.geometry.transform(to: srid).hausdorffDistance(to: $0.geometry.transform(to: srid)),
                    $0.geometry.endPoint().distance(to: Geometry<Point>(center))
                )
            },
            as: .sql
        ) {
            """
            SELECT (SELECT CASE WHEN ST_Intersects("g1", "g2") BETWEEN 0 AND 1 THEN ST_HausdorffDistance("g1", "g2") END FROM (SELECT ST_Transform("tracks"."geometry", 32631) AS "g1", ST_Transform("tracks"."geometry", 32631) AS "g2")), ST_Distance(ST_EndPoint(ST_GeometryN("tracks"."geometry", ST_NumGeometries("tracks"."geometry"))), MakePoint(2.166, 41.39, 4326), 1)
            FROM "tracks"
            """
        }
    }

    @Test func clipsTracksToAnArea() {
        let area = Geometry<Point>(center).buffer(degrees: 0.01)

        assertInlineSnapshot(
            of: Track
                .where { $0.geometry.isWithin(area) }
                .select { ($0.geometry.length(within: area), $0.geometry.difference(area).asGeometry()) },
            as: .sql
        ) {
            """
            SELECT CASE WHEN ST_Within("tracks"."geometry", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01)) = 1 THEN ST_Length("tracks"."geometry", 1) WHEN ST_Intersects("tracks"."geometry", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01)) = 1 AND ST_Length(ST_UnaryUnion("tracks"."geometry")) < ST_Length("tracks"."geometry") * (1 - 1e-9) THEN (WITH RECURSIVE "parts"("part", "n") AS (SELECT ST_GeometryN("tracks"."geometry", 1), 1 UNION ALL SELECT ST_GeometryN("tracks"."geometry", "n" + 1), "n" + 1 FROM "parts" WHERE "n" < ST_NumGeometries("tracks"."geometry")), "pieces"("piece", "cuts") AS (SELECT "part", 0 FROM "parts" UNION ALL SELECT CASE "half" WHEN 1 THEN ST_Line_Substring("piece", 0, ifnull(nullif(nullif(ST_M(ST_PointN(ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5)) ELSE ST_Line_Substring("piece", ifnull(nullif(nullif(ST_M(ST_PointN(ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5), 1) END, "cuts" + 1 FROM "pieces" CROSS JOIN (SELECT 1 AS "half" UNION ALL SELECT 2) WHERE "cuts" < 40 AND ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9)) SELECT sum(ST_Length(ST_Intersection("piece", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01)), 1)) FROM "pieces" WHERE "cuts" = 40 OR NOT ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9)) ELSE ST_Length(ST_Intersection("tracks"."geometry", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01)), 1) END, ST_Difference("tracks"."geometry", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01))
            FROM "tracks"
            WHERE (ST_Within("tracks"."geometry", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01)) = 1)
            """
        }
    }

    @Test func searchesOnBothSidesOfThe180Meridian() {
        let box = SearchFrame.box(
            southWest: Coordinate(latitude: -20, longitude: 175),
            northEast: Coordinate(latitude: -15, longitude: -175)
        )

        assertInlineSnapshot(of: Track.where { $0.geometry.spatialIndexIntersects(box) }.select(\.id), as: .sql) {
            """
            SELECT "tracks"."id"
            FROM "tracks"
            WHERE (("tracks"."rowid" IN (SELECT "pkid" FROM (SELECT BuildMbr(175.0, -20.0, 180.0, -15.0, 4326) AS "frame" UNION ALL SELECT BuildMbr(-180.0, -20.0, -175.0, -15.0, 4326) AS "frame") CROSS JOIN "idx_tracks_geometry" WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7 AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7) AND "tracks"."rowid" IS NOT NULL))
            """
        }
    }

    @Test func asksIfAnAreaCoversOnlyWhatItIntersects() {
        assertInlineSnapshot(
            of: Zone.select { ($0.geometry.covers($0.geometry), $0.geometry.isCovered(by: $0.geometry)) },
            as: .sql
        ) {
            """
            SELECT CASE ST_Intersects("zones"."geometry", "zones"."geometry") WHEN 1 THEN ST_Covers("zones"."geometry", "zones"."geometry") = 1 ELSE 0 END, CASE ST_Intersects("zones"."geometry", "zones"."geometry") WHEN 1 THEN ST_CoveredBy("zones"."geometry", "zones"."geometry") = 1 ELSE 0 END
            FROM "zones"
            """
        }
    }

    // An area covers a point if they intersect, and there is nothing else to ask.
    @Test func anAreaCoversThePointThatItIntersects() {
        let point = Geometry<Point>(center)

        assertInlineSnapshot(
            of: Zone.select { ($0.geometry.covers(point), point.isCovered(by: $0.geometry)) },
            as: .sql
        ) {
            """
            SELECT ST_Intersects("zones"."geometry", MakePoint(2.166, 41.39, 4326)) = 1, ST_Intersects(MakePoint(2.166, 41.39, 4326), "zones"."geometry") = 1
            FROM "zones"
            """
        }
    }

    // The projection of the street is in a subquery. The one of the point is the same in every row, and SQLite calculates it
    // once where it is.
    @Test func calculatesOnceWhatChangesInEveryRow() {
        let srid = SRID.utm(around: center)
        let point = Geometry<Point>(center).transform(to: srid)

        assertInlineSnapshot(
            of: Street.select {
                (
                    $0.geometry.transform(to: srid).fraction(closestTo: point),
                    $0.geometry.length(within: Geometry<Point>(center).buffer(degrees: 0.01))
                )
            },
            as: .sql
        ) {
            """
            SELECT (SELECT CASE WHEN ST_Intersects("g1", ST_Transform(MakePoint(2.166, 41.39, 4326), 32631)) BETWEEN 0 AND 1 THEN Line_Locate_Point("g1", ST_Transform(MakePoint(2.166, 41.39, 4326), 32631)) END FROM (SELECT ST_Transform("streets"."geometry", 32631) AS "g1")), CASE WHEN ST_Within("streets"."geometry", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01)) = 1 THEN ST_Length("streets"."geometry", 1) WHEN ST_Intersects("streets"."geometry", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01)) = 1 AND ST_Length(ST_UnaryUnion("streets"."geometry")) < ST_Length("streets"."geometry") * (1 - 1e-9) THEN (WITH RECURSIVE "parts"("part", "n") AS (SELECT ST_GeometryN("streets"."geometry", 1), 1 UNION ALL SELECT ST_GeometryN("streets"."geometry", "n" + 1), "n" + 1 FROM "parts" WHERE "n" < ST_NumGeometries("streets"."geometry")), "pieces"("piece", "cuts") AS (SELECT "part", 0 FROM "parts" UNION ALL SELECT CASE "half" WHEN 1 THEN ST_Line_Substring("piece", 0, ifnull(nullif(nullif(ST_M(ST_PointN(ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5)) ELSE ST_Line_Substring("piece", ifnull(nullif(nullif(ST_M(ST_PointN(ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5), 1) END, "cuts" + 1 FROM "pieces" CROSS JOIN (SELECT 1 AS "half" UNION ALL SELECT 2) WHERE "cuts" < 40 AND ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9)) SELECT sum(ST_Length(ST_Intersection("piece", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01)), 1)) FROM "pieces" WHERE "cuts" = 40 OR NOT ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9)) ELSE ST_Length(ST_Intersection("streets"."geometry", ST_Buffer(MakePoint(2.166, 41.39, 4326), 0.01)), 1) END
            FROM "streets"
            """
        }
    }

    @Test func usesAnAggregateAsASubquery() {
        let srid = SRID.utm(around: center)
        let walked = Track.select { $0.geometry.transform(to: srid).buffer(meters: 15).union().blob() }

        assertInlineSnapshot(
            of: Street.select { $0.geometry.transform(to: srid).difference(walked).length() },
            as: .sql
        ) {
            """
            SELECT ST_Length(ST_Difference(ST_Transform("streets"."geometry", 32631), (
              SELECT ST_Union((SELECT CASE WHEN MbrMaxX("g1") < 1e999 THEN ST_Buffer("g1", 15.0) END FROM (SELECT ST_Transform("tracks"."geometry", 32631) AS "g1")))
              FROM "tracks"
            )))
            FROM "streets"
            """
        }
    }

    @Test func collectsLines() {
        assertInlineSnapshot(of: Street.select { $0.geometry.collect().asGeometry() }, as: .sql) {
            """
            SELECT ST_Collect("streets"."geometry")
            FROM "streets"
            """
        }
    }

    @Test func declaresGeometryColumnsFromTheModel() {
        assertInlineSnapshot(of: Track.addGeometryColumn(\.geometry), as: .sql) {
            """
            SELECT CASE WHEN EXISTS (SELECT 1 FROM "geometry_columns" WHERE "f_table_name" = lower('tracks') AND "f_geometry_column" = lower('geometry') AND "srid" = 4326 AND "geometry_type" = 5) THEN 0 WHEN AddGeometryColumn('tracks', 'geometry', 4326, 'MULTILINESTRING', 'XY') = 1 THEN 1 END, 'AddGeometryColumn', 'tracks', 'geometry'
            """
        }
        assertInlineSnapshot(of: Street.createSpatialIndex(\.geometry), as: .sql) {
            """
            SELECT CASE WHEN EXISTS (SELECT 1 FROM "geometry_columns" WHERE "f_table_name" = lower('streets') AND "f_geometry_column" = lower('geometry') AND "spatial_index_enabled" = 1) THEN 0 WHEN CreateSpatialIndex('streets', 'geometry') = 1 THEN 1 END, 'CreateSpatialIndex', 'streets', 'geometry'
            """
        }
    }

    @Test func declaresGeometryColumnsInTheirOwnReferenceSystem() {
        assertInlineSnapshot(of: Parcel.addGeometryColumn(\.geometry), as: .sql) {
            """
            SELECT CASE WHEN EXISTS (SELECT 1 FROM "geometry_columns" WHERE "f_table_name" = lower('parcels') AND "f_geometry_column" = lower('geometry') AND "srid" = 25831 AND "geometry_type" = 3) THEN 0 WHEN AddGeometryColumn('parcels', 'geometry', 25831, 'POLYGON', 'XY') = 1 THEN 1 END, 'AddGeometryColumn', 'parcels', 'geometry'
            """
        }
        let gate = SpatialGeometry<Point, ETRS89UTM31N>(Coordinate(latitude: 4_581_050, longitude: 430_050))
        assertInlineSnapshot(of: Parcel.where { $0.geometry.contains(gate) }, as: .sql) {
            """
            SELECT "parcels"."id", "parcels"."geometry"
            FROM "parcels"
            WHERE (ST_Contains("parcels"."geometry", MakePoint(430050.0, 4581050.0, 25831)) = 1)
            """
        }
    }

    @Test func checksIfGeometriesAreValid() {
        assertInlineSnapshot(
            of: Zone.where { !$0.geometry.isValid() }.select { ($0.geometry.invalidReason(), $0.geometry.isSimple()) },
            as: .sql
        ) {
            """
            SELECT CASE ST_IsValid("zones"."geometry") WHEN 0 THEN ST_IsValidReason("zones"."geometry") END, ST_IsSimple("zones"."geometry") = 1
            FROM "zones"
            WHERE (NOT (ST_IsValid("zones"."geometry") = 1))
            """
        }
    }

    @Test func repairsAreasAndLines() {
        assertInlineSnapshot(of: Zone.select { $0.geometry.makeValid().asGeometry() }, as: .sql) {
            """
            SELECT ST_UnaryUnion(ST_CollectionExtract(CASE WHEN ST_IsValidReason(EnsureClosedRings("zones"."geometry")) NOT LIKE 'Invalid: %' THEN GEOSMakeValid(EnsureClosedRings("zones"."geometry"), 0) END, 3))
            FROM "zones"
            """
        }
        assertInlineSnapshot(of: Track.select { $0.geometry.makeValid().asGeometry() }, as: .sql) {
            """
            SELECT CASE WHEN ST_IsValidReason("tracks"."geometry") NOT LIKE 'Invalid: %' THEN GEOSMakeValid("tracks"."geometry", 0) END
            FROM "tracks"
            """
        }
    }
}
#endif
