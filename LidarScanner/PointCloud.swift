import simd

/// Nube de puntos acumulada con filtrado por vóxel (evita duplicados al pasar
/// varias veces por la misma zona). Solo se debe usar desde una única cola.
final class PointCloud {
    private(set) var positions: [SIMD3<Float>] = []
    private(set) var colors: [SIMD3<UInt8>] = []
    /// Vóxel ocupado -> índice del punto que lo ocupa.
    private var voxels: [Int64: Int32] = [:]
    private(set) var voxelSize: Float = 0.01
    private var invVoxel: Float = 100

    let maxPoints = 4_000_000

    var count: Int { positions.count }
    var isFull: Bool { positions.count >= maxPoints }

    func reset(voxelSize: Float) {
        self.voxelSize = voxelSize
        invVoxel = 1 / voxelSize
        positions = []
        colors = []
        voxels = [:]
        positions.reserveCapacity(500_000)
        colors.reserveCapacity(500_000)
        voxels.reserveCapacity(500_000)
    }

    @inline(__always)
    private func cell(_ p: SIMD3<Float>) -> SIMD3<Int64> {
        SIMD3(Int64((p.x * invVoxel).rounded(.down)),
              Int64((p.y * invVoxel).rounded(.down)),
              Int64((p.z * invVoxel).rounded(.down)))
    }

    @inline(__always)
    private static func key(_ c: SIMD3<Int64>) -> Int64 {
        ((c.x & 0x1FFFFF) << 42) | ((c.y & 0x1FFFFF) << 21) | (c.z & 0x1FFFFF)
    }

    /// Inserta un punto si su vóxel aún está vacío. Devuelve `true` si se añadió.
    @inline(__always)
    @discardableResult
    func insert(_ p: SIMD3<Float>, color: SIMD3<UInt8>) -> Bool {
        guard positions.count < maxPoints else { return false }
        let k = Self.key(cell(p))
        guard voxels[k] == nil else { return false }
        voxels[k] = Int32(positions.count)
        positions.append(p)
        colors.append(color)
        return true
    }

    /// Color del punto más cercano a `p`, buscando hasta `maxRadius` vóxeles
    /// alrededor. Se usa para colorear la malla con los colores de la nube.
    func color(near p: SIMD3<Float>, maxRadius: Int = 3) -> SIMD3<UInt8>? {
        guard !positions.isEmpty else { return nil }
        let c = cell(p)
        for r in 1...max(1, maxRadius) {
            var best = Float.greatestFiniteMagnitude
            var bestIndex = -1
            let r64 = Int64(r)
            for dx in -r64...r64 {
                for dy in -r64...r64 {
                    for dz in -r64...r64 {
                        guard let i = voxels[Self.key(c &+ SIMD3(dx, dy, dz))] else { continue }
                        let d = simd_distance_squared(positions[Int(i)], p)
                        if d < best { best = d; bestIndex = Int(i) }
                    }
                }
            }
            if bestIndex >= 0 { return colors[bestIndex] }
        }
        return nil
    }
}
