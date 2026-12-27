import Foundation
import WayGate

public struct PhoenixServer: Sendable {
    public static let gameMode: Int32 = 2
    private let presence = PlayerPresence()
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
        settings.gameMode = Self.gameMode
        settings.playerPermissions = FlatWorld.memberPermission
        settings.multiplayerGame = true
        settings.commandsEnabled = true
        settings.spawn = FlatWorld.spawn
        var game = StartGame(
            player: .init(
                uniqueID: Int64(bitPattern: runtimeID), runtimeID: runtimeID,
                gameMode: Self.gameMode, position: FlatWorld.playerPosition
            ),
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
        let view = ChunkView(position: FlatWorld.spawn, radius: negotiated.radius)
        try await session.spawn(
            at: FlatWorld.spawn, with: world.chunks(in: view),
            actorIdentifiers: AvailableActorIdentifiers(names: ["minecraft:player"])
        )
        let initial = try await session.waitForSpawn(pendingPackets: negotiated.pendingPackets)
        let inventory = InventoryContent(
            windowID: 0, slots: Array(repeating: .empty, count: 36), container: FullContainerName(id: 0)
        )
        let commands = ServerCommands(gameVersion: gameVersion)
        let abilities = UpdateAbilities(data: FlatWorld.abilities(for: game.player.uniqueID))
        try await session.send([
            abilities.packet(), FlatWorld.adventureSettings.packet(), inventory.packet(),
            ServerCommands.available.packet()
        ])

        let events = PlayerPresence.Events.makeStream(bufferingPolicy: .bufferingOldest(256))
        let listing = playerListing(for: session, runtimeID: runtimeID)
        try await presence.join(
            runtimeID: runtimeID, listing: listing, identity: session.identity, events: events.continuation
        )
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { await Self.read(session, after: initial, into: events.continuation) }
                do {
                    try await playEvents(
                        events.stream, session: session, runtimeID: runtimeID, view: view,
                        commands: commands, onMovement: onMovement
                    )
                } catch {
                    await session.close()
                    throw error
                }
                await session.close()
                group.cancelAll()
            }
        } catch {
            await presence.leave(runtimeID: runtimeID)
            throw error
        }
        await presence.leave(runtimeID: runtimeID)
    }

    private func playerListing(for session: BedrockSession, runtimeID: UInt64) -> PlayerList.Player? {
        guard let identity = session.identity, let skin = try? PlayerSkinData(clientData: session.clientData) else {
            return nil
        }
        let platform = try? JSONDecoder().decode(ClientPlatform.self, from: session.clientData)
        return PlayerList.Player(
            id: identity.id, entityUniqueID: Int64(bitPattern: runtimeID),
            username: identity.displayName, xuid: identity.xuid, buildPlatform: platform?.deviceOS ?? 0, skin: skin
        )
    }

    private struct ClientPlatform: Decodable {
        let deviceOS: Int32

        enum CodingKeys: String, CodingKey {
            case deviceOS = "DeviceOS"
        }
    }

    private static func read(
        _ session: BedrockSession, after initial: [BedrockPacket], into events: PlayerPresence.Events.Continuation
    ) async {
        defer { events.finish() }
        if !initial.isEmpty, !PlayerPresence.enqueue(.incoming(initial), on: events) { return }
        do {
            while let packets = try await session.receive() {
                if !PlayerPresence.enqueue(.incoming(packets), on: events) { return }
            }
        } catch {
            events.finish(throwing: error)
        }
    }

    private func playEvents(
        _ events: PlayerPresence.Events, session: BedrockSession, runtimeID: UInt64, view initialView: ChunkView,
        commands: ServerCommands, onMovement: @Sendable (PlayerAuthInput) -> Void
    ) async throws {
        var view = initialView
        var lastViewTick: UInt64?
        for try await event in events {
            let packets: [BedrockPacket]
            switch event {
            case .incoming(let batch):
                packets = batch
            case .outgoing(let batch):
                try await session.send(batch)
                continue
            }
            for packet in packets {
                switch packet.id {
                case PlayerAuthInput.packetID:
                    let input = try PlayerAuthInput(decoding: packet)
                    onMovement(input)
                    guard lastViewTick.map({ input.tick > $0 }) ?? true,
                          let moved = ChunkView(position: input.position, radius: view.radius) else { continue }
                    lastViewTick = input.tick
                    try await presence.move(
                        runtimeID: runtimeID, position: input.position,
                        rotation: SIMD3(input.rotation.x, input.rotation.y, input.headYaw)
                    )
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
                case TextPacket.packetID:
                    guard packet.sender == 0, packet.target == 0,
                          let text = try? TextPacket(decoding: packet) else { continue }
                    try await presence.chat(runtimeID: runtimeID, text: text)
                case CommandRequest.packetID:
                    guard packet.sender == 0, packet.target == 0 else { continue }
                    let request = try CommandRequest(decoding: packet)
                    let output = commands.execute(request, playerNames: await presence.playerNames())
                    try await session.send([output.packet(protocolVersion: BedrockProtocol.currentNumber)])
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
