import Foundation
import NetherNet
import Phoenix
import WayGate

#if os(Linux)
struct Configuration: Decodable {
    let name: String
    let world: String
    let address: String
    let port: UInt16
    let players: Int
    let library: String
    let signingKey: String?
    let gameVersion: String?
}

actor Players {
    private var current: UInt64 = 0
    private let handler: NetherNetHTTPHandler
    private var status: HTTPServerStatus

    init(handler: NetherNetHTTPHandler, status: HTTPServerStatus) {
        self.handler = handler
        self.status = status
    }

    func join() async -> UInt64 {
        current += 1
        let id = current
        status.players += 1
        await handler.setStatus(status)
        return id
    }

    func leave() async {
        status.players -= 1
        await handler.setStatus(status)
    }
}

func log(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

guard CommandLine.arguments.count == 2 else {
    log("usage: phoenix <configuration.json>")
    exit(64)
}

let config = try JSONDecoder().decode(
    Configuration.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
)
guard config.port > 0, (1...128).contains(config.players) else {
    log("port and player capacity must be positive, with a maximum of 128 players")
    exit(64)
}
let version = config.gameVersion ?? BedrockProtocol.currentVersion
let game = try PhoenixServer(worldName: config.world, gameVersion: version)
let socket = try SignalingSocket(address: config.address, port: config.port)
let library = try LibDataChannel(
    libraryPath: config.library, icePorts: config.port...config.port, enableICEUDPMux: true
)
let signer: NetherNetSigningKey
if let key = config.signingKey {
    signer = try NetherNetSigningKey(
        pemRepresentation: String(contentsOfFile: key, encoding: .utf8)
    )
} else {
    signer = NetherNetSigningKey()
}
let keys = try await MinecraftKeySet()
let identity = HTTPJoinIdentity(
    sign: { try signer.assertion(for: $0) },
    authenticatePeer: { try await keys.authenticatedPeer(for: $0, fingerprintPayload: $1) }
)
let listener = try NetherNetHTTPListener(library: library, maximumConnections: config.players, identity: identity)
let status = HTTPServerStatus(
    name: config.name, world: config.world, protocolVersion: Int(BedrockProtocol.currentNumber),
    version: version, players: 0, capacity: config.players, gameMode: Int(PhoenixServer.gameMode)
)
let handler = NetherNetHTTPHandler(listener: listener, status: status)
let slots = Players(handler: handler, status: status)
let login = BedrockLoginServer.multiplayer(keys: try await MinecraftLoginKeys())
let accept = Task {
    await login.handleConnections(on: handler.connections, onError: { log("session ended: \($0)") }) { session in
        let id = await slots.join()
        do {
            try await game.run(session: session, runtimeID: id)
        } catch {
            await slots.leave()
            throw error
        }
        await slots.leave()
    }
}
log("\(config.name) listening on \(config.address):\(config.port) for Bedrock \(version)")
do {
    try await socket.run(handler: handler)
} catch {
    await handler.close()
    await accept.value
    throw error
}
await handler.close()
await accept.value
#else
FileHandle.standardError.write(Data("Phoenix executable currently supports Linux\n".utf8))
exit(69)
#endif
