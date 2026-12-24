import Dependencies
import MapKit
import SpatiaLiteData
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to load only the places that a map shows, and not the whole \
    table.

    Use the buttons to go to a place, or to see all of them. On iPhone, iPad, Mac and Vision Pro \
    you can also move the map. Every time the map stops, the list changes to the places that are \
    inside it.

    To accomplish this, `onMapCameraChange` gives the visible region, and \
    `spatialIndexIntersects(_:)` asks the spatial index for the places in that `.region`. A search \
    frame is always a rectangle: `.circle(center:meters:)` and `.bounds(of:)` give the one around \
    a circle or around another geometry. The region with all the places comes from the `extent()` \
    of the table.
    """

extension Place {
    // The SQL for a map between 41.38 and 41.39 degrees north, and 2.16 and 2.18 degrees east:
    //
    // SELECT "places"."id", "places"."name", "places"."location"
    // FROM "places"
    // WHERE (("places"."rowid" IN (
    //   SELECT "pkid" FROM (SELECT BuildMbr(2.16, 41.38, 2.18, 41.39, 4326) AS "frame")
    //   CROSS JOIN "idx_places_location"
    //   WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
    //   AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
    // ) AND "places"."rowid" IS NOT NULL))
    // ORDER BY "places"."name"
    static func inside(_ frame: SearchFrame) -> SelectOf<Place> {
        Place
            .where { $0.location.spatialIndexIntersects(frame) }
            .order(by: \.name)
    }

    // SELECT Extent("places"."location")
    // FROM "places"
    static var extent: Select<Geometry<SpatiaLiteQueries.Polygon>?, Place, ()> {
        Place.select { $0.location.extent().asGeometry() }
    }
}

struct VisibleRegionView: View {
    @State private var position = MapCameraPosition.region(Center.catalunya.region)
    @State private var region = Center.catalunya.region
    @FetchAll(Place.none) private var places: [Place]
    @FetchOne(Place.count()) private var total = 0
    @FetchOne(Place.extent) private var extent

    private var interactionModes: MapInteractionModes {
        #if os(tvOS) || os(watchOS)
            []
        #else
            .all
        #endif
    }

    private var query: SelectOf<Place> {
        Place.inside(.region(region))
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Map(position: $position, interactionModes: interactionModes) {
                    ForEach(places) { place in
                        Marker(
                            place.name,
                            coordinate: CLLocationCoordinate2D(place.location.coordinates)
                        )
                    }
                }
                .onMapCameraChange { region = $0.region }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
                ForEach(Center.allCases, id: \.self) { center in
                    Button(center.rawValue) {
                        withAnimation { position = .region(center.region) }
                    }
                }
                if let extent, let region = MKCoordinateRegion(containing: extent) {
                    Button("All the places") {
                        withAnimation { position = .region(region) }
                    }
                }
            }
            Section("Places") {
                LabeledContent("Loaded", value: "\(places.count) of \(total)")
                ForEach(places) { place in
                    Text(place.name)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Visible region")
        .task(id: query.query) { await queryChanged() }
    }

    private func queryChanged() async {
        await withErrorReporting {
            _ = try await $places.load(query, animation: .default)
        }
    }
}

extension Center {
    var region: MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(coordinate),
            span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.03)
        )
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        VisibleRegionView()
    }
}
