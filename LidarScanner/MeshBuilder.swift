import ARKit
import simd

/// Convierte las mallas de reconstrucción de ARKit en una sola `MeshData`
/// en coordenadas de mundo, coloreando cada vértice con el color del punto
/// más cercano de la nube capturada.
enum MeshBuilder {
    static let fallbackColor = SIMD3<UInt8>(180, 180, 180)

    static func build(from anchors: [ARMeshAnchor], cloud: PointCloud) -> MeshData {
        var mesh = MeshData()
        let totalVertices = anchors.reduce(0) { $0 + $1.geometry.vertices.count }
        let totalIndices = anchors.reduce(0) { $0 + $1.geometry.faces.count * 3 }
        mesh.positions.reserveCapacity(totalVertices)
        mesh.colors.reserveCapacity(totalVertices)
        mesh.indices.reserveCapacity(totalIndices)

        for anchor in anchors {
            let geo = anchor.geometry
            let vertices = geo.vertices
            let faces = geo.faces
            guard faces.indexCountPerPrimitive == 3 else { continue }
            let base = UInt32(mesh.positions.count)
            let transform = anchor.transform

            let vBase = vertices.buffer.contents()
            for i in 0..<vertices.count {
                let ptr = vBase.advanced(by: vertices.offset + vertices.stride * i)
                    .assumingMemoryBound(to: Float.self)
                let world = transform * SIMD4<Float>(ptr[0], ptr[1], ptr[2], 1)
                let p = SIMD3(world.x, world.y, world.z)
                mesh.positions.append(p)
                mesh.colors.append(cloud.color(near: p) ?? fallbackColor)
            }

            let fBase = faces.buffer.contents()
            let bytes = faces.bytesPerIndex
            for idx in 0..<(faces.count * 3) {
                let value: UInt32
                if bytes == 4 {
                    value = fBase.advanced(by: idx * 4).assumingMemoryBound(to: UInt32.self).pointee
                } else {
                    value = UInt32(fBase.advanced(by: idx * 2).assumingMemoryBound(to: UInt16.self).pointee)
                }
                mesh.indices.append(base + value)
            }
        }
        return mesh
    }
}
