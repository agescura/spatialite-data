// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "spatialite-data",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
        .tvOS(.v16),
        .visionOS(.v1),
        .watchOS(.v9),
    ],
    products: [
        .library(
            name: "SpatiaLiteData",
            targets: ["SpatiaLiteData"]
        ),
        .library(
            name: "SpatiaLiteQueries",
            targets: ["SpatiaLiteQueries"]
        ),
        .library(
            name: "SpatiaLiteCoreLocation",
            targets: ["SpatiaLiteCoreLocation"]
        ),
        .library(
            name: "SpatiaLiteMapKit",
            targets: ["SpatiaLiteMapKit"]
        ),
    ],
    traits: [
        .trait(
            name: "CasePaths",
            description: "Introduce support for enum tables."
        ),
        .trait(
            name: "ColumnCoding",
            description: "Align the Codable coding of tables and selections with their column names."
        ),
        .trait(
            name: "LazyInitializableByDefault",
            description: "Optionalize draft properties that have no default."
        ),
        .trait(
            name: "SuppressPlatformSQLiteAvailability",
            description: """
            Suppress '@available' checks on APIs that depend on a newer version of SQLite than the one \
            bundled with the platform.
            """
        ),
        .trait(
            name: "StrictDecoding",
            description: """
            Throw an error, rather than coerce, when decoding a column whose storage type does not \
            match the expected type.
            """
        ),
        .trait(
            name: "Tagged",
            description: "Introduce SQLiteData conformances to the swift-tagged package."
        ),
        .trait(
            name: "SQLiteDataTagged",
            description: "A deprecated alias for the 'Tagged' trait.",
            enabledTraits: ["Tagged"]
        ),
    ],
    dependencies: [
        .package(
            url: "https://github.com/pointfreeco/sqlite-data",
            from: "1.10.0",
            traits: [
                .trait(name: "CasePaths", condition: .when(traits: ["CasePaths"])),
                .trait(name: "ColumnCoding", condition: .when(traits: ["ColumnCoding"])),
                .trait(
                    name: "LazyInitializableByDefault",
                    condition: .when(traits: ["LazyInitializableByDefault"])
                ),
                .trait(
                    name: "SuppressPlatformSQLiteAvailability",
                    condition: .when(traits: ["SuppressPlatformSQLiteAvailability"])
                ),
                .trait(name: "StrictDecoding", condition: .when(traits: ["StrictDecoding"])),
                .trait(name: "Tagged", condition: .when(traits: ["Tagged"])),
            ]
        ),
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.17.2"),
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.19.7"),
        .package(url: "https://github.com/pointfreeco/swift-structured-queries", from: "0.39.2"),
    ],
    targets: [
        .target(
            name: "SpatiaLiteData",
            dependencies: [
                "Internals",
                .product(
                    name: "SQLiteData",
                    package: "sqlite-data"
                )
            ],
            resources: [
                .copy("Resources/proj.db")
            ],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedLibrary("z"),
                .linkedLibrary("iconv")
            ]
        ),
        .testTarget(
            name: "SpatiaLiteDataTests",
            dependencies: [
                "SpatiaLiteData",
                .product(
                    name: "SQLiteData",
                    package: "sqlite-data"
                ),
            ]
        ),
        .target(
            name: "SpatiaLiteQueries",
            dependencies: [
                .product(name: "StructuredQueriesCore", package: "swift-structured-queries"),
            ]
        ),
        .target(
            name: "SpatiaLiteCoreLocation",
            dependencies: ["SpatiaLiteQueries"]
        ),
        .testTarget(
            name: "SpatiaLiteCoreLocationTests",
            dependencies: ["SpatiaLiteCoreLocation", "SpatiaLiteQueries"]
        ),
        .target(
            name: "SpatiaLiteMapKit",
            dependencies: ["SpatiaLiteCoreLocation", "SpatiaLiteQueries"]
        ),
        .testTarget(
            name: "SpatiaLiteMapKitTests",
            dependencies: ["SpatiaLiteMapKit", "SpatiaLiteQueries"]
        ),
        .testTarget(
            name: "SpatiaLiteQueriesTests",
            dependencies: [
                "SpatiaLiteQueries",
                // swift-snapshot-testing does not build for visionOS and watchOS.
                .product(
                    name: "InlineSnapshotTesting",
                    package: "swift-snapshot-testing",
                    condition: .when(platforms: [.iOS, .macOS, .tvOS])
                ),
                .product(name: "StructuredQueries", package: "swift-structured-queries"),
                .product(
                    name: "StructuredQueriesTestSupport",
                    package: "swift-structured-queries",
                    condition: .when(platforms: [.iOS, .macOS, .tvOS])
                ),
            ]
        ),
        .testTarget(
            name: "SpatiaLiteQueriesIntegrationTests",
            dependencies: [
                "SpatiaLiteCoreLocation",
                "SpatiaLiteData",
                "SpatiaLiteQueries",
                .product(name: "DependenciesTestSupport", package: "swift-dependencies"),
                .product(name: "SQLiteData", package: "sqlite-data"),
            ]
        ),
        .testTarget(
            name: "SpatiaLiteMainActorTests",
            dependencies: [
                "SpatiaLiteData",
                "SpatiaLiteQueries",
                .product(name: "SQLiteData", package: "sqlite-data"),
            ],
            // The default isolation of a new Xcode app.
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .binaryTarget(
            name: "Internals",
            url: "https://github.com/agescura/spatialite-data/releases/download/0.7.0/SpatiaGIS.xcframework.zip",
            checksum: "eae151a40f3eef398aaf76c1d6242bad378f4f8bc725e9be454ce418003362ee"
        )
    ]
)
