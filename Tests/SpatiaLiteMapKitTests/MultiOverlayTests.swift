import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SwiftUI
import Testing

struct MultiOverlayTests {
    private let square = [(0.0, 0.0), (0.0, 4.0), (4.0, 4.0), (4.0, 0.0), (0.0, 0.0)].map(Coordinate.init(latitude:longitude:))
    private let hole = [(1.0, 1.0), (1.0, 2.0), (2.0, 2.0), (1.0, 1.0)].map(Coordinate.init(latitude:longitude:))
    private let island = [(6.0, 6.0), (6.0, 7.0), (7.0, 7.0), (6.0, 6.0)].map(Coordinate.init(latitude:longitude:))

    private func elevated(_ line: [Coordinate]) -> [ElevatedCoordinate] {
        line.map { ElevatedCoordinate($0, elevation: 100) }
    }

    private func measured(_ line: [Coordinate]) -> [MeasuredCoordinate] {
        line.map { MeasuredCoordinate($0, measure: 1_000) }
    }

    private func both(_ line: [Coordinate]) -> [ElevatedMeasuredCoordinate] {
        line.map { ElevatedMeasuredCoordinate($0, elevation: 100, measure: 1_000) }
    }

    @Test func everyShapeOfLinesIsOneOverlay() {
        let several = [
            MKMultiPolyline(Geometry<MultiLineString>([square, island])),
            MKMultiPolyline(Geometry<Curves>([square, island])),
            MKMultiPolyline(Geometry<MultiLineStringZ>([elevated(square), elevated(island)])),
            MKMultiPolyline(Geometry<CurvesZ>([elevated(square), elevated(island)])),
            MKMultiPolyline(Geometry<MultiLineStringM>([measured(square), measured(island)])),
            MKMultiPolyline(Geometry<CurvesM>([measured(square), measured(island)])),
            MKMultiPolyline(Geometry<MultiLineStringZM>([both(square), both(island)])),
            MKMultiPolyline(Geometry<CurvesZM>([both(square), both(island)])),
        ]
        for overlay in several {
            #expect(overlay.polylines.map(\.pointCount) == [5, 4])
            #expect(overlay.polylines[1].boundingMapRect == MKPolyline(Geometry<LineString>(island)).boundingMapRect)
        }
        let single = [
            MKMultiPolyline(Geometry<LineString>(square)),
            MKMultiPolyline(Geometry<LineStringZ>(elevated(square))),
            MKMultiPolyline(Geometry<LineStringM>(measured(square))),
            MKMultiPolyline(Geometry<LineStringZM>(both(square))),
        ]
        for overlay in single {
            #expect(overlay.polylines.map(\.pointCount) == [5])
        }
        #expect(MKMultiPolyline(Geometry<Curves>([])).polylines.isEmpty)
    }

    @Test func everyShapeOfAreasIsOneOverlayWithItsHoles() {
        let several = [
            MKMultiPolygon(Geometry<MultiPolygon>([[square, hole], [island]])),
            MKMultiPolygon(Geometry<Surface>([[square, hole], [island]])),
            MKMultiPolygon(Geometry<MultiPolygonZ>([[elevated(square), elevated(hole)], [elevated(island)]])),
        ]
        for overlay in several {
            #expect(overlay.polygons.map(\.pointCount) == [5, 4])
            #expect(overlay.polygons.map { $0.interiorPolygons?.count ?? 0 } == [1, 0])
        }
        let single = [
            MKMultiPolygon(Geometry<SpatiaLiteQueries.Polygon>([square, hole])),
            MKMultiPolygon(Geometry<PolygonZ>([elevated(square), elevated(hole)])),
        ]
        for overlay in single {
            #expect(overlay.polygons.map(\.pointCount) == [5])
            #expect(overlay.polygons[0].interiorPolygons?.map(\.pointCount) == [4])
        }
        #expect(MKMultiPolygon(Geometry<Surface>([])).polygons.isEmpty)
    }

    @Test func allTheRowsAreOneOverlay() {
        let lines = MKMultiPolyline([square, hole, island].map { Geometry<LineString>($0) })
        #expect(lines.polylines.map(\.pointCount) == [5, 4, 4])
        let areas = MKMultiPolygon([Geometry<MultiPolygon>([[square, hole], [island]]), Geometry<MultiPolygon>([[island]])])
        #expect(areas.polygons.map(\.pointCount) == [5, 4, 4])
        #expect(areas.polygons.map { $0.interiorPolygons?.count ?? 0 } == [1, 0, 0])
        #expect(MKMultiPolyline([Geometry<Curves>]()).polylines.isEmpty)
    }

    @Test func eachLineCanCrossThe180Meridian() {
        let ferries = Geometry<MultiLineString>(
            [[179, -179], [-179, 179]].map { $0.map { Coordinate(latitude: 10, longitude: $0) } }
        )
        for line in MKMultiPolyline(ferries).polylines {
            #expect(abs(line.boundingMapRect.width / MKMapSize.world.width - 2.0 / 360) < 1e-9)
        }
    }

    // It only draws in the map of an app, so this is what it accepts.
    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    @MainActor @Test func aMapTakesTheGeometriesAsTheyComeFromAQuery() {
        let covered: Geometry<Surface>? = Geometry([[square, hole], [island]])
        let nothing: Geometry<CurvesZM>? = nil
        _ = Map {
            MapGeometry(covered).foregroundStyle(.blue.opacity(0.4)).stroke(.blue, lineWidth: 2)
            MapGeometry(nothing).stroke(.red, lineWidth: 5)
            MapGeometry(Geometry<LineString>(square), contourStyle: .geodesic).stroke(.green, lineWidth: 5)
            MapGeometry(Geometry<PolygonZ>([elevated(square)]))
        }
    }
}

extension MKMapRect: @retroactive Equatable {
    public static func == (lhs: MKMapRect, rhs: MKMapRect) -> Bool {
        MKMapRectEqualToRect(lhs, rhs)
    }
}
