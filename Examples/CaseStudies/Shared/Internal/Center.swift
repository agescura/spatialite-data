import SpatiaLiteQueries

enum Center: String, CaseIterable {
    case catalunya = "Plaça de Catalunya"
    case sagradaFamilia = "Sagrada Família"

    var coordinate: Coordinate {
        switch self {
        case .catalunya: Coordinate(latitude: 41.3870, longitude: 2.1700)
        case .sagradaFamilia: Coordinate(latitude: 41.4036, longitude: 2.1744)
        }
    }
}
