import Foundation

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: Float) { appendLE(value.bitPattern) }
    mutating func appendLE(_ value: Double) { appendLE(value.bitPattern) }

    mutating func appendFixedString(_ s: String, length: Int) {
        var bytes = Array(s.utf8.prefix(length))
        bytes += [UInt8](repeating: 0, count: length - bytes.count)
        append(contentsOf: bytes)
    }
}

/// Escritura binaria little-endian con búfer, para archivos grandes.
final class BinaryFileWriter {
    private let handle: FileHandle
    private var buffer = Data()
    private var writeError: Error?
    private static let flushThreshold = 1 << 22

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(Self.flushThreshold + 1024)
    }

    func append<T: FixedWidthInteger>(_ value: T) {
        buffer.appendLE(value)
        flushIfNeeded()
    }

    func append(_ value: Float) { append(value.bitPattern) }
    func append(_ value: Double) { append(value.bitPattern) }

    func appendZeros(_ count: Int) {
        buffer.append(contentsOf: [UInt8](repeating: 0, count: count))
    }

    func appendFixedString(_ s: String, length: Int) {
        buffer.appendFixedString(s, length: length)
    }

    func appendData(_ data: Data) {
        buffer.append(data)
        flushIfNeeded()
    }

    func appendText(_ s: String) {
        buffer.append(contentsOf: Array(s.utf8))
        flushIfNeeded()
    }

    private func flushIfNeeded() {
        if buffer.count >= Self.flushThreshold { flush() }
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

/// Formato rápido de números para archivos de texto (OBJ, XYZ, USDA).
@inline(__always)
func fmt(_ v: Double, _ decimals: Int = 4) -> String {
    String(format: "%.\(decimals)f", v)
}

/// Conversión de color sRGB (8 bits) a lineal (0…1), como exigen glTF y USD.
enum ColorSpace {
    static let srgbToLinear: [Float] = (0..<256).map { i in
        let c = Float(i) / 255
        return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }
}
