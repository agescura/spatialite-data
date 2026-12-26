import SpatiaLiteQueries
import Testing

struct EncodedPolylineTests {
    // The example in the documentation of Google.
    private let text = "_p~iF~ps|U_ulLnnqC_mqNvxq`@"
    private let line = Geometry<LineString>(
        [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)].map { Coordinate(latitude: $0, longitude: $1) }
    )

    @Test func readsAndWritesTheExampleOfGoogle() {
        #expect(Geometry(encodedPolyline: text) == line)
        #expect(line.encodedPolyline() == text)
    }

    @Test(arguments: [0, 5, 6, 7])
    func readsWhatItWrites(precision: Int) throws {
        var generator = SystemRandomNumberGenerator()
        let factor = (0..<precision).reduce(1.0) { factor, _ in factor * 10 }
        let random = Geometry<LineString>(
            (0..<1_000).map { _ in
                Coordinate(
                    latitude: Double.random(in: -90...90, using: &generator),
                    longitude: Double.random(in: -180...180, using: &generator)
                )
            }
        )
        let read = try #require(Geometry(encodedPolyline: random.encodedPolyline(precision: precision), precision: precision))
        #expect(read.coordinates.count == random.coordinates.count)
        for (read, written) in zip(read.coordinates, random.coordinates) {
            #expect(abs(read.latitude - written.latitude) <= 0.5001 / factor)
            #expect(abs(read.longitude - written.longitude) <= 0.5001 / factor)
        }
        // The second time there is nothing to round.
        #expect(Geometry(encodedPolyline: read.encodedPolyline(precision: precision), precision: precision) == read)
    }

    @Test(arguments: [
        "_p~iF", "_p~iF~ps|", "_p~iF ~ps|U", "é", "\u{7F}", "\n", String(repeating: "~", count: 20) + "?", "~~~~~~~~~~~??",
        // Two zeros, but the first one is too long.
        String(repeating: "_", count: 12) + "??",
        // It has 6 decimals, so with 5 it goes out of the world.
        "o}~ahA_pmcC",
    ])
    func anotherTextIsNothing(text: String) {
        #expect(Geometry(encodedPolyline: text) == nil)
    }

    @Test func theEdgesOfTheWorldAreInside() {
        // A line that crosses the 180° meridian goes on until 360.
        let line = Geometry<LineString>([Coordinate(latitude: 90, longitude: 360), Coordinate(latitude: -90, longitude: -360)])
        #expect(Geometry(encodedPolyline: line.encodedPolyline()) == line)
    }

    @Test func aTextFromOutsideNeverStopsTheApp() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            let bytes = (0..<Int.random(in: 0...40, using: &generator)).map { _ in UInt8.random(in: 60...127, using: &generator) }
            for precision in [0, 5, 17, 400] {
                _ = Geometry(encodedPolyline: String(decoding: bytes, as: UTF8.self), precision: precision)
            }
        }
        #expect(Geometry(encodedPolyline: "")?.coordinates == [])
    }

    @Test func whatIsNotANumberIsLeftOut() {
        let strange = [Double.nan, .infinity, 1e300].map { Coordinate(latitude: 41, longitude: $0) }
        let line = Geometry<LineString>(strange + self.line.coordinates)
        #expect(line.encodedPolyline() == text)
    }
}
