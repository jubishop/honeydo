import AppSync
import AppSyncPhone
import HoneydoSync

extension SyncServer {
  // The server that the build's settings name, or nil when the build's version can't name it to the
  // server.
  public init?(configuration: AppConfiguration) {
    guard let client = ClientHeader(version: configuration.version, build: configuration.build)
    else { return nil }
    self.init(
      honeydo,
      url: configuration.serverURL,
      appKey: configuration.appKey,
      client: client
    )
  }
}
