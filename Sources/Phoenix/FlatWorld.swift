import WayGate

struct FlatWorld: Sendable {
    static let spawn = SIMD3<Int32>(0, 64, 0)
    static let spawnPosition = SIMD3<Float>(0.5, 64, 0.5)
    static let playerPosition = spawnPosition + SIMD3(0, 1.62, 0)
    static let sectionRange: ClosedRange<Int8> = -4...19
    static let floorY: Int8 = 3
    static let air: UInt32 = 3_690_217_760
    static let bedrock: UInt32 = 4_121_722_107

    static let memberPermission: UInt8 = 1
    static let adventureSettings = UpdateAdventureSettings(
        noPlayerAttacksOnMobs: true, noMobAttacksOnPlayers: true, immutableWorld: true
    )

    static func abilities(for uniqueID: Int64) -> AbilityData {
        let controlled: PlayerAbilities = [.build, .mine, .attackPlayers, .attackMobs, .invulnerable]
        return AbilityData(
            uniqueID: uniqueID, playerPermissions: memberPermission, commandPermissions: 0,
            layers: [.init(kind: .base, abilities: controlled, values: .invulnerable)]
        )
    }

    private let payload: [UInt8]

    init() throws {
        let blocks = try PalettedStorage(values: (0..<PalettedStorage.valueCount).map {
            $0 % 16 == 15 ? Self.bedrock : Self.air // y is the low nibble
        })
        let sections = try Self.sectionRange.map {
            try SubChunk(y: $0, layers: $0 == Self.floorY ? [blocks] : [])
        }
        let biomes = Array(repeating: PalettedStorage(uniform: 1), count: sections.count)
        payload = try LevelChunkPayload(subChunks: sections, biomes: biomes).encode()
    }

    func chunks(in view: ChunkView, excluding previous: ChunkView? = nil) -> [LevelChunk] {
        view.x.flatMap { x in
            view.z.compactMap { z in
                if let previous, previous.x.contains(x), previous.z.contains(z) { return nil }
                return LevelChunk(
                    x: x, z: z, dimension: 0, subChunkCount: UInt32(Self.sectionRange.count), payload: payload
                )
            }
        }
    }
}

struct ChunkView: Sendable {
    let position: SIMD3<Int32>
    let radius: Int32

    var centre: SIMD2<Int32> { SIMD2(position.x >> 4, position.z >> 4) }
    var x: ClosedRange<Int32> { (centre.x - radius)...(centre.x + radius) }
    var z: ClosedRange<Int32> { (centre.y - radius)...(centre.y + radius) }

    init(position: SIMD3<Int32>, radius: Int32) {
        self.position = position
        self.radius = radius
    }

    init?(position: SIMD3<Float>, radius: Int32) {
        guard let x = Int32(exactly: position.x.rounded(.down)),
              let y = Int32(exactly: position.y.rounded(.down)),
              let z = Int32(exactly: position.z.rounded(.down)) else { return nil }
        self.init(position: SIMD3(x, y, z), radius: radius)
    }
}
