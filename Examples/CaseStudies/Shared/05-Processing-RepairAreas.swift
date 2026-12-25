import Dependencies
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to know if an area that somebody has drawn is wrong, and how to \
    repair it.

    Use the picker to choose a drawing. The orange line is what was drawn, and the green area is the \
    repaired one. With the corners in the wrong order, the two halves have opposite signs, so the \
    area is only 4 square meters. A database saves an area like that without any error, and later its \
    numbers are wrong.

    To accomplish this, `isValid()` checks the area, `invalidReason()` says what is wrong and where, \
    with the longitude first, and `makeValid()` repairs it. The result can have several parts, and it \
    is `nil` if nothing is left. `isSimple()` only knows if a line crosses itself: the edge of the \
    area with the hole does not, and the area is wrong anyway.
    """

enum DrawnArea: String, CaseIterable {
    case wrongOrder = "Corners in the wrong order"
    case tooFar = "A line that went too far"
    case holeOutside = "A hole that is outside"
    case flat = "Everything on one line"
    case good = "A good one"

    var area: Geometry<SpatiaLiteQueries.Polygon> {
        switch self {
        case .wrongOrder:
            Geometry([
                [
                    Coordinate(latitude: 41.379, longitude: 2.160),
                    Coordinate(latitude: 41.394, longitude: 2.180),
                    Coordinate(latitude: 41.379, longitude: 2.180),
                    Coordinate(latitude: 41.394, longitude: 2.160),
                ]
            ])
        case .tooFar:
            Geometry([
                [
                    Coordinate(latitude: 41.380, longitude: 2.163),
                    Coordinate(latitude: 41.380, longitude: 2.179),
                    Coordinate(latitude: 41.393, longitude: 2.179),
                    Coordinate(latitude: 41.393, longitude: 2.160),
                    Coordinate(latitude: 41.384, longitude: 2.160),
                    Coordinate(latitude: 41.377, longitude: 2.168),
                ]
            ])
        case .holeOutside:
            Geometry([
                Self.block,
                [
                    Coordinate(latitude: 41.400, longitude: 2.183),
                    Coordinate(latitude: 41.400, longitude: 2.190),
                    Coordinate(latitude: 41.406, longitude: 2.190),
                    Coordinate(latitude: 41.406, longitude: 2.183),
                ],
            ])
        case .flat:
            Geometry([
                [
                    Coordinate(latitude: 41.387, longitude: 2.160),
                    Coordinate(latitude: 41.387, longitude: 2.170),
                    Coordinate(latitude: 41.387, longitude: 2.180),
                ]
            ])
        case .good:
            Geometry([Self.block])
        }
    }

    private static let block = [
        Coordinate(latitude: 41.379, longitude: 2.160),
        Coordinate(latitude: 41.379, longitude: 2.180),
        Coordinate(latitude: 41.394, longitude: 2.180),
        Coordinate(latitude: 41.394, longitude: 2.160),
    ]
}

@Selection
struct CheckedArea: Equatable {
    let isValid: Bool
    let reason: String?
    let isEdgeSimple: Bool
    let squareMeters: Double?
    let repaired: Geometry<Surface>?
    let repairedSquareMeters: Double?
}

extension DrawnArea {
    // The SQL, where `area` is the polygon, and `repaired` is all that it takes to repair it:
    //
    // ST_UnaryUnion(ST_CollectionExtract(
    //   CASE WHEN ST_IsValidReason(EnsureClosedRings(area)) NOT LIKE 'Invalid: %'
    //     THEN GEOSMakeValid(EnsureClosedRings(area), 0) END, 3))
    //
    // SELECT ST_IsValid(area) = 1 AS "isValid",
    //   CASE ST_IsValid(area) WHEN 0 THEN ST_IsValidReason(area) END AS "reason",
    //   ST_IsSimple(ST_ExteriorRing(area)) = 1 AS "isEdgeSimple",
    //   ST_Area(ST_Transform(area, 32631)) AS "squareMeters",
    //   repaired AS "repaired",
    //   ST_Area(ST_Transform(repaired, 32631)) AS "repairedSquareMeters"
    var checked: some Statement<CheckedArea> {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        return Select(
            CheckedArea.Columns(
                isValid: area.isValid(),
                reason: area.invalidReason(),
                isEdgeSimple: area.exteriorRing().isSimple(),
                squareMeters: area.transform(to: zone).area(),
                repaired: area.makeValid().asGeometry(),
                repairedSquareMeters: area.makeValid().transform(to: zone).area()
            )
        )
    }
}

struct RepairAreasView: View {
    @State private var drawn = DrawnArea.wrongOrder
    @FetchOne private var checked: CheckedArea?

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Drawing", selection: $drawn) {
                    ForEach(DrawnArea.allCases, id: \.self) { drawn in
                        Text(drawn.rawValue)
                    }
                }
                map
            }
            if let checked {
                Section("As it was drawn") {
                    LabeledContent("Valid", value: yesOrNo(checked.isValid))
                    if let reason = checked.reason {
                        LabeledContent("What is wrong", value: reason)
                    }
                    LabeledContent("The edge crosses itself", value: yesOrNo(!checked.isEdgeSimple))
                    LabeledContent("Area", value: squareMeters(checked.squareMeters))
                }
                Section("Repaired") {
                    if let repaired = checked.repaired {
                        LabeledContent("Parts", value: "\(repaired.parts.count)")
                        LabeledContent("Area", value: squareMeters(checked.repairedSquareMeters))
                    } else {
                        Text("Nothing is left")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Repair an area")
        .task(id: drawn) { await drawnChanged() }
    }

    private var map: some View {
        Map(initialPosition: .region(.drawings), interactionModes: []) {
            ForEach(checked?.repaired?.parts ?? [], id: \.self) { part in
                MapPolygon(part)
                    .foregroundStyle(.green.opacity(0.4))
            }
            ForEach(drawn.area.coordinates, id: \.self) { ring in
                MapPolyline(Geometry<LineString>(ring + ring.prefix(1)))
                    .stroke(.orange, lineWidth: 3)
            }
        }
        .frame(height: .mapHeight)
        .listRowInsets(EdgeInsets())
    }

    private func yesOrNo(_ value: Bool) -> String {
        value ? "Yes" : "No"
    }

    private func squareMeters(_ area: Double?) -> String {
        "\((area ?? 0).formatted(.number.precision(.fractionLength(0)))) m²"
    }

    private func drawnChanged() async {
        await withErrorReporting {
            _ = try await $checked.load(drawn.checked, animation: .default)
        }
    }
}

extension MKCoordinateRegion {
    fileprivate static let drawings = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.3915, longitude: 2.175),
        span: MKCoordinateSpan(latitudeDelta: 0.036, longitudeDelta: 0.04)
    )
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        RepairAreasView()
    }
}
