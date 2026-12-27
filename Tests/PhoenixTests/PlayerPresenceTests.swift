import Foundation
import Testing
import WayGate
@testable import Phoenix

@Test func playersSeeOneAnotherJoinAndLeave() async throws {
    let presence = PlayerPresence()
    let first = PlayerPresence.Events.makeStream()
    let second = PlayerPresence.Events.makeStream()
    defer {
        first.continuation.finish()
        second.continuation.finish()
    }

    let json = """
        {"SkinId":"skin","SkinData":"AQID/w==","SkinImageWidth":1,"SkinImageHeight":1,"SkinResourcePatch":"e30="}
        """
    let skin = try PlayerSkinData(clientData: Data(json.utf8))
    let alex = PlayerList.Player(
        id: UUID(), entityUniqueID: 1, username: "Alex", xuid: "", buildPlatform: 0, skin: skin
    )
    let steve = PlayerList.Player(
        id: UUID(), entityUniqueID: 2, username: "Steve", xuid: "", buildPlatform: 0, skin: skin
    )
    try await presence.join(runtimeID: 1, listing: alex, events: first.continuation)
    let alexPosition = SIMD3<Float>(5, 65.62, -3)
    let stevePosition = SIMD3<Float>(1, 65.62, 3)
    let rotation = SIMD3<Float>(0, -90, 90)
    try await presence.move(runtimeID: 1, position: alexPosition, rotation: rotation)
    try await presence.join(runtimeID: 2, listing: steve, events: second.continuation)
    try await presence.move(runtimeID: 2, position: stevePosition, rotation: rotation)
    try await presence.move(runtimeID: 2, position: stevePosition, rotation: rotation)
    await presence.leave(runtimeID: 2)
    first.continuation.finish()
    second.continuation.finish()

    var forAlex = first.stream.makeAsyncIterator()
    var forSteve = second.stream.makeAsyncIterator()
    #expect(try PlayerList(decoding: try await nextBatch(&forAlex)[0]).entries == [.add(alex)])
    #expect(try PlayerList(decoding: try await nextBatch(&forSteve)[0]).entries == [.add(steve)])
    let steveJoined = try await nextBatch(&forAlex)
    let alexJoined = try await nextBatch(&forSteve)
    #expect(steveJoined.map(\.id) == [PlayerList.packetID, AddPlayer.packetID])
    #expect(alexJoined.map(\.id) == [PlayerList.packetID, AddPlayer.packetID, MoveActorAbsolute.packetID])
    let spawned = try AddPlayer(decoding: steveJoined[1])
    #expect(spawned.id == steve.id)
    #expect(spawned.gameType == 2)
    #expect(spawned.abilities == FlatWorld.abilities(for: steve.entityUniqueID))
    #expect(spawned.position.y == Float(FlatWorld.spawn.y))
    #expect(try AddPlayer(decoding: alexJoined[1]).id == alex.id)
    let alexMoved = try MoveActorAbsolute(decoding: alexJoined[2])
    #expect(alexMoved.runtimeID == 1)
    #expect(alexMoved.position == alexPosition)
    let steveMovement = try await nextBatch(&forAlex)
    let steveMoved = try MoveActorAbsolute(decoding: steveMovement[0])
    #expect(steveMoved.runtimeID == 2)
    #expect(steveMoved.position == stevePosition)
    #expect(steveMoved.rotationBytes == SIMD3(0, 192, 64))
    let steveLeft = try await nextBatch(&forAlex)
    #expect(try RemoveActor(decoding: steveLeft[0]).uniqueID == 2)
    #expect(try PlayerList(decoding: steveLeft[1]).entries == [.remove(steve.id)])
    #expect(try await forAlex.next() == nil)
    #expect(try await forSteve.next() == nil)
}

private func nextBatch(_ events: inout PlayerPresence.Events.Iterator) async throws -> [BedrockPacket] {
    guard case .outgoing(let packets) = try await events.next() else {
        Issue.record("missing outgoing player event")
        throw BedrockError.malformed
    }
    return packets
}

@Test func playerIdentityStaysReservedWithoutAListing() async throws {
    let presence = PlayerPresence()
    let first = PlayerPresence.Events.makeStream()
    let second = PlayerPresence.Events.makeStream()
    defer {
        first.continuation.finish()
        second.continuation.finish()
    }
    let identity = BedrockIdentity(id: UUID(), xuid: "123", displayName: "Alex", publicKeyDER: [])
    try await presence.join(runtimeID: 1, listing: nil, identity: identity, events: first.continuation)
    await #expect(throws: BedrockError.invalidSessionState) {
        try await presence.join(runtimeID: 2, listing: nil, identity: identity, events: second.continuation)
    }
    let otherLogin = BedrockIdentity(id: UUID(), xuid: identity.xuid, displayName: "Alex", publicKeyDER: [])
    await #expect(throws: BedrockError.invalidSessionState) {
        try await presence.join(runtimeID: 2, listing: nil, identity: otherLogin, events: second.continuation)
    }
    await presence.leave(runtimeID: 1)
    try await presence.join(runtimeID: 2, listing: nil, identity: otherLogin, events: second.continuation)
}

@Test func chatUsesTheAuthenticatedSenderAndReachesBothPlayers() async throws {
    let presence = PlayerPresence()
    let sender = PlayerPresence.Events.makeStream()
    let recipient = PlayerPresence.Events.makeStream()
    let identity = BedrockIdentity(id: UUID(), xuid: "123", displayName: "Alex", publicKeyDER: [])
    try await presence.join(runtimeID: 1, listing: nil, identity: identity, events: sender.continuation)
    try await presence.join(runtimeID: 2, listing: nil, events: recipient.continuation)
    let now = ContinuousClock.now
    try await presence.chat(runtimeID: 2, text: .init(kind: .chat, message: "unauthenticated"), now: now)
    try await presence.chat(runtimeID: 1, text: .init(kind: .announcement, message: "announcement"), now: now)
    try await presence.chat(runtimeID: 1, text: .init(kind: .chat, message: "line\nbreak"), now: now)
    for message in ["null\u{0}byte", "escape\u{1b}sequence", "tab\tstop", "delete\u{7f}"] {
        try await presence.chat(runtimeID: 1, text: .init(kind: .chat, message: message), now: now)
    }
    try await presence.chat(runtimeID: 1, text: .init(
        kind: .chat, message: " hello ", needsTranslation: true, sourceName: "Steve", xuid: "999", filteredMessage: "fake"
    ), now: now)
    try await presence.chat(runtimeID: 1, text: .init(kind: .chat, message: "too soon"), now: now)
    sender.continuation.finish()
    recipient.continuation.finish()

    let expected = TextPacket(kind: .chat, message: "hello", sourceName: "Alex", xuid: "123")
    for stream in [sender.stream, recipient.stream] {
        var iterator = stream.makeAsyncIterator()
        let packets = try await nextBatch(&iterator)
        #expect(try packets.map { try TextPacket(decoding: $0, protocolVersion: BedrockProtocol.currentNumber) } == [expected])
        #expect(try await iterator.next() == nil)
    }
}

@Test func playerNamesFollowJoinsAndLeaves() async throws {
    let presence = PlayerPresence()
    let first = PlayerPresence.Events.makeStream()
    let second = PlayerPresence.Events.makeStream()
    defer {
        first.continuation.finish()
        second.continuation.finish()
    }
    #expect(await presence.playerNames().isEmpty)
    let steve = BedrockIdentity(id: UUID(), xuid: "1", displayName: "Steve", publicKeyDER: [])
    let alex = BedrockIdentity(id: UUID(), xuid: "2", displayName: "Alex", publicKeyDER: [])
    try await presence.join(runtimeID: 1, listing: nil, identity: steve, events: first.continuation)
    try await presence.join(runtimeID: 2, listing: nil, identity: alex, events: second.continuation)
    #expect(await presence.playerNames() == ["Alex", "Steve"])
    await presence.leave(runtimeID: 1)
    #expect(await presence.playerNames() == ["Alex"])
    await presence.leave(runtimeID: 2)
    #expect(await presence.playerNames().isEmpty)
}
