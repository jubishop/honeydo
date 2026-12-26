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
  name: "HoneydoServer",
  platforms: [.macOS(.v27)],
  products: [
    .library(name: "HoneydoServer", targets: ["HoneydoServer"]),
    .executable(name: "honeydo-server", targets: ["honeydo-server"]),
  ],
  dependencies: [
    .package(path: "../shared"),
    .package(path: "../Packages/AppSync"),
    .package(path: "../Packages/AppSyncServer"),
    // The bundle's server is built on these, and only the tests import them here.
    .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.29.0"),
    .package(url: "https://github.com/apple/swift-http-types.git", from: "1.9.0"),
    .package(url: "https://github.com/apple/swift-nio.git", from: "2.106.1"),
  ],
  targets: [
    .target(
      name: "HoneydoServer",
      dependencies: [
        .product(name: "AppSync", package: "AppSync"),
        .product(name: "AppSyncServer", package: "AppSyncServer"),
        .product(name: "HoneydoSync", package: "shared"),
      ],
      swiftSettings: swiftSettings
    ),
    .executableTarget(
      name: "honeydo-server",
      dependencies: [
        "HoneydoServer",
        .product(name: "AppSyncServer", package: "AppSyncServer"),
        .product(name: "HoneydoSync", package: "shared"),
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "HoneydoServerTests",
      dependencies: [
        "HoneydoServer",
        .product(name: "AppSync", package: "AppSync"),
        .product(name: "AppSyncServer", package: "AppSyncServer"),
        .product(name: "HoneydoSync", package: "shared"),
        .product(name: "Hummingbird", package: "hummingbird"),
        .product(name: "HummingbirdTesting", package: "hummingbird"),
        .product(name: "HTTPTypes", package: "swift-http-types"),
        .product(name: "NIOCore", package: "swift-nio"),
      ],
      swiftSettings: swiftSettings
    ),
  ],
  swiftLanguageModes: [.v6]
)
