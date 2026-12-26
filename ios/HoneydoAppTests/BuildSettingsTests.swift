import Foundation
import Testing

// Checks the settings that the .xcconfig files give the built Honeydo Dev
// app, which hosts these tests.
struct BuildSettingsTests {
  @Test func buildsTheDevVariant() throws {
    let info = Bundle.main.infoDictionary ?? [:]
    #expect(Bundle.main.bundleIdentifier == "com.artisanalsoftware.Honeydo.dev")
    #expect(info["CFBundleDisplayName"] as? String == "Honeydo Dev")
    #expect(info["HoneydoVariant"] as? String == "dev")
    #expect(info["HoneydoServerURL"] as? String == "http://localhost:3100")
    #expect(info["HoneydoAppKey"] as? String == "honeydo-local-development-key")
    #expect(info["HoneydoAPSEnvironment"] as? String == "development")
    // The background task that sends what a notification's button wrote without a connection.
    #expect(info["UIBackgroundModes"] as? [String] == ["processing"])
    #expect(
      info["BGTaskSchedulerPermittedIdentifiers"] as? [String]
        == ["com.artisanalsoftware.Honeydo.dev.sending"]
    )
    let commit = try #require(info["GitCommit"] as? String)
    #expect(commit.wholeMatch(of: /[0-9a-f]{40}/) != nil)
    let security = info["NSAppTransportSecurity"] as? [String: Any]
    #expect(security?["NSAllowsLocalNetworking"] as? Bool == true)
    let icons = info["CFBundleIcons"] as? [String: Any]
    let primaryIcon = icons?["CFBundlePrimaryIcon"] as? [String: Any]
    #expect(primaryIcon?["CFBundleIconName"] as? String == "DevAppIcon")
  }

  // iOS ends an app that opens the camera without saying why.
  @Test func saysWhyItUsesTheCamera() {
    let reason = Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String
    #expect(reason?.isEmpty == false)
  }

  @Test func runsOnIPhoneInPortraitOnly() {
    let info = Bundle.main.infoDictionary ?? [:]
    #expect(info["MinimumOSVersion"] as? String == "27.0")
    #expect(info["UIDeviceFamily"] as? [Int] == [1])
    #expect(
      info["UISupportedInterfaceOrientations"] as? [String] == ["UIInterfaceOrientationPortrait"]
    )
  }
}
