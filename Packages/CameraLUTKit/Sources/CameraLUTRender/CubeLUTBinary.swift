import CameraLUTCore
import Foundation

/// PERF1117: the bundled looks ship as `.cubebin` (made by `Scripts/build_cubebin.py` from the text cubes in
/// `ShotGuide/LUTSources`). Half the size of the text, and no number parsing at launch.
///
/// Layout, little endian: `"BKCB"`, version `UInt32` (1), size `UInt32`, title byte count `UInt32`, the title
/// (UTF-8), then size³ × (red, green, blue) as `Float32`. Domain is always 0…1. The renderer turns every value
/// into `Float` anyway (`prepare`), so storing `Float` changes no rendered byte.
enum CubeLUTBinary {
    static let fileExtension = "cubebin"
    private static let magic: [UInt8] = Array("BKCB".utf8)
    private static let headerBytes = 16

    enum DecodeError: Error { case notACubeBinary, unsupportedVersion, wrongLength }

    static func decode(_ data: Data, identifier: String, name: String, source: LUTSource) throws -> CubeLUT {
        guard data.count >= headerBytes, data.prefix(4).elementsEqual(magic) else { throw DecodeError.notACubeBinary }
        func word(_ offset: Int) -> Int {
            Int(data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) })
        }
        guard word(4) == 1 else { throw DecodeError.unsupportedVersion }
        let size = word(8), titleBytes = word(12)
        guard size >= 2, size <= CubeLUTParser.maximum3DSize else { throw CubeLUTError.invalidSize }
        let count = size * size * size
        let dataStart = headerBytes + titleBytes
        guard titleBytes >= 0, data.count == dataStart + count * 12 else { throw DecodeError.wrongLength }
        let title = titleBytes == 0 ? nil : String(decoding: data.subdata(in: headerBytes..<dataStart), as: UTF8.self)
        var values: [LUTRGB] = []
        values.reserveCapacity(count)
        try data.withUnsafeBytes { raw in
            for index in 0..<count {
                let base = dataStart + index * 12
                func component(_ shift: Int) -> Double {
                    Double(Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: base + shift, as: UInt32.self))))
                }
                values.append(try LUTRGB(red: component(0), green: component(4), blue: component(8)))
            }
        }
        let descriptor = LUTDescriptor(identifier: identifier, name: name, source: source, dimension: .threeD, size: size)
        return try CubeLUT(descriptor: descriptor, title: title,
                           domainMinimum: try LUTRGB(red: 0, green: 0, blue: 0),
                           domainMaximum: try LUTRGB(red: 1, green: 1, blue: 1), values: values)
    }

    /// For tests: the same layout, written from a parsed cube.
    static func encode(_ cube: CubeLUT) -> Data {
        var data = Data(magic)
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let title = Data((cube.title ?? "").utf8)
        append(1); append(UInt32(cube.descriptor.size)); append(UInt32(title.count))
        data.append(title)
        for value in cube.values {
            for component in [value.red, value.green, value.blue] { append(Float(component).bitPattern) }
        }
        return data
    }
}
