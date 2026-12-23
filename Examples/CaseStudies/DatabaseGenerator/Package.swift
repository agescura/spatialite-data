// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "DatabaseGenerator",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(name: "spatialite-data", path: "../../.."),
        .package(url: "https://github.com/pointfreeco/sqlite-data", from: "1.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "DatabaseGenerator",
            dependencies: [
                .product(name: "SpatiaLiteData", package: "spatialite-data"),
                .product(name: "SpatiaLiteQueries", package: "spatialite-data"),
                .product(name: "SQLiteData", package: "sqlite-data"),
            ],
            path: "Sources"
        )
    ]
)
