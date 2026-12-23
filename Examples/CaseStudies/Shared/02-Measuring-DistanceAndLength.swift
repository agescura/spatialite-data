import Dependencies
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to measure distances and lengths in meters.

    Use the picker to change what the list shows. Paral·lel goes from west to east and Meridiana \
    from south to north, and both have the same length in degrees. But Meridiana is 700 meters \
    longer, because a degree of longitude gets shorter the farther you are from the equator. The \
    third route turns, so its length is not the distance from start to end.

    To accomplish this, `length()` and `distance(to:)` measure on the ellipsoid, the real shape of \
    the Earth, and return meters. Without the ellipsoid, SQL returns degrees, which do not tell \
    you how far something is.
    """

@Selection
struct RouteMeasurement: Identifiable, Equatable {
    let id: Int
    let name: String
    let length: Double
    let degrees: Double
    let distance: Double
}

extension Route {
    // The SQL, where the last 1 asks for the ellipsoid:
    //
    // SELECT "routes"."id" AS "id", "routes"."name" AS "name",
    //   ST_Length("routes"."path", 1) AS "length",
    //   ST_Length("routes"."path") AS "degrees",
    //   ST_Distance(ST_StartPoint("routes"."path"), ST_EndPoint("routes"."path"), 1) AS "distance"
    // FROM "routes"
    // ORDER BY "routes"."id"
    static var measurements: some SelectStatement<RouteMeasurement, Route, ()> {
        Route
            .order(by: \.id)
            .select {
                RouteMeasurement.Columns(
                    id: $0.id,
                    name: $0.name,
                    length: $0.path.length(),
                    degrees: #sql("ST_Length(\($0.path))"),
                    distance: $0.path.startPoint().distance(to: $0.path.endPoint())
                )
            }
    }
}

struct DistanceAndLengthView: View {
    @State private var measure = Measure.length
    @FetchAll(Route.measurements) private var routes

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Show", selection: $measure) {
                    ForEach(Measure.allCases, id: \.self) { measure in
                        Text(measure.rawValue)
                    }
                }
            }
            Section("Routes") {
                ForEach(routes) { route in
                    LabeledContent(route.name, value: route.text(measure))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Distances")
    }
}

enum Measure: String, CaseIterable {
    case length = "Length"
    case degrees = "Length in degrees"
    case distance = "Start to end"
}

extension RouteMeasurement {
    fileprivate func text(_ measure: Measure) -> String {
        switch measure {
        case .length: "\(Int(length.rounded())) m"
        case .degrees: "\(degrees.formatted(.number.precision(.fractionLength(4))))°"
        case .distance: "\(Int(distance.rounded())) m"
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        DistanceAndLengthView()
    }
}
