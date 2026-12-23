import Dependencies
import Foundation
import IssueReporting
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to see what is around you with a glance at the wrist.

    Turn the Digital Crown to search closer or farther away. The screen shows the three closest \
    places, and how many more there are. The button with somebody walking simulates that you are in \
    Plaça de Catalunya.

    To accomplish this, `isWithin(meters:of:)` chooses the places with the spatial index, and \
    `distance(to:)` sorts them. It is the same query as in "What is near me?", with the radius from \
    `digitalCrownRotation`. One position is enough, so the location stops as soon as it comes.
    """

@Observable
final class AroundMeModel {
    /// The radius. A turn of the Digital Crown adds some units, whatever the step is, so the crown
    /// changes hundreds of meters and not meters.
    var hundreds = 5.0
    var isSimulated = false
    private(set) var position: Coordinate?
    private(set) var isDenied = false

    @ObservationIgnored @FetchAll var places: [NearbyPlace]
    @ObservationIgnored @Dependency(LocationClient.self) private var location

    var meters: Double {
        hundreds * 100
    }

    func task() async {
        let location = isSimulated ? .simulated(.walk) : location
        isDenied = false
        do {
            for try await position in location.positions(false) {
                self.position = position.coordinate
                break
            }
            try await search()
        } catch is CancellationError {
        } catch LocationError.denied {
            isDenied = true
        } catch {
            reportIssue(error)
        }
    }

    func radiusChanged() async {
        await withErrorReporting {
            try await search()
        }
    }

    private func search() async throws {
        guard let position else { return }
        try await $places.load(Place.nearby(position, meters: meters), animation: .default)
    }
}

struct AroundMeView: View {
    @State private var model = AroundMeModel()

    var body: some View {
        VStack(alignment: .leading) {
            Text("\(Int(model.meters)) m")
                .font(.title2)
                .foregroundStyle(.orange)
            if model.isDenied {
                Text("Allow the location in Settings, or simulate a walk.")
            } else if model.position == nil {
                ProgressView()
            } else if model.places.isEmpty {
                Text("There is nothing so close.")
            } else {
                ForEach(model.places.prefix(3)) { place in
                    LabeledContent(place.name, value: "\(Int(place.distance.rounded())) m")
                        .lineLimit(1)
                }
                if model.places.count > 3 {
                    Text("And \(model.places.count - 3) more")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .scenePadding(.horizontal)
        .focusable()
        .digitalCrownRotation(
            detent: $model.hundreds,
            from: 1,
            through: 30,
            by: 1,
            sensitivity: .low
        )
        .navigationTitle("Nearby")
        .caseStudyToolbar(readMe: readMe, isSimulated: $model.isSimulated)
        .task(id: model.isSimulated) { await model.task() }
        .task(id: model.hundreds) { await model.radiusChanged() }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        AroundMeView()
    }
}
