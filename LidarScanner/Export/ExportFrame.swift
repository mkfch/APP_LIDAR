import simd

/// Origen de exportación. ARKit pone el origen donde estaba el iPhone al
/// empezar (≈1,4 m sobre el suelo) con un rumbo arbitrario; al abrir el
/// escaneo en Blender o Unreal queda por debajo del suelo y lejos del pivote.
///
/// `offset` se resta a todas las posiciones (en coordenadas ARKit, Y arriba)
/// para que el suelo quede en altura 0 y el centro en planta en (0, 0).
enum ExportFrame {

    /// Percentil de altura que se toma como suelo. No se usa el mínimo porque
    /// unos pocos puntos con ruido bajo el suelo lo desplazarían.
    static let floorPercentile: Float = 0.01

    /// Máximo de muestras para estimar el suelo (evita ordenar millones de valores).
    static let sampleLimit = 200_000

    /// Desplazamiento en coordenadas ARKit. Usa la nube si la hay y, si no, la malla.
    static func offset(points: [SIMD3<Float>], mesh: MeshData?) -> SIMD3<Float> {
        let source: [SIMD3<Float>]
        if !points.isEmpty {
            source = points
        } else if let mesh, !mesh.positions.isEmpty {
            source = mesh.positions
        } else {
            return .zero
        }

        var minP = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxP = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for p in source {
            minP = simd_min(minP, p)
            maxP = simd_max(maxP, p)
        }

        let step = max(1, source.count / sampleLimit)
        var heights: [Float] = []
        heights.reserveCapacity(source.count / step + 1)
        var i = 0
        while i < source.count { heights.append(source[i].y); i += step }
        heights.sort()
        let floorY = heights[min(heights.count - 1, Int(Float(heights.count - 1) * floorPercentile))]

        let center = (minP + maxP) / 2
        return SIMD3(center.x, floorY, center.z)
    }

    static func apply(_ offset: SIMD3<Float>, to positions: [SIMD3<Float>]) -> [SIMD3<Float>] {
        offset == .zero ? positions : positions.map { $0 - offset }
    }
}
