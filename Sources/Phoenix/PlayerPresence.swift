import Foundation
import WayGate

enum PlayerEvent: Sendable {
    case incoming([BedrockPacket])
    case outgoing([BedrockPacket])
}

actor PlayerPresence {
    typealias Events = AsyncThrowingStream<PlayerEvent, any Error>

    private struct Player {
        let listing: PlayerList.Player?
        let identity: BedrockIdentity?
        let spawn: [BedrockPacket]
        let despawn: [BedrockPacket]
        let events: Events.Continuation
        var movement: MoveActorAbsolute?
        var nextChat: ContinuousClock.Instant?

        var id: UUID? { identity?.id ?? listing?.id }
        var xuid: String? { identity?.xuid ?? listing?.xuid }
    }

    private var players: [UInt64: Player] = [:]

    func join(
        runtimeID: UInt64, listing: PlayerList.Player?, identity: BedrockIdentity? = nil, events: Events.Continuation
    ) throws {
        guard players[runtimeID] == nil else { throw BedrockError.invalidSessionState }
        let id = identity?.id ?? listing?.id
        let xuid = identity?.xuid ?? listing?.xuid ?? ""
        if players.values.contains(where: { player in
            (id != nil && player.id == id) || (!xuid.isEmpty && player.xuid == xuid)
        }) {
            throw BedrockError.invalidSessionState
        }
        var spawn: [BedrockPacket] = []
        var despawn: [BedrockPacket] = []
        if let listing {
            let entry = try PlayerList(entries: [.add(listing)]).packet()
            let actor = try AddPlayer(
                id: listing.id, username: listing.username, runtimeID: runtimeID,
                platformChatID: listing.platformChatID, position: FlatWorld.spawnPosition,
                gameType: PhoenixServer.gameMode, abilities: FlatWorld.abilities(for: listing.entityUniqueID),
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
        players[runtimeID] = Player(listing: listing, identity: identity, spawn: spawn, despawn: despawn, events: events)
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

    func chat(runtimeID: UInt64, text: TextPacket, now: ContinuousClock.Instant = .now) throws {
        guard text.kind == .chat, let player = players[runtimeID], let identity = player.identity,
              player.nextChat.map({ now >= $0 }) ?? true, text.message.utf8.count <= 1024 else { return }
        let message = text.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !message.contains(where: \.isNewline),
              !message.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return }

        let packet = try TextPacket(
            kind: .chat, message: message, sourceName: identity.displayName, xuid: identity.xuid
        ).packet()
        players[runtimeID]?.nextChat = now.advanced(by: .milliseconds(500))
        for recipient in players.values {
            Self.enqueue(.outgoing([packet]), on: recipient.events)
        }
    }

    private static func angleByte(_ degrees: Float) -> UInt8 {
        let turns = degrees.truncatingRemainder(dividingBy: 360) / 360
        return UInt8(truncatingIfNeeded: Int(turns * 256))
    }

    func playerNames() -> [String] {
        players.values.compactMap { $0.identity?.displayName ?? $0.listing?.username }.sorted()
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
