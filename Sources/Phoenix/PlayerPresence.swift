import WayGate

enum PlayerEvent: Sendable {
    case incoming([BedrockPacket])
    case outgoing([BedrockPacket])
}

actor PlayerPresence {
    typealias Events = AsyncThrowingStream<PlayerEvent, any Error>

    private struct Player {
        let listing: PlayerList.Player?
        let spawn: [BedrockPacket]
        let despawn: [BedrockPacket]
        let events: Events.Continuation
        var movement: MoveActorAbsolute?
    }

    private var players: [UInt64: Player] = [:]

    func join(runtimeID: UInt64, listing: PlayerList.Player?, events: Events.Continuation) throws {
        guard players[runtimeID] == nil else { throw BedrockError.invalidSessionState }
        var spawn: [BedrockPacket] = []
        var despawn: [BedrockPacket] = []
        if let listing {
            guard !players.values.contains(where: { $0.listing?.id == listing.id }) else {
                throw BedrockError.invalidSessionState
            }
            let entry = try PlayerList(entries: [.add(listing)]).packet()
            let actor = try AddPlayer(
                id: listing.id, username: listing.username, runtimeID: runtimeID,
                platformChatID: listing.platformChatID, position: FlatWorld.spawnPosition,
                abilities: .init(uniqueID: listing.entityUniqueID, playerPermissions: 1, commandPermissions: 0, layers: []),
                buildPlatform: listing.buildPlatform
            ).packet()
            spawn = [entry, actor]
            despawn = try [
                RemoveActor(uniqueID: listing.entityUniqueID).packet(),
                PlayerList(entries: [.remove(listing.id)]).packet()
            ]
            guard Self.enqueue(.outgoing([entry]), on: events) else { throw BedrockError.closed }
        }
        for player in players.values where !player.spawn.isEmpty {
            var snapshot = player.spawn
            if let movement = player.movement { try snapshot.append(movement.packet()) }
            guard Self.enqueue(.outgoing(snapshot), on: events) else { throw BedrockError.closed }
        }
        for player in players.values where !spawn.isEmpty {
            Self.enqueue(.outgoing(spawn), on: player.events)
        }
        players[runtimeID] = Player(listing: listing, spawn: spawn, despawn: despawn, events: events)
    }

    func move(runtimeID: UInt64, position: SIMD3<Float>, rotation: SIMD3<Float>) throws {
        guard let player = players[runtimeID], player.listing != nil,
              position.x.isFinite, position.y.isFinite, position.z.isFinite,
              rotation.x.isFinite, rotation.y.isFinite, rotation.z.isFinite else { return }
        let movement = MoveActorAbsolute(
            runtimeID: runtimeID, flags: 0, position: position,
            rotationBytes: SIMD3(Self.angleByte(rotation.x), Self.angleByte(rotation.y), Self.angleByte(rotation.z))
        )
        guard movement != player.movement else { return }
        let packet = try movement.packet()
        players[runtimeID]?.movement = movement
        for (id, other) in players where id != runtimeID {
            Self.enqueue(.outgoing([packet]), on: other.events)
        }
    }

    private static func angleByte(_ degrees: Float) -> UInt8 {
        let turns = degrees.truncatingRemainder(dividingBy: 360) / 360
        return UInt8(truncatingIfNeeded: Int(turns * 256))
    }

    func leave(runtimeID: UInt64) {
        guard let player = players.removeValue(forKey: runtimeID), !player.despawn.isEmpty else { return }
        for other in players.values {
            Self.enqueue(.outgoing(player.despawn), on: other.events)
        }
    }

    @discardableResult
    nonisolated static func enqueue(_ event: PlayerEvent, on events: Events.Continuation) -> Bool {
        switch events.yield(event) {
        case .enqueued:
            return true
        case .dropped:
            events.finish(throwing: BedrockError.limitExceeded)
            return false
        case .terminated:
            return false
        @unknown default:
            return false
        }
    }
}
