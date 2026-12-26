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
  name: "HoneydoSync",
  platforms: [.iOS(.v27), .macOS(.v27)],
  products: [
    .library(name: "HoneydoSync", targets: ["HoneydoSync"])
  ],
  dependencies: [
    .package(path: "../Packages/AppSync")
  ],
  targets: [
    .target(
      name: "HoneydoSync",
      dependencies: [.product(name: "AppSync", package: "AppSync")],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "HoneydoSyncTests",
      dependencies: ["HoneydoSync", .product(name: "AppSync", package: "AppSync")],
      swiftSettings: swiftSettings
    ),
  ],
  swiftLanguageModes: [.v6]
)
