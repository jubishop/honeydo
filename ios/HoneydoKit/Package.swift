// swift-tools-version: 6.4

import PackageDescription

let swiftSettings: [SwiftSetting] = [
  .defaultIsolation(nil),
  .strictMemorySafety(),
  .treatAllWarnings(as: .error),
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
  .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
  name: "HoneydoKit",
  platforms: [.iOS(.v27), .macOS(.v27)],
  products: [
    .library(name: "HoneydoKit", targets: ["HoneydoKit"])
  ],
  dependencies: [
    .package(path: "../../shared"),
    .package(path: "../../Packages/AppSync"),
    .package(path: "../../Packages/AppSyncPhone"),
    .package(path: "../../Packages/AppTelemetry"),
    .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
    // The SDK AppTelemetry starts, whose exact pin there picks the version.
    .package(url: "https://github.com/getsentry/sentry-cocoa.git", from: "9.37.0"),
  ],
  targets: [
    .target(
      name: "HoneydoKit",
      dependencies: [
        .product(name: "AppSync", package: "AppSync"),
        .product(name: "AppSyncPhone", package: "AppSyncPhone"),
        .product(name: "AppTelemetry", package: "AppTelemetry"),
        .product(name: "GRDB", package: "GRDB.swift"),
        .product(name: "HoneydoSync", package: "shared"),
        .product(name: "Sentry", package: "sentry-cocoa"),
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "HoneydoKitTests",
      dependencies: [
        "HoneydoKit",
        .product(name: "AppSync", package: "AppSync"),
        .product(name: "AppSyncPhone", package: "AppSyncPhone"),
        .product(name: "GRDB", package: "GRDB.swift"),
        .product(name: "HoneydoSync", package: "shared"),
        .product(name: "Sentry", package: "sentry-cocoa"),
      ],
      swiftSettings: swiftSettings
    ),
  ],
  swiftLanguageModes: [.v6]
)
