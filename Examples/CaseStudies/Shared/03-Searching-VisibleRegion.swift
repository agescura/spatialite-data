import Dependencies
import MapKit
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to load only the places that a map shows, and not the whole \
    table.

    Use the buttons to go to a place. On iPhone, iPad, Mac and Vision Pro you can also move the \
    map. Every time the map stops, the list changes to the places that are inside it.

    To accomplish this, `onMapCameraChange` gives the visible region, and \
    `spatialIndexIntersects(_:)` asks the spatial index for the places in that `.box`. A search \
    frame is always a rectangle: `.circle(center:meters:)` and `.bounds(of:)` give the one around \
    a circle or around another geometry.
    """

extension Place {
    // The SQL for a map between 41.38 and 41.39 degrees north, and 2.16 and 2.18 degrees east:
    //
    // SELECT "places"."id", "places"."name", "places"."location"
    // FROM "places"
    // WHERE (("places"."rowid" IN (
    //   SELECT "rowid" FROM "SpatialIndex"
    //   WHERE "f_table_name" = 'places' AND "f_geometry_column" = 'location'
    //   AND "search_frame" = BuildMbr(2.16, 41.38, 2.18, 41.39, 4326)
    // ) AND "places"."rowid" IS NOT NULL))
    // ORDER BY "places"."name"
    static func inside(_ frame: SearchFrame) -> SelectOf<Place> {
        Place
            .where { $0.location.spatialIndexIntersects(frame) }
            .order(by: \.name)
    }
}

extension SearchFrame {
    static func region(_ region: MKCoordinateRegion) -> Self {
        .box(
            southWest: Coordinate(
                latitude: region.center.latitude - region.span.latitudeDelta / 2,
                longitude: region.center.longitude - region.span.longitudeDelta / 2
            ),
            northEast: Coordinate(
                latitude: region.center.latitude + region.span.latitudeDelta / 2,
                longitude: region.center.longitude + region.span.longitudeDelta / 2
            )
        )
    }
}

struct VisibleRegionView: View {
    @State private var position = MapCameraPosition.region(Center.catalunya.region)
    @State private var region = Center.catalunya.region
    @FetchAll(Place.none) private var places: [Place]
    @FetchOne(Place.count()) private var total = 0

    private var interactionModes: MapInteractionModes {
        #if os(tvOS) || os(watchOS)
            []
        #else
            .all
        #endif
    }

    private var mapHeight: CGFloat {
        #if os(tvOS)
            400
        #elseif os(watchOS)
            120
        #else
            300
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
                .frame(height: mapHeight)
                .listRowInsets(EdgeInsets())
                ForEach(Center.allCases, id: \.self) { center in
                    Button(center.rawValue) {
                        withAnimation { position = .region(center.region) }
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

extension CLLocationCoordinate2D {
    fileprivate init(_ coordinate: Coordinate) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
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
