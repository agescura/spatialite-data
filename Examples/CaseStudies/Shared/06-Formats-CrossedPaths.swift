import Charts
import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to know if two people met, and not only if they went through the \
    same places.

    One person goes up to the castle, and the other one comes down the same way. Use the picker to \
    change when the second one leaves. The chart shows how far from each other they are, and the map \
    where they are closest. If the second one leaves an hour later, the way is the same, but they are \
    never there at the same time.

    To accomplish this, `minMeasure()` and `maxMeasure()` say when both are on the way. A recursive \
    query goes through that time, 5 seconds in each step, and `point(atMeasure:)` gives the position \
    of each person at the same moment. `distance(to:)` measures between them, and needs meters, so \
    `transform(to:)` projects both.
    """

/// A moment when both are on the way.
@Selection
struct SharedMoment: Equatable {
    let time: Double
    /// When one of them arrives.
    let end: Double
}

@Selection
struct Encounter: Equatable {
    let time: Double
    let meters: Double?
    let place: Geometry<PointZ>?
}

private enum First: AliasName {}
private enum Second: AliasName {}

extension Encounter {
    static let secondsInEachStep = 5.0

    // The SQL if the second hike leaves 60 seconds later, where `first` and `second` are where
    // `point(atMeasure:)` says that each person is:
    //
    // WITH "sharedMoments" AS (
    //   SELECT max(ST_MinM("firsts"."path"), ST_MinM("seconds"."path") + 60.0) AS "time",
    //     min(ST_MaxM("firsts"."path"), ST_MaxM("seconds"."path") + 60.0) AS "end"
    //   FROM "timedHikes" AS "firsts"
    //   JOIN "timedHikes" AS "seconds" ON ("seconds"."id") = (2)
    //   WHERE (("firsts"."id") = (1))
    //   UNION ALL
    //   SELECT ("sharedMoments"."time") + (5.0) AS "time", "sharedMoments"."end" AS "end"
    //   FROM "sharedMoments"
    //   WHERE ((("sharedMoments"."time") + (5.0)) <= ("sharedMoments"."end"))
    // )
    // SELECT "sharedMoments"."time" AS "time",
    //   ST_Distance(ST_Transform(first, 32631), ST_Transform(second, 32631)) AS "meters",
    //   CastToXYZ(first) AS "place"
    // FROM "sharedMoments"
    // JOIN "timedHikes" AS "firsts" ON ("firsts"."id") = (1)
    // JOIN "timedHikes" AS "seconds" ON ("seconds"."id") = (2)
    // WHERE (("sharedMoments"."time") <= ("sharedMoments"."end"))
    // ORDER BY "sharedMoments"."time"
    static func all(delay: Double) -> some Statement<Encounter> {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        return With {
            TimedHike.as(First.self)
                .where { $0.id.eq(1) }
                .join(TimedHike.as(Second.self).all) { _, seconds in seconds.id.eq(2) }
                .select { firsts, seconds in
                    SharedMoment.Columns(
                        time: #sql("max(\(firsts.path.minMeasure()), \(seconds.path.minMeasure()) + \(delay))"),
                        end: #sql("min(\(firsts.path.maxMeasure()), \(seconds.path.maxMeasure()) + \(delay))")
                    )
                }
                .union(
                    all: true,
                    SharedMoment
                        .where { ($0.time + secondsInEachStep).lte($0.end) }
                        .select { SharedMoment.Columns(time: $0.time + secondsInEachStep, end: $0.end) }
                )
        } query: {
            SharedMoment
                .where { $0.time.lte($0.end) }
                .order(by: \.time)
                .join(TimedHike.as(First.self).all) { _, firsts in firsts.id.eq(1) }
                .join(TimedHike.as(Second.self).all) { _, _, seconds in seconds.id.eq(2) }
                .select { moments, firsts, seconds in
                    let first = firsts.path.point(atMeasure: moments.time)
                    let second = seconds.path.point(atMeasure: moments.time - delay)
                    return Encounter.Columns(
                        time: moments.time,
                        meters: first.transform(to: zone).distance(to: second.transform(to: zone)),
                        place: first.withoutMeasures().asGeometry()
                    )
                }
        }
    }
}

extension [Encounter] {
    var closest: Encounter? {
        self.min { ($0.meters ?? .infinity) < ($1.meters ?? .infinity) }
    }
}

struct CrossedPathsView: View {
    @State private var minutesLater = 0.0
    @FetchAll(TimedHike.order(by: \.id)) private var hikes
    @FetchAll private var encounters: [Encounter]

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("The second one leaves", selection: $minutesLater) {
                    Text("As planned").tag(0.0)
                    ForEach([5.0, 15, 60], id: \.self) { minutes in
                        Text("\(Int(minutes)) min later").tag(minutes)
                    }
                }
                Map(initialPosition: .region(.montjuic), interactionModes: []) {
                    ForEach(hikes) { hike in
                        MapPolyline(hike.path)
                            .stroke(hike.id == 1 ? .blue : .orange, lineWidth: 3)
                    }
                    if let place = encounters.closest?.place {
                        Annotation("", coordinate: CLLocationCoordinate2D(place.coordinates.coordinate)) {
                            Image(systemName: "person.2.circle.fill")
                                .font(.title)
                                .foregroundStyle(.white, .green)
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            if let closest = encounters.closest, let meters = closest.meters {
                Section("Closest") {
                    LabeledContent("Time", value: time(closest.time))
                    LabeledContent("Between them", value: text(meters))
                    LabeledContent("Elevation", value: text(closest.place?.coordinates.elevation ?? 0))
                }
                Section("Meters between them") {
                    Chart(encounters, id: \.time) { encounter in
                        LineMark(
                            x: .value("Time", Date(timeIntervalSince1970: encounter.time)),
                            y: .value("Meters", encounter.meters ?? 0)
                        )
                    }
                    .frame(height: .mapHeight / 2)
                    .padding(.vertical)
                    #if os(tvOS)
                        .focusable()
                    #endif
                }
            } else {
                Section {
                    Text("They were never on the way at the same time")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Crossed paths")
        .task(id: minutesLater) { await minutesLaterChanged() }
    }

    private func time(_ seconds: Double) -> String {
        Date(timeIntervalSince1970: seconds).formatted(date: .omitted, time: .standard)
    }

    private func text(_ meters: Double) -> String {
        "\(meters.formatted(.number.precision(.fractionLength(0)))) m"
    }

    private func minutesLaterChanged() async {
        await withErrorReporting {
            _ = try await $encounters.load(Encounter.all(delay: minutesLater * 60), animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        CrossedPathsView()
    }
}
