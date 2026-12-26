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
    // For tests alone, here and in the harness.
    .library(name: "FakeAPNs", targets: ["FakeAPNs"]),
  ],
  dependencies: [
    .package(path: "../shared"),
    .package(path: "../Packages/AppSync"),
    .package(path: "../Packages/AppSyncServer"),
    // Sends pushes over HTTP/2, which URLSession can't do on Linux, and signs them. Hummingbird
    // already brings both, for its tests and TLS.
    .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.37.1"),
    .package(url: "https://github.com/apple/swift-crypto.git", from: "5.4.0"),
    // The bundle's server is built on these.
    .package(url: "https://github.com/vapor/sqlite-nio.git", from: "1.13.3"),
    .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.29.0"),
    .package(url: "https://github.com/apple/swift-http-types.git", from: "1.9.0"),
    .package(url: "https://github.com/apple/swift-log.git", from: "1.18.0"),
    .package(url: "https://github.com/apple/swift-nio.git", from: "2.106.1"),
    .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", from: "2.13.0"),
  ],
  targets: [
    .target(
      name: "HoneydoServer",
      dependencies: [
        .product(name: "AppSync", package: "AppSync"),
        .product(name: "AppSyncServer", package: "AppSyncServer"),
        .product(name: "HoneydoSync", package: "shared"),
        .product(name: "AsyncHTTPClient", package: "async-http-client"),
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "NIOHTTP1", package: "swift-nio"),
        .product(name: "SQLiteNIO", package: "sqlite-nio"),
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
    .target(
      name: "FakeAPNs",
      dependencies: [
        "HoneydoServer",
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "HTTPTypes", package: "swift-http-types"),
        .product(name: "Hummingbird", package: "hummingbird"),
        .product(name: "Logging", package: "swift-log"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "HoneydoServerTests",
      dependencies: [
        "FakeAPNs",
        "HoneydoServer",
        .product(name: "AppSync", package: "AppSync"),
        .product(name: "AppSyncServer", package: "AppSyncServer"),
        .product(name: "HoneydoSync", package: "shared"),
        .product(name: "Crypto", package: "swift-crypto"),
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
