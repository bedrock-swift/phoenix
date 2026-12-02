import Foundation
import WayGate

public struct PhoenixServer: Sendable {
    private let world: FlatWorld
    private let worldName: String
    private let gameVersion: String
    private let maximumChunkRadius: Int32

    public init(
        worldName: String = "Phoenix", gameVersion: String = BedrockProtocol.currentVersion,
        maximumChunkRadius: UInt8 = 2
    ) throws {
        guard (1...8).contains(maximumChunkRadius) else { throw BedrockError.limitExceeded }
        self.worldName = worldName
        self.gameVersion = gameVersion
        self.maximumChunkRadius = Int32(maximumChunkRadius)
        world = try FlatWorld()
    }

    public func run(
        session: BedrockSession, runtimeID: UInt64 = 1,
        onMovement: @Sendable (PlayerAuthInput) -> Void = { _ in }
    ) async throws {
        do {
            try await play(session: session, runtimeID: runtimeID, onMovement: onMovement)
        } catch {
            await session.close()
            throw error
        }
        await session.close()
    }

    private func play(
        session: BedrockSession, runtimeID: UInt64, onMovement: @Sendable (PlayerAuthInput) -> Void
    ) async throws {
        let packs = try ResourcePackNegotiation(
            info: ResourcePacksInfo(), stack: ResourcePackStack(baseGameVersion: gameVersion)
        )
        let pending = try await session.negotiateResourcePacks(packs)
        var settings = StartGame.World(name: worldName, baseGameVersion: gameVersion)
        settings.generator = 2
        settings.multiplayerGame = true
        settings.commandsEnabled = true
        settings.spawn = FlatWorld.spawn
        var game = StartGame(
            player: .init(uniqueID: Int64(bitPattern: runtimeID), runtimeID: runtimeID, position: FlatWorld.playerPosition),
            world: settings, gameVersion: gameVersion
        )
        game.multiplayerCorrelationID = UUID().uuidString.lowercased()
        game.useBlockNetworkIDHashes = true
        try await session.startGame(game, items: ItemRegistry(items: []))
        let negotiated = try await session.negotiateChunkRadius(
            maximum: maximumChunkRadius, pendingPackets: pending
        )
        let biomes = BiomeDefinitionList(definitions: [
            .init(
                name: "plains", temperature: 0.8, downfall: 0.4, depth: 0.125, scale: 0.05,
                mapWaterColor: 0xa544aff5, rain: true, tags: ["animal", "monster", "overworld", "plains", "bee_habitat"]
            )
        ])
        try await session.send([biomes.packet()])
        var view = ChunkView(position: FlatWorld.spawn, radius: negotiated.radius)
        try await session.spawn(
            at: FlatWorld.spawn, with: world.chunks(in: view),
            actorIdentifiers: AvailableActorIdentifiers(names: ["minecraft:player"])
        )
        let initial = try await session.waitForSpawn(pendingPackets: negotiated.pendingPackets)
        let inventory = InventoryContent(
            windowID: 0, slots: Array(repeating: .empty, count: 36), container: FullContainerName(id: 0)
        )
        let commands = ServerCommands(gameVersion: gameVersion)
        try await session.send([inventory.packet(), ServerCommands.available.packet()])

        var lastViewTick: UInt64?
        var batch: [BedrockPacket]? = initial
        while let packets = batch {
            for packet in packets {
                switch packet.id {
                case PlayerAuthInput.packetID:
                    let input = try PlayerAuthInput(decoding: packet)
                    onMovement(input)
                    guard lastViewTick.map({ input.tick > $0 }) ?? true,
                          let moved = ChunkView(position: input.position, radius: view.radius) else { continue }
                    lastViewTick = input.tick
                    if moved.centre != view.centre {
                        try await publish(moved, excluding: view, on: session)
                    }
                    view = moved
                case RequestChunkRadius.packetID:
                    let request = try RequestChunkRadius(decoding: packet)
                    let radius = try await session.updateChunkRadius(request, maximum: maximumChunkRadius)
                    if radius != view.radius {
                        let resized = ChunkView(position: view.position, radius: radius)
                        try await publish(resized, excluding: view, on: session)
                        view = resized
                    }
                case CommandRequest.packetID:
                    guard packet.sender == 0, packet.target == 0 else { continue }
                    let request = try CommandRequest(decoding: packet)
                    let output = commands.execute(request)
                    try await session.send([output.packet()])
                case NetworkStackLatency.packetID:
                    if let reply = try NetworkStackLatency.response(to: packet) {
                        try await session.send([reply])
                    }
                case Disconnect.packetID:
                    return
                default:
                    break
                }
            }
            batch = try await session.receive()
        }
    }

    private func publish(_ view: ChunkView, excluding previous: ChunkView, on session: BedrockSession) async throws {
        let publisher = NetworkChunkPublisherUpdate(position: view.position, radiusInBlocks: UInt32(view.radius) * 16)
        try await session.send([publisher.packet()])
        let chunks = world.chunks(in: view, excluding: previous)
        for start in stride(from: 0, to: chunks.count, by: 16) {
            let end = min(start + 16, chunks.count)
            try await session.send(try chunks[start..<end].map { try $0.packet() })
        }
    }
}
