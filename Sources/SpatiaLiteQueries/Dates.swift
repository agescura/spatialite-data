import Foundation
import StructuredQueriesCore

// A measure is only a number. The files, Core Location and these functions agree on what it is for a time: the seconds
// since 1970.

extension MeasuredCoordinate {
    /// A position with its time: the measure is the seconds since 1970.
    public init(_ coordinate: Coordinate, date: Date) {
        self.init(coordinate, measure: date.timeIntervalSince1970)
    }

    /// When somebody was there, if the measure is the seconds since 1970.
    public var date: Date {
        get { Date(timeIntervalSince1970: measure) }
        set { measure = newValue.timeIntervalSince1970 }
    }
}

extension ElevatedMeasuredCoordinate {
    /// A position with its elevation and its time: the measure is the seconds since 1970.
    public init(_ coordinate: Coordinate, elevation: Double, date: Date) {
        self.init(coordinate, elevation: elevation, measure: date.timeIntervalSince1970)
    }

    /// When somebody was there, if the measure is the seconds since 1970.
    public var date: Date {
        get { Date(timeIntervalSince1970: measure) }
        set { measure = newValue.timeIntervalSince1970 }
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: SingleLine & Measured {
    /// Where somebody was at a time, if the measures of the line are the seconds since 1970. It is the same as
    /// `point(atMeasure:)`, so it is `NULL` before the start and after the end.
    public func point(
        at date: Date
    ) -> SQLQueryExpression<Spatial<QueryValue.Shape.PointShape, QueryValue.Reference, Nullable>> {
        point(atMeasure: date.timeIntervalSince1970)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal & Measured {
    /// The part of the line between two times, if its measures are the seconds since 1970. It is the same as
    /// `portion(fromMeasure:toMeasure:)`, so it has only the positions of the line.
    public func portion(from start: Date, to end: Date) -> SQLQueryExpression<Spatial<CurvesM, QueryValue.Reference, Nullable>> {
        portion(fromMeasure: start.timeIntervalSince1970, toMeasure: end.timeIntervalSince1970)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Shape: Lineal & Measured, QueryValue.Shape.PointShape == PointZM {
    /// The part of the line between two times, with its elevation, if its measures are the seconds since 1970. It is the same
    /// as `portion(fromMeasure:toMeasure:)`, so it has only the positions of the line.
    public func portion(from start: Date, to end: Date) -> SQLQueryExpression<Spatial<CurvesZM, QueryValue.Reference, Nullable>> {
        portion(fromMeasure: start.timeIntervalSince1970, toMeasure: end.timeIntervalSince1970)
    }
}
