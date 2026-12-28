#if os(iOS)
    import SpatiaLiteQueries
    import SQLiteData
    import Testing
    import UIKit

    @testable import CaseStudies

    @MainActor
    struct NearestListTests {
        @Test func theListFollowsTheStartingPoint() async throws {
            try await withDatabaseWriter { database in
                try await withWindow(NearestListViewController(center: .catalunya)) { controller in
                    let first = ["Plaça de Catalunya 0 m", "Palau de la Música 447 m", "La Boqueria 604 m"]
                    await wait { rows(of: controller).starts(with: first) }
                    #expect(rows(of: controller).starts(with: first))
                    #expect(rows(of: controller).count == 5)

                    controller.center = .sagradaFamilia
                    await wait { rows(of: controller).first == "Sagrada Família 0 m" }
                    #expect(rows(of: controller).first == "Sagrada Família 0 m")
                    #expect(rows(of: controller).count == 5)
                    // Casa Batlló is in both lists, and its cell has the new distance.
                    let casaBatllo = rows(of: controller).filter { $0.hasPrefix("Casa Batlló") }
                    #expect(casaBatllo.count == 1)
                    #expect(casaBatllo != ["Casa Batlló 669 m"])
                }
            }
        }

        @Test func theListFollowsTheDatabase() async throws {
            try await withDatabaseWriter { database in
                try await withWindow(NearestListViewController(center: .catalunya)) { controller in
                    await wait { rows(of: controller).count == 5 }
                    let location = Geometry<Point>(Center.catalunya.coordinate)
                    try await database.write { db in
                        try Place.find(1).delete().execute(db)
                        try Place.insert { Place(id: 100, name: "Fountain", location: location) }.execute(db)
                    }
                    await wait { rows(of: controller).first == "Fountain 0 m" }
                    #expect(rows(of: controller).first == "Fountain 0 m")
                    #expect(rows(of: controller).count == 5)
                }
            }
        }

        private func rows(of controller: NearestListViewController) -> [String] {
            let view: UICollectionView = controller.collectionView
            guard view.numberOfSections == 2 else { return [] }
            view.layoutIfNeeded()
            return (0..<view.numberOfItems(inSection: 1)).compactMap { row in
                let cell = view.cellForItem(at: IndexPath(item: row, section: 1))
                guard let content = cell?.contentConfiguration as? UIListContentConfiguration else { return nil }
                return "\(content.text ?? "") \(content.secondaryText ?? "")"
            }
        }
    }
#endif
