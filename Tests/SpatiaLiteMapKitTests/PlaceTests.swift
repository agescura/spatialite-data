import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SwiftUI
import Testing

struct PlaceTests {
    private let here = Coordinate(latitude: 41.387, longitude: 2.17)

    private var places: [any MapPlace] {
        let elevated = ElevatedCoordinate(here, elevation: 10)
        let measured = MeasuredCoordinate(here, measure: 1_000)
        let both = ElevatedMeasuredCoordinate(here, elevation: 10, measure: 1_000)
        return [
            here, elevated, measured, both,
            Geometry<SpatiaLiteQueries.Point>(here), Geometry<PointZ>(elevated), Geometry<PointM>(measured),
            Geometry<PointZM>(both),
        ]
    }

    @Test func aPlaceIsAnAnnotationForAMapView() {
        for place in places {
            let annotation = MKPointAnnotation(place, title: "Font", subtitle: "Aigua potable")
            #expect(Coordinate(annotation.coordinate) == here)
            #expect(annotation.title == "Font")
            #expect(annotation.subtitle == "Aigua potable")
        }
        #expect(MKPointAnnotation(here).title == nil)
    }

    @Test func aPlaceIsTheCenterOfACircle() {
        for place in places {
            let circle = MKCircle(center: place, radius: 500)
            #expect(abs(circle.coordinate.latitude - 41.387) < 1e-9)
            #expect(abs(circle.coordinate.longitude - 2.17) < 1e-9)
            #expect(circle.radius == 500)
        }
    }

    // A String as the title would lose the translation, and it would be another type of text.
    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    @MainActor @Test func theContentIsTheOneOfMapKit() {
        let coordinate = CLLocationCoordinate2D(here)
        let name = "Font"
        let point = Geometry<SpatiaLiteQueries.Point>(here)
        #expect(text(Marker("Font", coordinate: point)) == text(Marker("Font", coordinate: coordinate)))
        #expect(text(Marker(name, coordinate: point)) == text(Marker(name, coordinate: coordinate)))
        #expect(text(Marker("Font", coordinate: point)) != text(Marker(name, coordinate: point)))
        #expect(
            text(Marker("Font", systemImage: "drop", coordinate: here))
                == text(Marker("Font", systemImage: "drop", coordinate: coordinate))
        )
        #expect(
            text(Marker(name, systemImage: "drop", coordinate: here))
                == text(Marker(name, systemImage: "drop", coordinate: coordinate))
        )
        #expect(
            text(Marker("Font", systemImage: "drop", coordinate: here))
                != text(Marker(name, systemImage: "drop", coordinate: here))
        )
        // The Annotation of MapKit takes a title that is written in the code as a String, and does not translate it.
        let key: LocalizedStringKey = "Font"
        #expect(
            text(Annotation("Font", coordinate: point, anchor: .top) { Circle() })
                == text(Annotation(key, coordinate: coordinate, anchor: .top) { Circle() })
        )
        #expect(
            text(Annotation(name, coordinate: point) { Circle() })
                == text(Annotation(name, coordinate: coordinate) { Circle() })
        )
        #expect(
            text(Annotation("Font", coordinate: point) { Circle() }) != text(Annotation(name, coordinate: point) { Circle() })
        )
        #expect(text(MapCircle(center: point, radius: 500)) == text(MapCircle(center: coordinate, radius: 500)))
        #expect(text(MapCircle(center: point, radius: 500)) != text(MapCircle(center: point, radius: 501)))
    }

    // The initializers of MapKit still know what this is.
    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    @MainActor @Test func aCoordinateCanBeWrittenWithoutItsName() {
        #expect(
            text(Marker("Font", coordinate: .init(latitude: 41.387, longitude: 2.17))) == text(Marker("Font", coordinate: here))
        )
    }

    private func text(_ content: Any) -> String {
        var text = ""
        dump(content, to: &text)
        // On tvOS it has the address in memory of the title, and that is another one each time.
        return text.replacing(/0x[0-9a-f]+/, with: "")
    }
}
