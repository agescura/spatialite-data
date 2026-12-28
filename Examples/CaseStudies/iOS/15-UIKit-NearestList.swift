#if os(iOS)
    import Dependencies
    import IssueReporting
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to show a query in a list of UIKit, and how the list follows \
        the database.

        Use the picker to change the starting point. The places move to their new position, and the \
        ones that are not among the closest any more go away.

        To accomplish this, the `UICollectionViewController` has a `@FetchAll` property, the same as a \
        view of SwiftUI. It reads the places in `updateProperties()`, so UIKit calls that method \
        again when the query has other rows, and a diffable data source moves the cells. The items are \
        the ids of the places: if a place is only at another distance, its cell stays and changes the \
        text.
        """

    final class NearestListViewController: UICollectionViewController {
        nonisolated enum Section: Hashable {
            case about, places
        }

        nonisolated enum Item: Hashable {
            case about
            case place(Place.ID)
        }

        var center: Center {
            didSet {
                if center != oldValue { load() }
            }
        }
        private(set) var loading: Task<Void, Never>?
        @FetchAll(Place.none.select { NearestPlace.Columns(id: $0.id, name: $0.name, distance: 0) }) private var places
        private var shown: [Place.ID: NearestPlace] = [:]
        private lazy var dataSource = makeDataSource()

        init(center: Center) {
            self.center = center
            let configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            collectionView.dataSource = dataSource
            collectionView.allowsSelection = false
            load()
        }

        private func load() {
            loading?.cancel()
            loading = Task { [$places, center] in
                await withErrorReporting {
                    _ = try await $places.load(Place.nearest(5, to: center.coordinate), animation: .default)
                }
            }
        }

        /// UIKit calls it again when the places change, because it reads them.
        override func updateProperties() {
            super.updateProperties()
            let places = places
            let changed = places.filter { shown[$0.id] != nil && shown[$0.id] != $0 }
            shown = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })

            var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
            snapshot.appendSections([.about, .places])
            snapshot.appendItems([.about], toSection: .about)
            snapshot.appendItems(places.map { .place($0.id) }, toSection: .places)
            snapshot.reconfigureItems(changed.map { .place($0.id) })
            dataSource.apply(snapshot, animatingDifferences: view.window != nil)
        }

        private func makeDataSource() -> UICollectionViewDiffableDataSource<Section, Item> {
            let about = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, _ in
                cell.contentConfiguration = UIHostingConfiguration { AboutView(readMe: readMe) }
            }
            let place = UICollectionView.CellRegistration<UICollectionViewListCell, NearestPlace> { cell, _, place in
                var content = UIListContentConfiguration.valueCell()
                content.text = place.name
                content.secondaryText = "\(Int(place.distance.rounded())) m"
                cell.contentConfiguration = content
            }
            return UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] view, path, item in
                switch item {
                case .about:
                    view.dequeueConfiguredReusableCell(using: about, for: path, item: item)
                case .place(let id):
                    view.dequeueConfiguredReusableCell(using: place, for: path, item: self?.shown[id])
                }
            }
        }
    }

    struct NearestList: UIViewControllerRepresentable {
        let center: Center

        func makeUIViewController(context: Context) -> NearestListViewController {
            NearestListViewController(center: center)
        }

        func updateUIViewController(_ controller: NearestListViewController, context: Context) {
            controller.center = center
        }
    }

    struct NearestListView: View {
        @State private var center = Center.catalunya

        var body: some View {
            NearestList(center: center)
                .ignoresSafeArea()
                .navigationTitle("The closest places")
                .toolbar {
                    Picker("From", selection: $center) {
                        ForEach(Center.allCases, id: \.self) { center in
                            Text(center.rawValue)
                        }
                    }
                }
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            NearestListView()
        }
    }
#endif
