// swift-tools-version: 6.0
import PackageDescription

// Run from the repository root:
//   swift run -c release --package-path Benchmarks
let package = Package(
    name: "AppLoggerBenchmarks",
    platforms: [.macOS(.v13)],
    dependencies: [.package(path: "..")],
    targets: [
        .executableTarget(
            name: "AppLoggerBenchmarks",
            dependencies: [
                .product(name: "AppLoggerCore", package: "AppLoggerKit"),
                .product(name: "AppLoggerOSLog", package: "AppLoggerKit"),
                .product(name: "AppLoggerFile", package: "AppLoggerKit"),
            ])
    ],
    swiftLanguageModes: [.v6]
)
