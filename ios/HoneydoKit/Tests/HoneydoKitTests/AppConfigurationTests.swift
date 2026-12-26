import Foundation
import HoneydoKit
import HoneydoSync
import Testing

struct AppConfigurationTests {
  private static var dev: [String: Any] {
    [
      "HoneydoVariant": "dev",
      "CFBundleIdentifier": "com.artisanalsoftware.Honeydo.dev",
      "HoneydoServerURL": "http://localhost:3100",
      "HoneydoAppKey": "honeydo-local-development-key",
      "HoneydoAPSEnvironment": "development",
      "CFBundleShortVersionString": "1.0",
      "CFBundleVersion": "1",
      "GitCommit": "1d852446366909f8bd7bcbfa219127ff7a27a9d4",
    ]
  }

  private static func release(_ changes: [String: Any] = [:]) -> [String: Any] {
    [
      "HoneydoVariant": "release",
      "CFBundleIdentifier": "com.artisanalsoftware.Honeydo",
      "HoneydoServerURL": "https://honeydo.jubishop.com",
      "HoneydoAppKey": "Zm9vYmFy-_.~",
      "HoneydoAPSEnvironment": "production",
      "CFBundleShortVersionString": "1.0.1",
      "CFBundleVersion": "42",
      "GitCommit": "1d852446366909f8bd7bcbfa219127ff7a27a9d4",
    ]
    .merging(changes) { $1 }
  }

  @Test func readsDevSettings() throws {
    let configuration = try AppConfiguration(infoDictionary: Self.dev)
    #expect(configuration.variant == .dev)
    #expect(configuration.bundleID == "com.artisanalsoftware.Honeydo.dev")
    #expect(configuration.serverURL == URL(string: "http://localhost:3100"))
    #expect(configuration.appKey == "honeydo-local-development-key")
    #expect(configuration.pushEnvironment == .sandbox)
    #expect(configuration.version == "1.0")
    #expect(configuration.build == 1)
  }

  @Test func readsReleaseSettings() throws {
    let configuration = try AppConfiguration(infoDictionary: Self.release())
    #expect(configuration.variant == .release)
    #expect(configuration.bundleID == "com.artisanalsoftware.Honeydo")
    #expect(configuration.serverURL == URL(string: "https://honeydo.jubishop.com"))
    #expect(configuration.appKey == "Zm9vYmFy-_.~")
    #expect(configuration.pushEnvironment == .production)
    #expect(configuration.version == "1.0.1")
    #expect(configuration.build == 42)
    #expect(configuration.gitCommit == "1d852446366909f8bd7bcbfa219127ff7a27a9d4")
  }

  @Test func releaseNeedsHTTPS() {
    #expect(throws: AppConfiguration.Failure.invalidValue(key: "HoneydoServerURL")) {
      try AppConfiguration(
        infoDictionary: Self.release(["HoneydoServerURL": "http://honeydo.jubishop.com"])
      )
    }
  }

  // A Release build without the ignored app key setting gets an empty key. An .xcconfig value
  // ends at two slashes, so a key from base64's alphabet could arrive cut short.
  @Test(arguments: ["", "has space", "line\nbreak", "has/slash", "has+plus", "padded="])
  func rejectsAnUnusableAppKey(_ key: String) {
    #expect(throws: AppConfiguration.Failure.invalidValue(key: "HoneydoAppKey")) {
      try AppConfiguration(infoDictionary: Self.release(["HoneydoAppKey": key]))
    }
  }

  @Test(
    arguments: [
      "HoneydoVariant", "CFBundleIdentifier", "HoneydoServerURL", "HoneydoAppKey",
      "HoneydoAPSEnvironment", "CFBundleShortVersionString", "CFBundleVersion", "GitCommit",
    ]
  )
  func needsEachSetting(_ key: String) {
    var info = Self.release()
    info.removeValue(forKey: key)
    #expect(throws: AppConfiguration.Failure.missingValue(key: key)) {
      try AppConfiguration(infoDictionary: info)
    }
  }

  @Test(arguments: ["0", "-1", "1.5", "1234567890123456"])
  func rejectsAnInvalidBuild(_ build: String) {
    #expect(throws: AppConfiguration.Failure.invalidValue(key: "CFBundleVersion")) {
      try AppConfiguration(infoDictionary: Self.release(["CFBundleVersion": build]))
    }
  }

  @Test(arguments: ["", "1d85244", "1D852446366909F8BD7BCBFA219127FF7A27A9D4"])
  func rejectsAnythingButAFullCommit(_ commit: String) {
    #expect(throws: AppConfiguration.Failure.invalidValue(key: "GitCommit")) {
      try AppConfiguration(infoDictionary: Self.release(["GitCommit": commit]))
    }
  }
}
