import ARKit
import SceneKit
import Combine

enum ScanMode: String, CaseIterable, Identifiable {
    case room = "Habitación"
    case object = "Objeto"

    var id: String { rawValue }

    /// Profundidad máxima aceptada (m). El LiDAR del iPhone llega a ~5 m.
    var maxDepth: Float { self == .room ? 5.0 : 1.2 }
    /// Resolución de la nube (tamaño de vóxel en metros).
    var voxelSize: Float { self == .room ? 0.01 : 0.003 }
    var resolutionLabel: String { self == .room ? "1 cm" : "3 mm" }
}

/// Gestiona la sesión AR, acumula la nube de puntos a partir del mapa de
/// profundidad del LiDAR y genera la vista previa.
final class ScanSession: NSObject, ObservableObject, ARSessionDelegate {
    // Estado publicado (solo se modifica en el hilo principal)
    @Published private(set) var pointCount = 0
    @Published private(set) var isCapturing = false
    @Published private(set) var statusMessage = "Iniciando…"
    @Published var mode: ScanMode = .room

    let isSupported = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    let session = ARSession()
    let previewNode = SCNNode()

    // Estado de procesamiento (solo se toca en `queue`)
    private let queue = DispatchQueue(label: "lidar.scan.processing", qos: .userInitiated)
    private let cloud = PointCloud()
    private var capturing = false
    private var activeMode: ScanMode = .room
    private var lastIntegration: TimeInterval = 0
    private var lastPreview: TimeInterval = 0
    private var cloudChanged = false
    private var lastStatus = ""

    private let previewLimit = 300_000

    // MARK: - Control

    func start() {
        guard isSupported else { return }
        session.delegate = self
        session.delegateQueue = queue
        queue.async { self.cloud.reset(voxelSize: self.activeMode.voxelSize) }
        runSession()
    }

    private func runSession() {
        let config = ARWorldTrackingConfiguration()
        config.frameSemantics = [.sceneDepth, .smoothedSceneDepth]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
    }

    func toggleCapture() {
        let newValue = !isCapturing
        isCapturing = newValue
        queue.async { self.capturing = newValue }
    }

    func reset() {
        isCapturing = false
        pointCount = 0
        previewNode.geometry = nil
        let mode = self.mode
        queue.async {
            self.capturing = false
            self.activeMode = mode
            self.cloud.reset(voxelSize: mode.voxelSize)
            self.cloudChanged = false
        }
        runSession()
    }

    func setMode(_ newMode: ScanMode) {
        guard newMode != mode else { return }
        mode = newMode
        reset()
    }

    // MARK: - Exportación

    func export(options: ExportOptions, completion: @escaping (Result<[URL], Error>) -> Void) {
        isCapturing = false
        let meshAnchors = options.wantsMesh
            ? (session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? [])
            : []
        queue.async {
            self.capturing = false
            let result = Result { () -> [URL] in
                let mesh = meshAnchors.isEmpty ? nil : MeshBuilder.build(from: meshAnchors, cloud: self.cloud)
                let output = try Exporter.makeOutputDirectory()
                return try Exporter.export(positions: self.cloud.positions,
                                           colors: self.cloud.colors,
                                           mesh: mesh,
                                           voxelSize: self.cloud.voxelSize,
                                           options: options,
                                           directory: output.url,
                                           baseName: output.name)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - ARSessionDelegate (se ejecuta en `queue`)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let t = frame.timestamp
        var tracking = false
        if case .normal = frame.camera.trackingState { tracking = true }

        if capturing, tracking, t - lastIntegration > 0.15 {
            lastIntegration = t
            integrate(frame)
            if cloud.isFull {
                capturing = false
                DispatchQueue.main.async { self.isCapturing = false }
            }
        }

        if cloudChanged, t - lastPreview > 0.8 {
            lastPreview = t
            cloudChanged = false
            let geometry = buildPreview()
            let count = cloud.count
            DispatchQueue.main.async {
                self.previewNode.geometry = geometry
                self.pointCount = count
            }
        }

        let status = statusText(for: frame.camera.trackingState)
        if status != lastStatus {
            lastStatus = status
            DispatchQueue.main.async { self.statusMessage = status }
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        DispatchQueue.main.async { self.statusMessage = "Error: \(error.localizedDescription)" }
    }

    private func statusText(for state: ARCamera.TrackingState) -> String {
        if cloud.isFull { return "Límite de puntos alcanzado: exporta o reinicia" }
        switch state {
        case .normal:
            return capturing ? "Capturando… mueve el iPhone despacio" : "Listo para capturar"
        case .notAvailable:
            return "Seguimiento no disponible"
        case .limited(let reason):
            switch reason {
            case .initializing: return "Iniciando… mueve el iPhone suavemente"
            case .excessiveMotion: return "Muévete más despacio"
            case .insufficientFeatures: return "Poca textura: apunta a zonas con más detalle"
            case .relocalizing: return "Relocalizando…"
            @unknown default: return "Seguimiento limitado"
            }
        }
    }

    // MARK: - Integración de profundidad

    private func integrate(_ frame: ARFrame) {
        guard let depthData = frame.smoothedSceneDepth ?? frame.sceneDepth,
              let confidenceMap = depthData.confidenceMap else { return }
        let depthMap = depthData.depthMap
        let image = frame.capturedImage
        guard CVPixelBufferGetPlaneCount(image) >= 2 else { return }

        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        CVPixelBufferLockBaseAddress(confidenceMap, .readOnly)
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(depthMap, .readOnly)
            CVPixelBufferUnlockBaseAddress(confidenceMap, .readOnly)
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
        }

        guard let depthBase = CVPixelBufferGetBaseAddress(depthMap),
              let confBase = CVPixelBufferGetBaseAddress(confidenceMap),
              let yBase = CVPixelBufferGetBaseAddressOfPlane(image, 0),
              let cBase = CVPixelBufferGetBaseAddressOfPlane(image, 1) else { return }

        let dw = CVPixelBufferGetWidth(depthMap)
        let dh = CVPixelBufferGetHeight(depthMap)
        let depthRow = CVPixelBufferGetBytesPerRow(depthMap)
        let confRow = CVPixelBufferGetBytesPerRow(confidenceMap)

        let iw = CVPixelBufferGetWidthOfPlane(image, 0)
        let ih = CVPixelBufferGetHeightOfPlane(image, 0)
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let cRow = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
        let yPtr = yBase.assumingMemoryBound(to: UInt8.self)
        let cPtr = cBase.assumingMemoryBound(to: UInt8.self)

        // Intrínsecos referidos a la resolución de la imagen de color
        let K = frame.camera.intrinsics
        let res = frame.camera.imageResolution
        let fx = K[0][0], fy = K[1][1], cx = K[2][0], cy = K[2][1]
        let sx = Float(res.width) / Float(dw)
        let sy = Float(res.height) / Float(dh)
        let colorScaleX = Float(iw) / Float(res.width)
        let colorScaleY = Float(ih) / Float(res.height)

        let camToWorld = frame.camera.transform
        let maxDepth = activeMode.maxDepth
        let minConfidence = UInt8(ARConfidenceLevel.high.rawValue)

        var added = 0
        for v in 0..<dh {
            let dRowPtr = depthBase.advanced(by: v * depthRow).assumingMemoryBound(to: Float32.self)
            let cfRowPtr = confBase.advanced(by: v * confRow).assumingMemoryBound(to: UInt8.self)
            for u in 0..<dw {
                let d = dRowPtr[u]
                guard d.isFinite, d > 0.1, d < maxDepth, cfRowPtr[u] >= minConfidence else { continue }

                let px = (Float(u) + 0.5) * sx
                let py = (Float(v) + 0.5) * sy
                let xc = (px - cx) * d / fx
                let yc = (py - cy) * d / fy
                // Cámara ARKit: +X derecha, +Y arriba, mira hacia -Z
                let world = camToWorld * SIMD4<Float>(xc, -yc, -d, 1)

                // Color (YCbCr 4:2:0, BT.601 rango completo)
                let ix = min(Int(px * colorScaleX), iw - 1)
                let iy = min(Int(py * colorScaleY), ih - 1)
                let yv = Float(yPtr[iy * yRow + ix])
                let ci = (iy / 2) * cRow + (ix / 2) * 2
                let cb = Float(cPtr[ci]) - 128
                let cr = Float(cPtr[ci + 1]) - 128
                let r = yv + 1.402 * cr
                let g = yv - 0.344136 * cb - 0.714136 * cr
                let b = yv + 1.772 * cb
                let color = SIMD3<UInt8>(clamp8(r), clamp8(g), clamp8(b))

                if cloud.insert(SIMD3(world.x, world.y, world.z), color: color) { added += 1 }
            }
        }
        if added > 0 { cloudChanged = true }
    }

    @inline(__always)
    private func clamp8(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v))) }

    // MARK: - Vista previa

    private func buildPreview() -> SCNGeometry? {
        let n = cloud.count
        guard n > 0 else { return nil }
        let step = max(1, (n + previewLimit - 1) / previewLimit)

        var pos: [SIMD3<Float>] = []
        var col: [SIMD3<Float>] = []
        pos.reserveCapacity(n / step + 1)
        col.reserveCapacity(n / step + 1)
        let positions = cloud.positions
        let colors = cloud.colors
        var i = 0
        while i < n {
            pos.append(positions[i])
            let c = colors[i]
            col.append(SIMD3<Float>(Float(c.x), Float(c.y), Float(c.z)) / 255)
            i += step
        }
        let indices = (0..<UInt32(pos.count)).map { $0 }

        let stride = MemoryLayout<SIMD3<Float>>.stride
        let posSource = SCNGeometrySource(data: pos.withUnsafeBufferPointer { Data(buffer: $0) },
                                          semantic: .vertex, vectorCount: pos.count,
                                          usesFloatComponents: true, componentsPerVector: 3,
                                          bytesPerComponent: 4, dataOffset: 0, dataStride: stride)
        let colSource = SCNGeometrySource(data: col.withUnsafeBufferPointer { Data(buffer: $0) },
                                          semantic: .color, vectorCount: col.count,
                                          usesFloatComponents: true, componentsPerVector: 3,
                                          bytesPerComponent: 4, dataOffset: 0, dataStride: stride)
        let element = SCNGeometryElement(data: indices.withUnsafeBufferPointer { Data(buffer: $0) },
                                         primitiveType: .point, primitiveCount: indices.count,
                                         bytesPerIndex: 4)
        element.pointSize = 3
        element.minimumPointScreenSpaceRadius = 1
        element.maximumPointScreenSpaceRadius = 3

        let geometry = SCNGeometry(sources: [posSource, colSource], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        geometry.materials = [material]
        return geometry
    }
}
