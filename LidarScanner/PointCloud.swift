import simd

/// Nube de puntos acumulada con filtrado por vóxel (evita duplicados al pasar
/// varias veces por la misma zona). Solo se debe usar desde una única cola.
final class PointCloud {
    private(set) var positions: [SIMD3<Float>] = []
    private(set) var colors: [SIMD3<UInt8>] = []
    private var occupied = Set<Int64>()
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
        occupied = []
        positions.reserveCapacity(500_000)
        colors.reserveCapacity(500_000)
    }

    /// Inserta un punto si su vóxel aún está vacío. Devuelve `true` si se añadió.
    @inline(__always)
    @discardableResult
    func insert(_ p: SIMD3<Float>, color: SIMD3<UInt8>) -> Bool {
        guard positions.count < maxPoints else { return false }
        let ix = Int64((p.x * invVoxel).rounded(.down)) & 0x1FFFFF
        let iy = Int64((p.y * invVoxel).rounded(.down)) & 0x1FFFFF
        let iz = Int64((p.z * invVoxel).rounded(.down)) & 0x1FFFFF
        let key = (ix << 42) | (iy << 21) | iz
        guard occupied.insert(key).inserted else { return false }
        positions.append(p)
        colors.append(color)
        return true
    }
}
