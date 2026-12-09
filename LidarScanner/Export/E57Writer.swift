import Foundation
import simd

/// Escritor ASTM E57 (formato estándar de escáneres láser).
///
/// Estructura del archivo:
/// - Páginas físicas de 1024 bytes: 1020 de datos + CRC-32C (big-endian).
/// - Cabecera de 48 bytes, una sección binaria "CompressedVector" con los puntos
///   y, al final, la sección XML que describe el contenido.
/// - Coordenadas cartesianas en float de 32 bits (metros, Z arriba) y color RGB
///   de 8 bits por canal.
enum E57Writer {
    static let pageSize = 1024
    static let pagePayload = 1020
    static let recordsPerPacket = 2048

    @inline(__always)
    static func physical(_ logical: Int) -> Int {
        (logical / pagePayload) * pageSize + logical % pagePayload
    }

    /// Longitud de un paquete de datos con `k` registros (múltiplo de 4).
    static func packetLength(records k: Int) -> Int {
        let raw = 4 + 2 + 6 * 2 + k * (3 * 4 + 3)
        return (raw + 3) & ~3
    }

    static func write(positions: [SIMD3<Float>], colors: [SIMD3<UInt8>],
                      to url: URL, scanName: String) throws {
        let n = positions.count

        // Límites (en el sistema Z arriba)
        var minP = SIMD3<Double>(repeating: .greatestFiniteMagnitude)
        var maxP = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
        for p in positions {
            let q = Axis.zUp(p)
            minP = simd_min(minP, q)
            maxP = simd_max(maxP, q)
        }
        if n == 0 { minP = .zero; maxP = .zero }

        // Disposición lógica
        let headerLength = 48
        let sectionOffset = headerLength
        let sectionHeaderLength = 32
        let fullPackets = n / recordsPerPacket
        let remainder = n % recordsPerPacket
        let sectionLength = sectionHeaderLength
            + fullPackets * packetLength(records: recordsPerPacket)
            + (remainder > 0 ? packetLength(records: remainder) : 0)
        let dataOffset = sectionOffset + sectionHeaderLength
        let xmlOffset = sectionOffset + sectionLength

        let xml = Data(makeXML(count: n, sectionPhysicalOffset: physical(sectionOffset),
                               minP: minP, maxP: maxP, scanName: scanName).utf8)
        let logicalEnd = xmlOffset + xml.count
        let pageCount = (logicalEnd + pagePayload - 1) / pagePayload
        let physicalLength = pageCount * pageSize

        let out = try E57PagedOutput(url: url)

        // Cabecera del archivo
        var header = Data()
        header.appendFixedString("ASTM-E57", length: 8)
        header.appendLE(UInt32(1))                  // versión mayor
        header.appendLE(UInt32(0))                  // versión menor
        header.appendLE(UInt64(physicalLength))
        header.appendLE(UInt64(physical(xmlOffset)))
        header.appendLE(UInt64(xml.count))
        header.appendLE(UInt64(pageSize))
        try out.write(header)

        // Cabecera de la sección binaria
        var section = Data()
        section.appendLE(UInt8(1))                  // id: sección CompressedVector
        section.append(contentsOf: [UInt8](repeating: 0, count: 7))
        section.appendLE(UInt64(sectionLength))
        section.appendLE(UInt64(physical(dataOffset)))
        section.appendLE(UInt64(0))                 // sin paquete índice
        try out.write(section)

        // Paquetes de datos: 6 bytestreams (X, Y, Z, R, G, B)
        var start = 0
        while start < n {
            let end = min(n, start + recordsPerPacket)
            let k = end - start
            let length = packetLength(records: k)

            var packet = Data()
            packet.reserveCapacity(length)
            packet.appendLE(UInt8(1))               // tipo: datos
            packet.appendLE(UInt8(0))               // flags
            packet.appendLE(UInt16(length - 1))
            packet.appendLE(UInt16(6))              // nº de bytestreams
            for _ in 0..<3 { packet.appendLE(UInt16(k * 4)) }
            for _ in 0..<3 { packet.appendLE(UInt16(k)) }
            for axis in 0..<3 {
                for i in start..<end {
                    packet.appendLE(Float(Axis.zUp(positions[i])[axis]))
                }
            }
            for channel in 0..<3 {
                for i in start..<end { packet.append(colors[i][channel]) }
            }
            while packet.count < length { packet.append(0) }
            try out.write(packet)
            start = end
        }

        try out.write(xml)
        try out.finish()
    }

    private static func guid() -> String { "{\(UUID().uuidString)}" }

    private static func makeXML(count n: Int, sectionPhysicalOffset: Int,
                                minP: SIMD3<Double>, maxP: SIMD3<Double>,
                                scanName: String) -> String {
        let iso = ISO8601DateFormatter().string(from: Date())
        let name = scanName.replacingOccurrences(of: "]]>", with: "")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <e57Root type="Structure" xmlns="http://www.astm.org/COMMIT/E57/2010-e57-v1.0">
        <formatName type="String"><![CDATA[ASTM E57 3D Imaging Data File]]></formatName>
        <guid type="String"><![CDATA[\(guid())]]></guid>
        <versionMajor type="Integer">1</versionMajor>
        <versionMinor type="Integer">0</versionMinor>
        <e57LibraryVersion type="String"><![CDATA[LidarScanner iOS]]></e57LibraryVersion>
        <coordinateMetadata type="String"><![CDATA[]]></coordinateMetadata>
        <data3D type="Vector" allowHeterogeneousChildren="1">
        <vectorChild type="Structure">
        <guid type="String"><![CDATA[\(guid())]]></guid>
        <name type="String"><![CDATA[\(name)]]></name>
        <description type="String"><![CDATA[iPhone LiDAR scan \(iso)]]></description>
        <sensorModel type="String"><![CDATA[Apple LiDAR Scanner]]></sensorModel>
        <cartesianBounds type="Structure">
        <xMinimum type="Float">\(minP.x)</xMinimum>
        <xMaximum type="Float">\(maxP.x)</xMaximum>
        <yMinimum type="Float">\(minP.y)</yMinimum>
        <yMaximum type="Float">\(maxP.y)</yMaximum>
        <zMinimum type="Float">\(minP.z)</zMinimum>
        <zMaximum type="Float">\(maxP.z)</zMaximum>
        </cartesianBounds>
        <colorLimits type="Structure">
        <colorRedMinimum type="Integer">0</colorRedMinimum>
        <colorRedMaximum type="Integer">255</colorRedMaximum>
        <colorGreenMinimum type="Integer">0</colorGreenMinimum>
        <colorGreenMaximum type="Integer">255</colorGreenMaximum>
        <colorBlueMinimum type="Integer">0</colorBlueMinimum>
        <colorBlueMaximum type="Integer">255</colorBlueMaximum>
        </colorLimits>
        <points type="CompressedVector" fileOffset="\(sectionPhysicalOffset)" recordCount="\(n)">
        <prototype type="Structure">
        <cartesianX type="Float" precision="single"/>
        <cartesianY type="Float" precision="single"/>
        <cartesianZ type="Float" precision="single"/>
        <colorRed type="Integer" minimum="0" maximum="255"/>
        <colorGreen type="Integer" minimum="0" maximum="255"/>
        <colorBlue type="Integer" minimum="0" maximum="255"/>
        </prototype>
        <codecs type="Vector" allowHeterogeneousChildren="1"/>
        </points>
        </vectorChild>
        </data3D>
        <images2D type="Vector" allowHeterogeneousChildren="1"/>
        </e57Root>

        """
    }
}

/// Divide el flujo lógico en páginas E57 de 1020 bytes y añade su CRC-32C.
final class E57PagedOutput {
    private let file: BinaryFileWriter
    private var page: [UInt8] = []

    init(url: URL) throws {
        file = try BinaryFileWriter(url: url)
        page.reserveCapacity(E57Writer.pagePayload)
    }

    func write(_ data: Data) throws {
        var index = data.startIndex
        while index < data.endIndex {
            let take = min(E57Writer.pagePayload - page.count, data.endIndex - index)
            page.append(contentsOf: data[index..<(index + take)])
            index += take
            if page.count == E57Writer.pagePayload { emitPage() }
        }
    }

    private func emitPage() {
        let crc = CRC32C.checksum(page)
        var chunk = Data(page)
        chunk.appendBE(crc)
        file.appendData(chunk)
        page.removeAll(keepingCapacity: true)
    }

    func finish() throws {
        if !page.isEmpty {
            page += [UInt8](repeating: 0, count: E57Writer.pagePayload - page.count)
            emitPage()
        }
        try file.close()
    }
}

/// CRC-32C (Castagnoli), el que exige E57.
enum CRC32C {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (c >> 1) ^ 0x82F6_3B78 : c >> 1 }
        return c
    }

    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        table.withUnsafeBufferPointer { t in
            for b in bytes {
                crc = t[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}
