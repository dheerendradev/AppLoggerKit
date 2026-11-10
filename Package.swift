// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppLoggerKit",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
        .macCatalyst(.v16),
    ],
    products: [
        .library(name: "AppLoggerCore", targets: ["AppLoggerCore"]),
        .library(name: "AppLoggerOSLog", targets: ["AppLoggerOSLog"]),
        .library(name: "AppLoggerFile", targets: ["AppLoggerFile"]),
        .library(name: "AppLoggerUI", targets: ["AppLoggerUI"]),
        .library(name: "AppLoggerTesting", targets: ["AppLoggerTesting"]),
    ],
    targets: [
        // Logger API, levels, records, metadata, redaction, configuration, destination protocol,
        // console destination. Foundation only.
        .target(name: "AppLoggerCore"),
        // Apple unified logging (os.Logger) destination and level mapping.
        .target(name: "AppLoggerOSLog", dependencies: ["AppLoggerCore"]),
        // JSON Lines file destination, rotation, retention, reader, search and export.
        .target(name: "AppLoggerFile", dependencies: ["AppLoggerCore"]),
        // Optional SwiftUI/UIKit viewer and share helpers. Production code doesn't need it.
        .target(name: "AppLoggerUI", dependencies: ["AppLoggerCore", "AppLoggerFile"]),
        // In-memory destinations and helpers for the host app's tests.
        .target(name: "AppLoggerTesting", dependencies: ["AppLoggerCore"]),

        .testTarget(name: "AppLoggerCoreTests", dependencies: ["AppLoggerCore", "AppLoggerTesting"]),
        .testTarget(name: "AppLoggerOSLogTests", dependencies: ["AppLoggerOSLog"]),
        .testTarget(name: "AppLoggerFileTests", dependencies: ["AppLoggerFile", "AppLoggerTesting"]),
        .testTarget(name: "AppLoggerUITests", dependencies: ["AppLoggerUI", "AppLoggerTesting"]),
        .testTarget(name: "AppLoggerTestingTests", dependencies: ["AppLoggerTesting"]),
    ],
    swiftLanguageModes: [.v6]
)
