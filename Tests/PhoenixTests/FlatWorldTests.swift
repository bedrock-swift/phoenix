import Testing
import WayGate
@testable import Phoenix

@Test func flatWorldUsesNetworkHashesForTheFloor() throws {
    let view = ChunkView(position: FlatWorld.spawn, radius: 1)
    let chunks = try FlatWorld().chunks(in: view)
    #expect(chunks.count == 9)
    let centre = try #require(chunks.first { $0.x == 0 && $0.z == 0 })
    let data = try LevelChunkPayload(decoding: centre.payload, subChunkCount: centre.subChunkCount, biomeCount: 24)
    #expect(data.subChunks.map(\.y) == Array(Int8(-4)...19))
    let floor = try #require(data.subChunks.first { $0.y == 3 }?.layers.first)
    #expect(floor.values[14] == 3_690_217_760)
    #expect(floor.values[15] == 4_121_722_107)
    #expect(floor.values[4095] == 4_121_722_107)
}

@Test func flatWorldSendsOnlyChunksEnteringTheView() throws {
    let world = try FlatWorld()
    let initial = ChunkView(position: FlatWorld.spawn, radius: 1)
    let moved = try #require(ChunkView(position: SIMD3<Float>(-0.5, 65, 16.5), radius: 1))
    #expect(moved.centre == SIMD2(-1, 1))
    let newChunks = world.chunks(in: moved, excluding: initial)
    #expect(Set(newChunks.map { SIMD2($0.x, $0.z) }) == [SIMD2(-2, 0), SIMD2(-2, 1), SIMD2(-2, 2), SIMD2(-1, 2), SIMD2(0, 2)])

    let expanded = ChunkView(position: moved.position, radius: 2)
    #expect(world.chunks(in: expanded, excluding: moved).count == 16)
    #expect(world.chunks(in: moved, excluding: expanded).isEmpty)
    #expect(ChunkView(position: SIMD3<Float>(.infinity, 0, 0), radius: 1) == nil)
}

@Test func flatWorldDisablesBlockEditingAndCombat() throws {
    let rules = try UpdateAdventureSettings(decoding: FlatWorld.adventureSettings.packet())
    #expect(rules.immutableWorld)
    #expect(rules.noPlayerAttacksOnMobs)
    #expect(rules.noMobAttacksOnPlayers)
    let abilities = try UpdateAbilities(decoding: UpdateAbilities(data: FlatWorld.abilities(for: 17)).packet())
    #expect(abilities.data.uniqueID == 17)
    let base = try #require(abilities.data.layers.first)
    #expect(base.kind == .base)
    #expect(base.abilities.isSuperset(of: [.build, .mine, .attackPlayers, .attackMobs]))
    #expect(base.values == .invulnerable)
}
