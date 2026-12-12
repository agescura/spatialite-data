// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "spatialite-data",
    platforms: [
        .iOS(.v16),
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
            from: "1.9.0",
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
        .testTarget(
            name: "SpatiaLiteQueriesTests",
            dependencies: [
                "SpatiaLiteQueries",
                .product(name: "InlineSnapshotTesting", package: "swift-snapshot-testing"),
                .product(name: "StructuredQueries", package: "swift-structured-queries"),
                .product(name: "StructuredQueriesTestSupport", package: "swift-structured-queries"),
            ]
        ),
        .testTarget(
            name: "SpatiaLiteQueriesIntegrationTests",
            dependencies: [
                "SpatiaLiteData",
                "SpatiaLiteQueries",
                .product(name: "DependenciesTestSupport", package: "swift-dependencies"),
                .product(name: "SQLiteData", package: "sqlite-data"),
            ]
        ),
        .binaryTarget(
            name: "Internals",
            path: "Sources/Internals/SpatiaGIS.xcframework"
        )
    ]
)
