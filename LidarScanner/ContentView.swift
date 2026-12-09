import SwiftUI
import ARKit
import SceneKit

struct ContentView: View {
    @StateObject private var scan = ScanSession()
    @State private var showExport = false

    var body: some View {
        Group {
            if scan.isSupported {
                scannerView
            } else {
                UnsupportedView()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var scannerView: some View {
        ZStack {
            ARViewContainer(scan: scan)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                statusBar
                Spacer()
                controls
            }
            .padding()
        }
        .onAppear { scan.start() }
        .sheet(isPresented: $showExport) {
            ExportView(scan: scan)
        }
    }

    private var statusBar: some View {
        VStack(spacing: 4) {
            Text(scan.statusMessage)
                .font(.subheadline.weight(.semibold))
            Text("\(scan.pointCount.formatted()) puntos · resolución \(scan.mode.resolutionLabel)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var controls: some View {
        VStack(spacing: 16) {
            Picker("Modo", selection: Binding(get: { scan.mode }, set: { scan.setMode($0) })) {
                ForEach(ScanMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(scan.isCapturing)

            HStack {
                circleButton(icon: "trash", label: "Reiniciar") { scan.reset() }
                    .disabled(scan.isCapturing)

                Spacer()

                Button { scan.toggleCapture() } label: {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 4).frame(width: 78, height: 78)
                        if scan.isCapturing {
                            RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30)
                        } else {
                            Circle().fill(.red).frame(width: 62, height: 62)
                        }
                    }
                }
                .accessibilityLabel(scan.isCapturing ? "Pausar captura" : "Iniciar captura")

                Spacer()

                circleButton(icon: "square.and.arrow.up", label: "Exportar") { showExport = true }
                    .disabled(scan.isCapturing || scan.pointCount == 0)
            }
            .padding(.horizontal, 24)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    private func circleButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title2)
                    .frame(width: 52, height: 52)
                    .background(.white.opacity(0.15), in: Circle())
                Text(label).font(.caption2)
            }
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Vista AR

struct ARViewContainer: UIViewRepresentable {
    let scan: ScanSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = scan.session
        view.automaticallyUpdatesLighting = false
        view.rendersCameraGrain = false
        view.scene.rootNode.addChildNode(scan.previewNode)
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

// MARK: - Exportación

struct ExportView: View {
    @ObservedObject var scan: ScanSession
    @Environment(\.dismiss) private var dismiss
    @State private var options = ExportOptions()
    @State private var exporting = false
    @State private var files: [URL] = []
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("LAS · nube de puntos", isOn: $options.las)
                    Toggle("E57 · nube de puntos", isOn: $options.e57)
                    Toggle("OBJ · malla con color", isOn: $options.obj)
                } header: {
                    Text("MicroStation / CAD / BIM")
                } footer: {
                    Text("LAS y E57: Reality Modeling › Point Clouds › Attach. OBJ: File › Import.")
                }

                Section {
                    Toggle("GLB · malla con color", isOn: $options.glb)
                    Toggle("USD · malla + nube", isOn: $options.usd)
                    Toggle("PLY · nube de puntos", isOn: $options.ply)
                } header: {
                    Text("Blender / Unreal Engine 5")
                } footer: {
                    Text("GLB: malla recomendada para Blender (File › Import › glTF) y Unreal Engine 5 (arrastrar al Content Browser). En UE5, la nube LAS o E57 se abre con el plugin LiDAR Point Cloud. USD: solo Blender.")
                }

                Section {
                    Toggle("XYZ · texto (x y z r g b)", isOn: $options.xyz)
                } header: {
                    Text("Otros · \(scan.pointCount.formatted()) puntos")
                }

                Section {
                    Toggle("Suelo en altura 0 y centrado", isOn: $options.recenter)
                } header: {
                    Text("Origen")
                } footer: {
                    Text("Recomendado para Blender y Unreal Engine 5: el escaneo aparece apoyado en el suelo y en el centro de la escena. Desactívalo para conservar las coordenadas originales de ARKit. Coordenadas en metros con el eje Z hacia arriba (GLB usa Y arriba, como define el estándar glTF).")
                }

                Section {
                    if exporting {
                        HStack { ProgressView(); Text("Exportando…") }
                    } else if files.isEmpty {
                        Button("Exportar") { runExport() }
                            .disabled(options.isEmpty)
                    } else {
                        ForEach(files, id: \.self) { url in
                            Label(url.lastPathComponent, systemImage: "doc")
                                .font(.footnote)
                        }
                        ShareLink(items: files) {
                            Label("Compartir / enviar archivos", systemImage: "square.and.arrow.up")
                        }
                    }
                } footer: {
                    if !files.isEmpty {
                        Text("También están en la app Archivos › En mi iPhone › LiDAR Scanner.")
                    }
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Exportar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
            }
        }
    }

    private func runExport() {
        exporting = true
        errorMessage = nil
        scan.export(options: options) { result in
            exporting = false
            switch result {
            case .success(let urls): files = urls
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Sin LiDAR

struct UnsupportedView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "sensor.tag.radiowaves.forward")
                .font(.system(size: 56))
            Text("Este dispositivo no tiene LiDAR")
                .font(.title2.bold())
            Text("Necesitas un iPhone 12 Pro o posterior (modelos Pro) o un iPad Pro con sensor LiDAR.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding(32)
    }
}
