#if os(tvOS)
    import Dependencies
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to show the totals of an area as you move through the areas \
        with the remote.

        Move up and down to see another district: the figures and the map change without pressing \
        anything. Move to the right to go to the places of that district, and the map goes to each \
        of them.

        To accomplish this, `@Fetch` runs three queries in one transaction: the places that the \
        district `contains`, the `length(within:)` of the routes, which only counts the part that is \
        inside, and the `area()`, measured in a projection. `@FocusState` says which button you are \
        on, and `focusSection()` makes a column easy to reach from any height of the other one.
        """

    struct DistrictTotals: FetchKeyRequest {
        var districtID: District.ID

        struct Value: Equatable {
            var places: [Place] = []
            var routesLength = 0.0
            var area = 0.0
        }

        func fetch(_ db: Database) throws -> Value {
            Value(
                places: try Place.contained(in: districtID).fetchAll(db),
                routesLength: try Route.totalLength(in: districtID).fetchOne(db) ?? 0,
                area: try District.area(of: districtID).fetchOne(db) ?? 0
            )
        }
    }

    extension Place {
        // The SQL for Ciutat Vella:
        //
        // SELECT "places"."id", "places"."name", "places"."location"
        // FROM "places"
        // JOIN "districts" ON (("places"."rowid" IN (
        //   SELECT "pkid" FROM (SELECT "districts"."boundary" AS "frame")
        //   CROSS JOIN "idx_places_location"
        //   WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7
        //   AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7
        // ) AND "places"."rowid" IS NOT NULL)) AND (ST_Contains("districts"."boundary", "places"."location") = 1)
        // WHERE (("districts"."id") = (1))
        // ORDER BY "places"."id"
        static func contained(in districtID: District.ID) -> Select<Place, Place, District> {
            Place
                .order(by: \.id)
                .join(District.where { $0.id.eq(districtID) }) { places, districts in
                    places.location.spatialIndexIntersects(.bounds(of: districts.boundary))
                        && districts.boundary.contains(places.location)
                }
                .select { places, _ in places }
        }
    }

    extension Route {
        // The SQL for Ciutat Vella:
        //
        // SELECT total(
        //   CASE WHEN ST_Within("routes"."path", "districts"."boundary") = 1
        //     THEN ST_Length("routes"."path", 1)
        //   WHEN ST_Intersects("routes"."path", "districts"."boundary") = 1
        //     AND ST_Length(ST_UnaryUnion("routes"."path")) < ST_Length("routes"."path") * (1 - 1e-9)
        //     THEN (WITH RECURSIVE "parts"("part", "n") AS (
        //       SELECT ST_GeometryN("routes"."path", 1), 1
        //       UNION ALL SELECT ST_GeometryN("routes"."path", "n" + 1), "n" + 1 FROM "parts"
        //         WHERE "n" < ST_NumGeometries("routes"."path")),
        //     "pieces"("piece", "cuts") AS (
        //       SELECT "part", 0 FROM "parts"
        //       UNION ALL SELECT CASE "half"
        //         WHEN 1 THEN ST_Line_Substring("piece", 0, ifnull(nullif(nullif(ST_M(ST_PointN(
        //           ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5))
        //         ELSE ST_Line_Substring("piece", ifnull(nullif(nullif(ST_M(ST_PointN(
        //           ST_AddMeasure("piece", 0, 1), ST_NumPoints("piece") / 2 + 1)), 0), 1), 0.5), 1) END, "cuts" + 1
        //         FROM "pieces" CROSS JOIN (SELECT 1 AS "half" UNION ALL SELECT 2)
        //         WHERE "cuts" < 40 AND ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9))
        //       SELECT sum(ST_Length(ST_Intersection("piece", "districts"."boundary"), 1)) FROM "pieces"
        //       WHERE "cuts" = 40 OR NOT ST_Length(ST_UnaryUnion("piece")) < ST_Length("piece") * (1 - 1e-9))
        //     ELSE ST_Length(ST_Intersection("routes"."path", "districts"."boundary"), 1) END
        // )
        // FROM "routes"
        // JOIN "districts" ON (("routes"."rowid" IN (
        //   SELECT "pkid" FROM (SELECT "districts"."boundary" AS "frame")
        //   CROSS JOIN "idx_routes_path"
        //   WHERE "xmin" <= MbrMaxX("frame") + 1e-7 AND "xmax" >= MbrMinX("frame") - 1e-7
        //   AND "ymin" <= MbrMaxY("frame") + 1e-7 AND "ymax" >= MbrMinY("frame") - 1e-7
        // ) AND "routes"."rowid" IS NOT NULL)) AND (ST_Intersects("districts"."boundary", "routes"."path") = 1)
        // WHERE (("districts"."id") = (1))
        static func totalLength(in districtID: District.ID) -> Select<Double, Route, District> {
            Route
                .join(District.where { $0.id.eq(districtID) }) { routes, districts in
                    routes.path.spatialIndexIntersects(.bounds(of: districts.boundary))
                        && districts.boundary.intersects(routes.path)
                }
                .select { routes, districts in
                    #sql("total(\(routes.path.length(within: districts.boundary)))")
                }
        }
    }

    extension District {
        // The SQL for Ciutat Vella:
        //
        // SELECT ifnull(ST_Area(ST_Transform("districts"."boundary", 32631)), 0.0)
        // FROM "districts"
        // WHERE (("districts"."id") = (1))
        static func area(of id: District.ID) -> Select<Double, District, ()> {
            let srid = SRID.utm(around: Center.catalunya.coordinate)
            return
                District
                .where { $0.id.eq(id) }
                .select { $0.boundary.transform(to: srid).area().ifnull(0) }
        }
    }

    struct DashboardView: View {
        @State private var districtID: District.ID = 1
        @State private var position = MapCameraPosition.region(.barcelona)
        @FocusState private var focusedDistrictID: District.ID?
        @FocusState private var focusedPlaceID: Place.ID?
        @FetchAll(District.order(by: \.id)) private var districts
        @Fetch private var totals = DistrictTotals.Value()

        var body: some View {
            VStack(alignment: .leading, spacing: 40) {
                HStack(alignment: .top, spacing: 40) {
                    VStack {
                        ForEach(districts) { district in
                            Button {
                            } label: {
                                Text(district.name)
                                    .frame(width: 300)
                            }
                            .focused($focusedDistrictID, equals: district.id)
                        }
                    }
                    .focusSection()
                    VStack(alignment: .leading, spacing: 20) {
                        figure("\(totals.places.count)", "places")
                        figure("\(Int(totals.routesLength.rounded())) m", "of routes")
                        figure("\(Int((totals.area / 10_000).rounded())) ha", "of area")
                    }
                    .frame(width: 340, alignment: .leading)
                    VStack {
                        ForEach(totals.places) { place in
                            Button {
                            } label: {
                                Text(place.name)
                                    .frame(width: 340)
                            }
                            .focused($focusedPlaceID, equals: place.id)
                        }
                    }
                    .focusSection()
                    Map(position: $position, interactionModes: []) {
                        ForEach(districts) { district in
                            MapPolygon(district.boundary)
                                .foregroundStyle(.orange.opacity(district.id == districtID ? 0.5 : 0.1))
                                .stroke(.orange)
                        }
                        ForEach(totals.places) { place in
                            Marker(
                                place.name,
                                coordinate: CLLocationCoordinate2D(place.location.coordinates)
                            )
                        }
                    }
                    .clipShape(.rect(cornerRadius: 24))
                }
                AboutView(readMe: readMe)
                    .font(.caption)
            }
            .navigationTitle("City dashboard")
            .onChange(of: focusedDistrictID) { focusedDistrictChanged() }
            .onChange(of: focusedPlaceID) { focusedPlaceChanged() }
            .task(id: districtID) { await districtChanged() }
        }

        private func figure(_ value: String, _ title: String) -> some View {
            VStack(alignment: .leading) {
                Text(value)
                    .font(.title2.bold())
                    .contentTransition(.numericText())
                Text(title)
                    .foregroundStyle(.secondary)
            }
        }

        private func focusedDistrictChanged() {
            // It is `nil` when the focus goes to a place, and then the district stays.
            guard let focusedDistrictID else { return }
            districtID = focusedDistrictID
            withAnimation { position = .region(.barcelona) }
        }

        private func focusedPlaceChanged() {
            guard let place = totals.places.first(where: { $0.id == focusedPlaceID }) else { return }
            withAnimation {
                position = .region(
                    MKCoordinateRegion(
                        center: CLLocationCoordinate2D(place.location.coordinates),
                        latitudinalMeters: 1_500,
                        longitudinalMeters: 1_500
                    )
                )
            }
        }

        private func districtChanged() async {
            await withErrorReporting {
                _ = try await $totals.load(DistrictTotals(districtID: districtID), animation: .default)
            }
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            DashboardView()
        }
    }
#endif
