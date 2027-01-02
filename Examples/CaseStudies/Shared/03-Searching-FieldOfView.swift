import Dependencies
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to know what somebody has in front of them, as a camera or a \
    guide with audio does.

    Use the pickers to choose where you are, where you look to, and how wide you see. The list \
    shows the places that are in front of you, the closest first, with the degrees that you have \
    to turn to see each one in the middle.

    To accomplish this, `destination(meters:bearing:)` calculates the points of an area with the \
    shape of a slice of pizza. `spatialIndexIntersects(_:)` leaves only the places in the \
    rectangle around it, and `isWithin(_:)` the ones that are inside. It also works when you look \
    to the north, where the degrees go from 359 to 0. `bearing(to:)` says in which direction each \
    place is.
    """

extension Geometry where Shape == Polygon, Reference == WGS84 {
    /// What somebody sees from a place: as far as `meters`, and `width` degrees from side to side.
    static func view(from center: Coordinate, bearing: Double, width: Double, meters: Double) -> Self {
        // A point every 5 degrees, so that the far side is round.
        let farSide = stride(from: -width / 2, through: width / 2, by: 5).map { turn in
            center.destination(meters: meters, bearing: bearing + turn)
        }
        return Self([[center] + farSide + [center]])
    }
}

@Selection
struct PlaceInView: Identifiable, Equatable {
    let id: Place.ID
    let name: String
    let location: Geometry<Point>
    let bearing: Double?
    let meters: Double
}

struct Lookout: FetchKeyRequest {
    static let meters = 2_500.0

    var center = Center.catalunya
    var direction = CompassPoint.north
    var width = 60.0

    struct Value: Equatable, Sendable {
        var places: [PlaceInView] = []
    }

    var area: Geometry<Polygon> {
        .view(from: center.coordinate, bearing: direction.bearing, width: width, meters: Lookout.meters)
    }

    // The SQL, where `area` is the area in front of `here`, `bearing` is the formula of "Compass to the
    // nearest place", and `index` is the search in the frame of the area:
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name", "places"."location" AS "location",
    //   bearing AS "bearing", ST_Distance("places"."location", here, 1) AS "meters"
    // FROM "places"
    // WHERE (index AND ST_Within("places"."location", area) = 1)
    // ORDER BY ST_Distance("places"."location", here, 1)
    var query: Select<PlaceInView, Place, ()> {
        let here = center.coordinate.point
        return Place
            .where { $0.location.spatialIndexIntersects(.bounds(of: area)) && $0.location.isWithin(area) }
            .order { $0.location.distance(to: here) }
            .select {
                PlaceInView.Columns(
                    id: $0.id,
                    name: $0.name,
                    location: $0.location,
                    bearing: here.bearing(to: $0.location),
                    meters: $0.location.distance(to: here)
                )
            }
    }

    func fetch(_ db: Database) throws -> Value {
        try Value(places: query.fetchAll(db))
    }

    /// The degrees to turn to have a place in the middle: to the right, or to the left if they are negative.
    func turn(to place: PlaceInView) -> Double? {
        place.bearing.map { $0.closestTurn(to: direction.bearing) - direction.bearing }
    }
}

struct FieldOfViewView: View {
    @State private var request = Lookout()
    @Fetch(Lookout()) private var value = Lookout.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("You are at", selection: $request.center)
                Picker("You look to the", selection: $request.direction) {
                    ForEach(CompassPoint.allCases, id: \.self) { direction in
                        Text(String(describing: direction).capitalized)
                    }
                }
                Picker("You see", selection: $request.width) {
                    ForEach([30.0, 60, 90, 180], id: \.self) { width in
                        Text("\(Int(width))°")
                    }
                }
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    MapGeometry(request.area)
                        .foregroundStyle(.blue.opacity(0.2))
                        .stroke(.blue)
                    ForEach(value.places) { place in
                        Marker(place.name, coordinate: place.location)
                    }
                }
                .mapRow()
            }
            Section("In front of you") {
                if value.places.isEmpty {
                    Text("There is nothing")
                        .foregroundStyle(.secondary)
                }
                ForEach(value.places) { place in
                    LabeledContent {
                        Text(place.meters, format: .meters)
                    } label: {
                        Text(place.name)
                        Text(turn(to: place))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("In front of you")
        .task(id: request) { await requestChanged() }
    }

    private func turn(to place: PlaceInView) -> String {
        guard let degrees = request.turn(to: place).map({ Int($0.rounded()) }), degrees != 0
        else { return "Straight ahead" }
        return "\(abs(degrees))° to the \(degrees > 0 ? "right" : "left")"
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $value.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        FieldOfViewView()
    }
}
