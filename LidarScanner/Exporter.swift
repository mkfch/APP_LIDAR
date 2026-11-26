import ARKit
import simd

struct ExportOptions {
    var las = true
    var ply = true
    var xyz = false
    var objMesh = true
}

enum ExportError: LocalizedError {
    case empty
    var errorDescription: String? { "No hay datos para exportar." }
}

/// Exporta la nube de puntos y la malla a formatos compatibles con MicroStation.
///
/// Sistema de coordenadas: ARKit usa Y hacia arriba; MicroStation usa Z hacia
/// arriba. Al exportar se convierte (x, y, z)ARKit -> (x, -z, y), en metros.
enum Exporter {

    @inline(__always)
    static func toZUp(_ p: SIMD3<Float>) -> SIMD3<Double> {
        SIMD3(Double(p.x), Double(-p.z), Double(p.y))
    }

    static func export(positions: [SIMD3<Float>], colors: [SIMD3<UInt8>],
                       meshAnchors: [ARMeshAnchor], options: ExportOptions) throws -> [URL] {
        let wantsPoints = options.las || options.ply || options.xyz
        guard (wantsPoints && !positions.isEmpty) || (options.objMesh && !meshAnchors.isEmpty) else {
            throw ExportError.empty
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let name = "Escaneo_\(formatter.string(from: Date()))"
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var urls: [URL] = []
        if !positions.isEmpty {
            if options.las {
                let url = dir.appendingPathComponent("\(name).las")
                try writeLAS(positions: positions, colors: colors, to: url)
                urls.append(url)
            }
            if options.ply {
                let url = dir.appendingPathComponent("\(name).ply")
                try writePLY(positions: positions, colors: colors, to: url)
                urls.append(url)
            }
            if options.xyz {
                let url = dir.appendingPathComponent("\(name).xyz")
                try writeXYZ(positions: positions, colors: colors, to: url)
                urls.append(url)
            }
        }
        if options.objMesh, !meshAnchors.isEmpty {
            let url = dir.appendingPathComponent("\(name)_malla.obj")
            try writeOBJ(meshAnchors: meshAnchors, to: url)
            urls.append(url)
        }
        return urls
    }

    // MARK: - LAS 1.2, formato de punto 2 (XYZ + RGB)

    static func writeLAS(positions: [SIMD3<Float>], colors: [SIMD3<UInt8>], to url: URL) throws {
        var minP = SIMD3<Double>(repeating: .greatestFiniteMagnitude)
        var maxP = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
        for p in positions {
            let q = toZUp(p)
            minP = simd_min(minP, q)
            maxP = simd_max(maxP, q)
        }
        let scale = 0.0001 // 0,1 mm
        let offset = SIMD3<Double>(minP.x.rounded(.down), minP.y.rounded(.down), minP.z.rounded(.down))

        let w = try BinaryFileWriter(url: url)
        let now = Date()
        let cal = Calendar(identifier: .gregorian)
        let dayOfYear = cal.ordinality(of: .day, in: .year, for: now) ?? 1
        let year = cal.component(.year, from: now)

        // Cabecera pública (227 bytes)
        w.appendFixedString("LASF", length: 4)
        w.append(UInt16(0))            // File Source ID
        w.append(UInt16(0))            // Global Encoding
        w.appendZeros(16)              // GUID
        w.append(UInt8(1))             // Versión mayor
        w.append(UInt8(2))             // Versión menor
        w.appendFixedString("iPhone LiDAR", length: 32)
        w.appendFixedString("LidarScanner iOS", length: 32)
        w.append(UInt16(dayOfYear))
        w.append(UInt16(year))
        w.append(UInt16(227))          // Tamaño cabecera
        w.append(UInt32(227))          // Offset a los puntos
        w.append(UInt32(0))            // Nº de VLR
        w.append(UInt8(2))             // Formato de punto
        w.append(UInt16(26))           // Longitud del registro
        w.append(UInt32(positions.count))
        w.append(UInt32(positions.count)) // Puntos por retorno [1..5]
        w.append(UInt32(0)); w.append(UInt32(0)); w.append(UInt32(0)); w.append(UInt32(0))
        w.append(scale); w.append(scale); w.append(scale)
        w.append(offset.x); w.append(offset.y); w.append(offset.z)
        w.append(maxP.x); w.append(minP.x)
        w.append(maxP.y); w.append(minP.y)
        w.append(maxP.z); w.append(minP.z)

        for i in 0..<positions.count {
            let q = toZUp(positions[i])
            let c = colors[i]
            w.append(Int32(((q.x - offset.x) / scale).rounded()))
            w.append(Int32(((q.y - offset.y) / scale).rounded()))
            w.append(Int32(((q.z - offset.z) / scale).rounded()))
            let lum = 0.299 * Double(c.x) + 0.587 * Double(c.y) + 0.114 * Double(c.z)
            w.append(UInt16(lum * 257))  // Intensidad (luminancia)
            w.append(UInt8(0b0000_1001)) // Retorno 1 de 1
            w.append(UInt8(0))           // Clasificación
            w.append(Int8(0))            // Ángulo de escaneo
            w.append(UInt8(0))           // User data
            w.append(UInt16(0))          // Point source ID
            w.append(UInt16(c.x) * 257)
            w.append(UInt16(c.y) * 257)
            w.append(UInt16(c.z) * 257)
        }
        try w.close()
    }

    // MARK: - PLY binario

    static func writePLY(positions: [SIMD3<Float>], colors: [SIMD3<UInt8>], to url: URL) throws {
        let w = try BinaryFileWriter(url: url)
        w.appendText("""
        ply
        format binary_little_endian 1.0
        comment LidarScanner iOS - metros, Z arriba
        element vertex \(positions.count)
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        end_header

        """)
        for i in 0..<positions.count {
            let q = toZUp(positions[i])
            let c = colors[i]
            w.append(Float(q.x)); w.append(Float(q.y)); w.append(Float(q.z))
            w.append(c.x); w.append(c.y); w.append(c.z)
        }
        try w.close()
    }

    // MARK: - XYZ texto (x y z r g b)

    static func writeXYZ(positions: [SIMD3<Float>], colors: [SIMD3<UInt8>], to url: URL) throws {
        let w = try BinaryFileWriter(url: url)
        for i in 0..<positions.count {
            let q = toZUp(positions[i])
            let c = colors[i]
            w.appendText("\(fmt(q.x)) \(fmt(q.y)) \(fmt(q.z)) \(c.x) \(c.y) \(c.z)\n")
        }
        try w.close()
    }

    private static func fmt(_ v: Double) -> String {
        String(format: "%.4f", v)
    }

    // MARK: - OBJ (malla de reconstrucción de escena)

    static func writeOBJ(meshAnchors: [ARMeshAnchor], to url: URL) throws {
        let w = try BinaryFileWriter(url: url)
        w.appendText("# LidarScanner iOS - malla en metros, Z arriba\n")
        var vertexOffset = 1
        for (n, anchor) in meshAnchors.enumerated() {
            let geo = anchor.geometry
            let vertices = geo.vertices
            let faces = geo.faces
            let transform = anchor.transform
            w.appendText("o malla_\(n)\n")

            let vBase = vertices.buffer.contents()
            for i in 0..<vertices.count {
                let ptr = vBase.advanced(by: vertices.offset + vertices.stride * i)
                    .assumingMemoryBound(to: Float.self)
                let local = SIMD4<Float>(ptr[0], ptr[1], ptr[2], 1)
                let world = transform * local
                let q = toZUp(SIMD3(world.x, world.y, world.z))
                w.appendText("v \(fmt(q.x)) \(fmt(q.y)) \(fmt(q.z))\n")
            }

            let fBase = faces.buffer.contents()
            let perFace = faces.indexCountPerPrimitive
            let bytes = faces.bytesPerIndex
            for f in 0..<faces.count {
                var line = "f"
                for k in 0..<perFace {
                    let idx = f * perFace + k
                    let value: Int
                    if bytes == 4 {
                        value = Int(fBase.advanced(by: idx * 4).assumingMemoryBound(to: UInt32.self).pointee)
                    } else {
                        value = Int(fBase.advanced(by: idx * 2).assumingMemoryBound(to: UInt16.self).pointee)
                    }
                    line += " \(value + vertexOffset)"
                }
                w.appendText(line + "\n")
            }
            vertexOffset += vertices.count
        }
        try w.close()
    }
}

/// Escritura binaria little-endian con búfer, para archivos grandes.
final class BinaryFileWriter {
    private let handle: FileHandle
    private var buffer = Data()
    private var writeError: Error?

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(1 << 22)
    }

    func append<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { buffer.append(contentsOf: $0) }
        flushIfNeeded()
    }

    func append(_ value: Float) { append(value.bitPattern) }
    func append(_ value: Double) { append(value.bitPattern) }

    func appendZeros(_ count: Int) {
        buffer.append(contentsOf: [UInt8](repeating: 0, count: count))
    }

    func appendFixedString(_ s: String, length: Int) {
        var bytes = Array(s.utf8.prefix(length))
        bytes += [UInt8](repeating: 0, count: length - bytes.count)
        buffer.append(contentsOf: bytes)
    }

    func appendText(_ s: String) {
        buffer.append(contentsOf: Array(s.utf8))
        flushIfNeeded()
    }

    private func flushIfNeeded() {
        if buffer.count >= (1 << 22) { flush() }
    }

    private func flush() {
        guard !buffer.isEmpty, writeError == nil else { return }
        do { try handle.write(contentsOf: buffer) } catch { writeError = error }
        buffer.removeAll(keepingCapacity: true)
    }

    func close() throws {
        flush()
        try handle.close()
        if let writeError { throw writeError }
    }
}
