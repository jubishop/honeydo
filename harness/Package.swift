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

// The two people's phones, each HoneydoKit on a database of its own, against the server's
// application in process. It runs only on the Mac, since HoneydoKit needs GRDB, which the server
// leaves out.
let package = Package(
  name: "HoneydoHarness",
  platforms: [.macOS(.v27)],
  dependencies: [
    .package(path: "../shared"),
    .package(path: "../server"),
    .package(path: "../ios/HoneydoKit"),
    .package(path: "../Packages/AppSync"),
    .package(path: "../Packages/AppSyncHarness"),
    .package(path: "../Packages/AppSyncPhone"),
    .package(path: "../Packages/AppSyncServer"),
  ],
  targets: [
    .testTarget(
      name: "HarnessTests",
      dependencies: [
        .product(name: "HoneydoSync", package: "shared"),
        .product(name: "HoneydoServer", package: "server"),
        .product(name: "FakeAPNs", package: "server"),
        .product(name: "HoneydoKit", package: "HoneydoKit"),
        .product(name: "AppSync", package: "AppSync"),
        .product(name: "AppSyncHarness", package: "AppSyncHarness"),
        .product(name: "AppSyncPhone", package: "AppSyncPhone"),
        .product(name: "AppSyncServer", package: "AppSyncServer"),
      ],
      swiftSettings: swiftSettings
    )
  ],
  swiftLanguageModes: [.v6]
)
