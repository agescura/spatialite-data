import SpatiaLiteQueries

// macOS has a Point and a Polygon of its own, from the time of QuickDraw, and then the compiler does not know which one is
// it. The names of the app come before the ones of any library.
typealias Point = SpatiaLiteQueries.Point
typealias Polygon = SpatiaLiteQueries.Polygon
