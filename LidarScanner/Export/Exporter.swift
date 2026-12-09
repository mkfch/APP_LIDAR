import Foundation
import simd

struct ExportOptions {
    // MicroStation / CAD / BIM
    var las = true
    var e57 = true
    var obj = true
    // Blender / Unreal Engine
    var glb = true
    var usd = false
    var ply = false
    // Otros
    var xyz = false
    /// Suelo en altura 0 y centro en planta en el origen. Desactívalo para
    /// conservar las coordenadas de ARKit (p. ej. al alinear varios escaneos).
    var recenter = true

    var wantsPoints: Bool { las || e57 || ply || xyz || usd }
    var wantsMesh: Bool { obj || glb || usd }
    var isEmpty: Bool { !(wantsPoints || wantsMesh) }
}

enum ExportError: LocalizedError {
    case empty
    var errorDescription: String? { "No hay datos para exportar." }
}

/// Exporta la nube de puntos y la malla a formatos para MicroStation, Blender
/// y Unreal Engine. No depende de ARKit (se prueba también fuera del iPhone).
///
/// Origen: con `recenter` el suelo queda en altura 0 y el centro en planta en
/// (0, 0) (ver `ExportFrame`).
///
/// Sistema de coordenadas: ARKit usa Y arriba. LAS, E57, PLY, XYZ, OBJ y USD se
/// escriben con Z arriba: (x, y, z)ARKit -> (x, -z, y), en metros. GLB se deja
/// en Y arriba porque así lo define el estándar glTF.
enum Exporter {

    /// Límite de puntos en el USD de texto (para que el archivo no sea enorme).
    static let usdPointLimit = 2_000_000

    static func makeOutputDirectory(in base: URL? = nil, date: Date = Date()) throws -> (url: URL, name: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let name = "Escaneo_\(formatter.string(from: date))"
        let root = base ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, name)
    }

    static func export(positions rawPositions: [SIMD3<Float>], colors: [SIMD3<UInt8>], mesh rawMesh: MeshData?,
                       voxelSize: Float, options: ExportOptions,
                       directory dir: URL, baseName name: String) throws -> [URL] {
        let offset = options.recenter ? ExportFrame.offset(points: rawPositions, mesh: rawMesh) : .zero
        let positions = options.wantsPoints ? ExportFrame.apply(offset, to: rawPositions) : []
        var mesh = rawMesh
        if options.wantsMesh {
            mesh?.positions = ExportFrame.apply(offset, to: rawMesh?.positions ?? [])
        } else {
            mesh = nil
        }

        let hasPoints = !positions.isEmpty
        let hasMesh = !(mesh?.isEmpty ?? true)
        guard (options.wantsPoints && hasPoints) || (options.wantsMesh && hasMesh) else {
            throw ExportError.empty
        }

        var urls: [URL] = []
        func file(_ suffix: String) -> URL { dir.appendingPathComponent(name + suffix) }

        if hasPoints {
            if options.las {
                let url = file(".las")
                try PointCloudWriters.writeLAS(positions: positions, colors: colors, to: url)
                urls.append(url)
            }
            if options.e57 {
                let url = file(".e57")
                try E57Writer.write(positions: positions, colors: colors, to: url, scanName: name)
                urls.append(url)
            }
            if options.ply {
                let url = file(".ply")
                try PointCloudWriters.writePLY(positions: positions, colors: colors, to: url)
                urls.append(url)
            }
            if options.xyz {
                let url = file(".xyz")
                try PointCloudWriters.writeXYZ(positions: positions, colors: colors, to: url)
                urls.append(url)
            }
        }

        if let mesh, hasMesh {
            if options.obj {
                let url = file("_malla.obj")
                try MeshWriters.writeOBJ(mesh, to: url)
                urls.append(url)
            }
            if options.glb {
                let url = file("_malla.glb")
                try MeshWriters.writeGLB(mesh, to: url)
                urls.append(url)
            }
        }

        if options.usd, hasPoints || hasMesh {
            var pts: [SIMD3<Float>] = []
            var cols: [SIMD3<UInt8>] = []
            if hasPoints {
                let step = max(1, (positions.count + usdPointLimit - 1) / usdPointLimit)
                pts.reserveCapacity(positions.count / step + 1)
                cols.reserveCapacity(positions.count / step + 1)
                var i = 0
                while i < positions.count {
                    pts.append(positions[i]); cols.append(colors[i]); i += step
                }
            }
            let url = file(".usda")
            try MeshWriters.writeUSDA(mesh: hasMesh ? mesh : nil, points: pts, pointColors: cols,
                                      pointWidth: max(voxelSize, 0.003), to: url)
            urls.append(url)
        }
        return urls
    }
}

/// Escritores de nube de puntos: LAS, PLY y XYZ.
enum PointCloudWriters {

    // MARK: - LAS 1.2, formato de punto 2 (XYZ + RGB)

    static func writeLAS(positions: [SIMD3<Float>], colors: [SIMD3<UInt8>], to url: URL) throws {
        var minP = SIMD3<Double>(repeating: .greatestFiniteMagnitude)
        var maxP = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
        for p in positions {
            let q = Axis.zUp(p)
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
            let q = Axis.zUp(positions[i])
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
            let q = Axis.zUp(positions[i])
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
            let q = Axis.zUp(positions[i])
            let c = colors[i]
            w.appendText("\(fmt(q.x)) \(fmt(q.y)) \(fmt(q.z)) \(c.x) \(c.y) \(c.z)\n")
        }
        try w.close()
    }
}
