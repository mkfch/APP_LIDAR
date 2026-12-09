// Prueba de exportación sin iPhone: genera una nube y una malla sintéticas,
// las exporta a todos los formatos y deja los archivos para validarlos con
// lectores independientes (Tests/validate_exports.py).
import Foundation
import simd

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "export-test")
try? FileManager.default.removeItem(at: outDir)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// Nube: superficie de una esfera de 1 m de radio (coordenadas ARKit, Y arriba)
// centrada en (2, 1, -3). El color codifica la posición para poder comprobarlo.
let cloud = PointCloud()
cloud.reset(voxelSize: 0.01)
let center = SIMD3<Float>(2, 1, -3)
var rng = SystemRandomNumberGenerator()
while cloud.count < 50_000 {
    var d = SIMD3<Float>(Float.random(in: -1...1, using: &rng),
                         Float.random(in: -1...1, using: &rng),
                         Float.random(in: -1...1, using: &rng))
    let len = simd_length(d)
    guard len > 0.1 else { continue }
    d /= len
    let color = SIMD3<UInt8>(UInt8((d.x + 1) * 127.5), UInt8((d.y + 1) * 127.5), UInt8((d.z + 1) * 127.5))
    cloud.insert(center + d, color: color)
}

// Malla: icosaedro subdividido sobre la misma esfera, coloreado desde la nube.
var verts: [SIMD3<Float>] = []
var tris: [UInt32] = []
let t: Float = (1 + sqrt(5)) / 2
for v in [SIMD3<Float>(-1, t, 0), SIMD3(1, t, 0), SIMD3(-1, -t, 0), SIMD3(1, -t, 0),
          SIMD3(0, -1, t), SIMD3(0, 1, t), SIMD3(0, -1, -t), SIMD3(0, 1, -t),
          SIMD3(t, 0, -1), SIMD3(t, 0, 1), SIMD3(-t, 0, -1), SIMD3(-t, 0, 1)] {
    verts.append(simd_normalize(v))
}
tris = [0,11,5, 0,5,1, 0,1,7, 0,7,10, 0,10,11, 1,5,9, 5,11,4, 11,10,2, 10,7,6, 7,1,8,
        3,9,4, 3,4,2, 3,2,6, 3,6,8, 3,8,9, 4,9,5, 2,4,11, 6,2,10, 8,6,7, 9,8,1]
for _ in 0..<4 {
    var cache: [UInt64: UInt32] = [:]
    func mid(_ a: UInt32, _ b: UInt32) -> UInt32 {
        let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
        if let m = cache[key] { return m }
        verts.append(simd_normalize((verts[Int(a)] + verts[Int(b)]) / 2))
        cache[key] = UInt32(verts.count - 1)
        return UInt32(verts.count - 1)
    }
    var next: [UInt32] = []
    for f in stride(from: 0, to: tris.count, by: 3) {
        let a = tris[f], b = tris[f + 1], c = tris[f + 2]
        let ab = mid(a, b), bc = mid(b, c), ca = mid(c, a)
        next += [a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca]
    }
    tris = next
}
var mesh = MeshData()
mesh.positions = verts.map { center + $0 }
mesh.colors = mesh.positions.map { cloud.color(near: $0) ?? SIMD3(180, 180, 180) }
mesh.indices = tris
mesh.normals = verts  // esfera unitaria: la normal es la dirección desde el centro

var options = ExportOptions()
options.las = true; options.e57 = true; options.obj = true
options.glb = true; options.usd = true; options.ply = true; options.xyz = true

let urls = try Exporter.export(positions: cloud.positions, colors: cloud.colors, mesh: mesh,
                               voxelSize: cloud.voxelSize, options: options,
                               directory: outDir, baseName: "prueba")

// Datos de referencia para el validador (en Z arriba, como los archivos).
// Con `recenter` (por defecto) el exportador desplaza todo: suelo a 0 y
// centro en planta en el origen. El validador comprueba eso por su cuenta.
let shifted = center - ExportFrame.offset(points: cloud.positions, mesh: mesh)
let colored = mesh.colors.filter { $0 != SIMD3<UInt8>(180, 180, 180) }.count
let reference: [String: Any] = [
    "points": cloud.count,
    "vertices": mesh.positions.count,
    "triangles": mesh.triangleCount,
    "colored_vertices": colored,
    "center_zup": [Double(shifted.x), Double(-shifted.z), Double(shifted.y)],
    "radius": 1.0,
]
let json = try JSONSerialization.data(withJSONObject: reference, options: [.prettyPrinted, .sortedKeys])
try json.write(to: outDir.appendingPathComponent("reference.json"))

for u in urls {
    let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
    print("\(u.lastPathComponent)\t\(size) bytes")
}
