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
        try await session.spawn(
            at: FlatWorld.spawn, with: world.chunks(radius: negotiated.radius),
            actorIdentifiers: AvailableActorIdentifiers(names: ["minecraft:player"])
        )
        let initial = try await session.waitForSpawn(pendingPackets: negotiated.pendingPackets)
        let inventory = InventoryContent(
            windowID: 0, slots: Array(repeating: .empty, count: 36), container: FullContainerName(id: 0)
        )
        try await session.send([inventory.packet()])

        var batch: [BedrockPacket]? = initial
        while let packets = batch {
            for packet in packets {
                switch packet.id {
                case PlayerAuthInput.packetID:
                    onMovement(try PlayerAuthInput(decoding: packet))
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
}
