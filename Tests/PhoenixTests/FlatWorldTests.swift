import Testing
import WayGate
@testable import Phoenix

@Test func flatWorldUsesNetworkHashesForTheFloor() throws {
    let chunks = try FlatWorld().chunks(radius: 1)
    #expect(chunks.count == 9)
    let centre = try #require(chunks.first { $0.x == 0 && $0.z == 0 })
    let data = try LevelChunkPayload(decoding: centre.payload, subChunkCount: centre.subChunkCount, biomeCount: 24)
    #expect(data.subChunks.map(\.y) == Array(Int8(-4)...19))
    let floor = try #require(data.subChunks.first { $0.y == 3 }?.layers.first)
    #expect(floor.values[14] == 3_690_217_760)
    #expect(floor.values[15] == 4_121_722_107)
    #expect(floor.values[4095] == 4_121_722_107)
}
