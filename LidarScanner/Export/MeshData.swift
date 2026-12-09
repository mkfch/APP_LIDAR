import simd

/// Malla triangulada en coordenadas de mundo de ARKit (metros, Y arriba),
/// con un color sRGB por vértice. No depende de ARKit para poder probarse
/// fuera del iPhone.
struct MeshData {
    var positions: [SIMD3<Float>] = []
    var colors: [SIMD3<UInt8>] = []
    /// Normales por vértice (unitarias, mismo sistema que `positions`).
    /// Opcional: vacío si no se dispone de ellas.
    var normals: [SIMD3<Float>] = []
    /// Índices de triángulos (3 por cara), base 0.
    var indices: [UInt32] = []

    var isEmpty: Bool { positions.isEmpty || indices.isEmpty }
    var triangleCount: Int { indices.count / 3 }
    var hasNormals: Bool { !normals.isEmpty && normals.count == positions.count }
}

/// Conversión de ejes. ARKit: Y arriba. MicroStation, Blender, E57, LAS: Z arriba.
/// (x, y, z)ARKit -> (x, -z, y) mantiene el sistema dextrógiro. Es una
/// rotación, así que sirve igual para posiciones y para normales.
enum Axis {
    @inline(__always)
    static func zUp(_ p: SIMD3<Float>) -> SIMD3<Double> {
        SIMD3(Double(p.x), Double(-p.z), Double(p.y))
    }
}
