import AppSyncServer
import HoneydoServer
import HoneydoSync

await ServerCommand.run(honeydo, help: HoneydoServer.help) { try HoneydoServer($0) }
