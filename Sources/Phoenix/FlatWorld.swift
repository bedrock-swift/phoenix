import WayGate

struct FlatWorld: Sendable {
    static let spawn = SIMD3<Int32>(0, 64, 0)
    static let playerPosition = SIMD3<Float>(0.5, 65.62, 0.5)
    static let sectionRange: ClosedRange<Int8> = -4...19
    static let floorY: Int8 = 3
    static let air: UInt32 = 3_690_217_760
    static let bedrock: UInt32 = 4_121_722_107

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

    func chunks(radius: Int32) -> [LevelChunk] {
        (-radius...radius).flatMap { x in
            (-radius...radius).map { z in
                LevelChunk(
                    x: x, z: z, dimension: 0, subChunkCount: UInt32(Self.sectionRange.count), payload: payload
                )
            }
        }
    }
}
