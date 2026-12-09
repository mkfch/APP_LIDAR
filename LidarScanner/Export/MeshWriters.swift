import Foundation
import simd

/// Escritores de malla: OBJ (MicroStation / CAD), GLB y USD (Blender / Unreal).
enum MeshWriters {

    // MARK: - OBJ con color por vértice (Z arriba, metros)

    /// OBJ con la extensión habitual `v x y z r g b` (color 0…1). La leen
    /// Blender, MeshLab, CloudCompare y la mayoría de programas CAD; los que no
    /// la entienden ignoran el color.
    static func writeOBJ(_ mesh: MeshData, to url: URL) throws {
        let w = try BinaryFileWriter(url: url)
        w.appendText("# LidarScanner iOS - malla en metros, eje Z arriba\n")
        w.appendText("# Blender: File > Import > Wavefront (.obj) con Up Axis = Z y Forward Axis = Y\n")
        w.appendText("# \(mesh.positions.count) vertices, \(mesh.triangleCount) caras\n")
        w.appendText("o Escaneo\n")
        for i in 0..<mesh.positions.count {
            let q = Axis.zUp(mesh.positions[i])
            let c = mesh.colors[i]
            w.appendText("v \(fmt(q.x)) \(fmt(q.y)) \(fmt(q.z)) "
                         + "\(fmt(Double(c.x) / 255, 3)) \(fmt(Double(c.y) / 255, 3)) \(fmt(Double(c.z) / 255, 3))\n")
        }
        let normals = mesh.hasNormals
        if normals {
            for n in mesh.normals {
                let q = Axis.zUp(n)
                w.appendText("vn \(fmt(q.x)) \(fmt(q.y)) \(fmt(q.z))\n")
            }
        }
        var f = 0
        while f + 2 < mesh.indices.count {
            let a = mesh.indices[f] + 1, b = mesh.indices[f + 1] + 1, c = mesh.indices[f + 2] + 1
            w.appendText(normals ? "f \(a)//\(a) \(b)//\(b) \(c)//\(c)\n" : "f \(a) \(b) \(c)\n")
            f += 3
        }
        try w.close()
    }

    // MARK: - GLB (glTF 2.0 binario)

    /// glTF usa Y arriba y metros, igual que ARKit, así que no se convierten
    /// los ejes. Blender y Unreal lo orientan correctamente al importar.
    static func writeGLB(_ mesh: MeshData, to url: URL) throws {
        let n = mesh.positions.count
        let m = mesh.indices.count

        var minP = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxP = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for p in mesh.positions {
            minP = simd_min(minP, p)
            maxP = simd_max(maxP, p)
        }

        let hasNormals = mesh.hasNormals
        let positionsLength = n * 12
        let normalsLength = hasNormals ? n * 12 : 0
        let colorsLength = n * 8         // 4 × UInt16 normalizado (lineal)
        let indicesLength = m * 4
        let binLength = positionsLength + normalsLength + colorsLength + indicesLength

        // Orden en el búfer: posiciones, normales (opcional), colores, índices.
        let normalsOffset = positionsLength
        let colorsOffset = normalsOffset + normalsLength
        let indicesOffset = colorsOffset + colorsLength
        // Índices de accessor / bufferView según haya normales o no.
        let iPos = 0, iNrm = 1
        let iCol = hasNormals ? 2 : 1
        let iIdx = iCol + 1
        let normalAttr = hasNormals ? "\"NORMAL\":\(iNrm)," : ""
        let normalView = hasNormals
            ? "{\"buffer\":0,\"byteOffset\":\(normalsOffset),\"byteLength\":\(normalsLength),\"target\":34962},"
            : ""
        let normalAccessor = hasNormals
            ? "{\"bufferView\":\(iNrm),\"componentType\":5126,\"count\":\(n),\"type\":\"VEC3\"},"
            : ""

        func arr(_ v: SIMD3<Float>) -> String { "[\(v.x),\(v.y),\(v.z)]" }

        let json = """
        {"asset":{"version":"2.0","generator":"LidarScanner iOS"},\
        "scene":0,"scenes":[{"name":"Escaneo","nodes":[0]}],\
        "nodes":[{"name":"Escaneo","mesh":0}],\
        "meshes":[{"name":"Malla","primitives":[{"attributes":{"POSITION":\(iPos),\(normalAttr)"COLOR_0":\(iCol)},"indices":\(iIdx),"mode":4,"material":0}]}],\
        "materials":[{"name":"ColorVertice","doubleSided":true,\
        "pbrMetallicRoughness":{"baseColorFactor":[1,1,1,1],"metallicFactor":0,"roughnessFactor":1}}],\
        "buffers":[{"byteLength":\(binLength)}],\
        "bufferViews":[\
        {"buffer":0,"byteOffset":0,"byteLength":\(positionsLength),"target":34962},\
        \(normalView)\
        {"buffer":0,"byteOffset":\(colorsOffset),"byteLength":\(colorsLength),"target":34962},\
        {"buffer":0,"byteOffset":\(indicesOffset),"byteLength":\(indicesLength),"target":34963}],\
        "accessors":[\
        {"bufferView":\(iPos),"componentType":5126,"count":\(n),"type":"VEC3","min":\(arr(minP)),"max":\(arr(maxP))},\
        \(normalAccessor)\
        {"bufferView":\(iCol),"componentType":5123,"normalized":true,"count":\(n),"type":"VEC4"},\
        {"bufferView":\(iIdx),"componentType":5125,"count":\(m),"type":"SCALAR"}]}
        """
        var jsonData = Data(json.utf8)
        while jsonData.count % 4 != 0 { jsonData.append(0x20) }

        let totalLength = 12 + 8 + jsonData.count + 8 + binLength

        let w = try BinaryFileWriter(url: url)
        w.append(UInt32(0x4654_6C67))   // "glTF"
        w.append(UInt32(2))
        w.append(UInt32(totalLength))
        w.append(UInt32(jsonData.count))
        w.append(UInt32(0x4E4F_534A))   // "JSON"
        w.appendData(jsonData)
        w.append(UInt32(binLength))
        w.append(UInt32(0x004E_4942))   // "BIN\0"
        for p in mesh.positions { w.append(p.x); w.append(p.y); w.append(p.z) }
        if hasNormals {
            for v in mesh.normals { w.append(v.x); w.append(v.y); w.append(v.z) }
        }
        let lin = ColorSpace.srgbToLinear
        for c in mesh.colors {
            w.append(UInt16(lin[Int(c.x)] * 65535))
            w.append(UInt16(lin[Int(c.y)] * 65535))
            w.append(UInt16(lin[Int(c.z)] * 65535))
            w.append(UInt16(65535))
        }
        for i in mesh.indices { w.append(i) }
        try w.close()
    }

    // MARK: - USD (texto .usda)

    /// Escena USD con la malla y, opcionalmente, la nube de puntos.
    /// Z arriba, metros. Blender y Unreal Engine 5 la importan directamente.
    static func writeUSDA(mesh: MeshData?, points: [SIMD3<Float>], pointColors: [SIMD3<UInt8>],
                          pointWidth: Float, to url: URL) throws {
        let w = try BinaryFileWriter(url: url)
        w.appendText("""
        #usda 1.0
        (
            defaultPrim = "Escaneo"
            doc = "LidarScanner iOS"
            metersPerUnit = 1
            upAxis = "Z"
        )

        def Xform "Escaneo"
        {

        """)
        let lin = ColorSpace.srgbToLinear

        func writePoints(_ ps: [SIMD3<Float>]) {
            w.appendText("        point3f[] points = [")
            for (i, p) in ps.enumerated() {
                let q = Axis.zUp(p)
                w.appendText(i == 0 ? "" : ", ")
                w.appendText("(\(fmt(q.x)), \(fmt(q.y)), \(fmt(q.z)))")
            }
            w.appendText("]\n")
        }

        func writeColors(_ cs: [SIMD3<UInt8>]) {
            w.appendText("        color3f[] primvars:displayColor = [")
            for (i, c) in cs.enumerated() {
                w.appendText(i == 0 ? "" : ", ")
                w.appendText("(\(fmt(Double(lin[Int(c.x)]), 4)), \(fmt(Double(lin[Int(c.y)]), 4)), \(fmt(Double(lin[Int(c.z)]), 4)))")
            }
            w.appendText("] (\n            interpolation = \"vertex\"\n        )\n")
        }

        if let mesh, !mesh.isEmpty {
            w.appendText("    def Mesh \"Malla\"\n    {\n")
            w.appendText("        uniform token subdivisionScheme = \"none\"\n")
            w.appendText("        uniform bool doubleSided = 1\n")
            w.appendText("        int[] faceVertexCounts = [")
            for t in 0..<mesh.triangleCount { w.appendText(t == 0 ? "3" : ", 3") }
            w.appendText("]\n        int[] faceVertexIndices = [")
            for (i, idx) in mesh.indices.enumerated() { w.appendText(i == 0 ? "\(idx)" : ", \(idx)") }
            w.appendText("]\n")
            writePoints(mesh.positions)
            if mesh.hasNormals {
                w.appendText("        normal3f[] normals = [")
                for (i, v) in mesh.normals.enumerated() {
                    let q = Axis.zUp(v)
                    w.appendText(i == 0 ? "" : ", ")
                    w.appendText("(\(fmt(q.x)), \(fmt(q.y)), \(fmt(q.z)))")
                }
                w.appendText("] (\n            interpolation = \"vertex\"\n        )\n")
            }
            writeColors(mesh.colors)
            w.appendText("    }\n\n")
        }

        if !points.isEmpty {
            w.appendText("    def Points \"NubeDePuntos\"\n    {\n")
            writePoints(points)
            writeColors(pointColors)
            w.appendText("        float[] widths = [\(fmt(Double(pointWidth), 4))] (\n            interpolation = \"constant\"\n        )\n")
            w.appendText("    }\n")
        }
        w.appendText("}\n")
        try w.close()
    }
}
