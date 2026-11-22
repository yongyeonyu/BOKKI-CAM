import CoreGraphics
import Foundation

/// BAYERZERO1121: the sensor values of a Bayer RAW, one 16-bit number per photosite, untouched by
/// any image processor.
public struct BayerRawImage: Sendable {
    public let metadata: BayerRawMetadata
    /// `metadata.width * metadata.height` values, row-major from the top-left.
    public let samples: [UInt16]

    /// nil when the sample count does not match the size.
    public init?(metadata: BayerRawMetadata, samples: [UInt16]) {
        guard metadata.width > 0, metadata.height > 0,
              samples.count == metadata.width * metadata.height else { return nil }
        self.metadata = metadata
        self.samples = samples
    }

    /// Reads the mosaic out of a DNG: uncompressed 8/16-bit data or lossless JPEG (what iPhone
    /// Bayer RAW uses), in strips or tiles. nil for anything else, so the caller can fall back.
    public init?(dngData: Data) {
        guard let file = DNGFile(dngData), let metadata = file.metadata,
              let samples = file.mosaic(width: metadata.width, height: metadata.height) else { return nil }
        self.init(metadata: metadata, samples: samples)
    }
}

/// The few parts of TIFF/DNG this engine needs.
struct DNGFile {
    private let data: Data
    private let littleEndian: Bool
    private var mainTags: [Int: Entry] = [:]
    private var rawTags: [Int: Entry] = [:]

    struct Entry {
        let type: Int
        let count: Int
        /// Where the values are in the file.
        let offset: Int
    }

    init?(_ data: Data) {
        guard data.count >= 8 else { return nil }
        let first = data[data.startIndex], second = data[data.startIndex + 1]
        guard first == second, first == 0x49 || first == 0x4D else { return nil }
        self.data = data
        littleEndian = first == 0x49
        guard u16(2) == 42, let firstIFD = u32(4) else { return nil }

        var pending = [firstIFD]
        var visited = Set<Int>()
        var isFirst = true
        while let offset = pending.popLast(), visited.count < 32 {
            guard visited.insert(offset).inserted, let (tags, next) = directory(at: offset) else { continue }
            if isFirst { mainTags = tags; isFirst = false }
            // 262 PhotometricInterpretation: 32803 is a colour filter array.
            if rawTags.isEmpty, let photometric = tags[262], values(photometric).first == 32803 { rawTags = tags }
            if let sub = tags[330] { pending.append(contentsOf: values(sub).map { Int($0) }) }
            if next > 0 { pending.append(next) }
        }
        guard !rawTags.isEmpty else { return nil }
    }

    // MARK: Bytes

    private func byte(_ offset: Int) -> UInt8? {
        offset >= 0 && offset < data.count ? data[data.startIndex + offset] : nil
    }

    private func u16(_ offset: Int) -> Int? {
        guard let a = byte(offset), let b = byte(offset + 1) else { return nil }
        return littleEndian ? Int(a) | Int(b) << 8 : Int(a) << 8 | Int(b)
    }

    private func u32(_ offset: Int) -> Int? {
        guard let a = u16(offset), let b = u16(offset + 2) else { return nil }
        return littleEndian ? a | b << 16 : a << 16 | b
    }

    private static func size(ofType type: Int) -> Int? {
        switch type {
        case 1, 2, 6, 7: 1
        case 3, 8: 2
        case 4, 9, 11: 4
        case 5, 10, 12: 8
        default: nil
        }
    }

    private func directory(at offset: Int) -> (tags: [Int: Entry], next: Int)? {
        guard let count = u16(offset), count > 0, count < 4096 else { return nil }
        var tags: [Int: Entry] = [:]
        for index in 0..<count {
            let base = offset + 2 + index * 12
            guard let tag = u16(base), let type = u16(base + 2), let valueCount = u32(base + 4),
                  let unit = Self.size(ofType: type) else { continue }
            let (bytes, overflow) = unit.multipliedReportingOverflow(by: valueCount)
            guard !overflow else { continue }
            let location = bytes <= 4 ? base + 8 : (u32(base + 8) ?? -1)
            guard location >= 0, location + bytes <= data.count else { continue }
            tags[tag] = Entry(type: type, count: valueCount, offset: location)
        }
        return (tags, u32(offset + 2 + count * 12) ?? 0)
    }

    /// The values of a tag as numbers (rationals divided out).
    private func values(_ entry: Entry, limit: Int = 4096) -> [Double] {
        (0..<min(entry.count, limit)).compactMap { index -> Double? in
            switch entry.type {
            case 1, 7: return byte(entry.offset + index).map(Double.init)
            case 6: return byte(entry.offset + index).map { Double(Int8(bitPattern: $0)) }
            case 3: return u16(entry.offset + index * 2).map(Double.init)
            case 8: return u16(entry.offset + index * 2).map { Double(Int16(truncatingIfNeeded: $0)) }
            case 4: return u32(entry.offset + index * 4).map(Double.init)
            case 9: return u32(entry.offset + index * 4).map { Double(Int32(truncatingIfNeeded: $0)) }
            case 5:
                guard let n = u32(entry.offset + index * 8), let d = u32(entry.offset + index * 8 + 4), d != 0 else { return nil }
                return Double(n) / Double(d)
            case 10:
                guard let n = u32(entry.offset + index * 8), let d = u32(entry.offset + index * 8 + 4) else { return nil }
                let denominator = Int32(truncatingIfNeeded: d)
                return denominator == 0 ? nil : Double(Int32(truncatingIfNeeded: n)) / Double(denominator)
            case 11: return u32(entry.offset + index * 4).map { Double(Float(bitPattern: UInt32(truncatingIfNeeded: $0))) }
            case 12:
                guard let a = u32(entry.offset + index * 8), let b = u32(entry.offset + index * 8 + 4) else { return nil }
                let bits = littleEndian ? UInt64(a) | UInt64(b) << 32 : UInt64(a) << 32 | UInt64(b)
                return Double(bitPattern: bits)
            default: return nil
            }
        }
    }

    private func raw(_ tag: Int) -> [Double] { rawTags[tag].map { values($0) } ?? [] }
    private func any(_ tag: Int) -> [Double] {
        (rawTags[tag] ?? mainTags[tag]).map { values($0) } ?? []
    }

    private func matrix(_ tag: Int) -> [Double]? {
        let found = any(tag)
        return found.count == 9 ? found : nil
    }

    // MARK: Metadata

    var metadata: BayerRawMetadata? {
        guard let width = raw(256).first.map({ Int($0) }), let height = raw(257).first.map({ Int($0) }),
              width > 1, height > 1, width <= 16384, height <= 16384,
              (raw(277).first ?? 1) == 1 else { return nil }
        // 33421 CFARepeatPatternDim must be 2 x 2; 33422 CFAPattern lists the colours.
        let dimension = raw(33421)
        guard dimension.isEmpty || dimension == [2, 2],
              let pattern = BayerCFAPattern(colors: raw(33422).map { Int($0) }) else { return nil }

        // 50713 BlackLevelRepeatDim, 50714 BlackLevel, 50717 WhiteLevel.
        let bits = raw(258).first ?? 16
        let black = raw(50714)
        let blackDimension = raw(50713)
        let levels: [Double] = (blackDimension == [2, 2] && black.count >= 4) ? Array(black[0..<4]) : [black.first ?? 0]
        let white = raw(50717).first ?? (pow(2, min(bits, 16)) - 1)

        // 50719 DefaultCropOrigin, 50720 DefaultCropSize.
        var crop: CGRect?
        let origin = raw(50719), size = raw(50720)
        if origin.count == 2, size.count == 2, size[0] >= 2, size[1] >= 2,
           origin[0] >= 0, origin[1] >= 0, origin[0] + size[0] <= Double(width), origin[1] + size[1] <= Double(height) {
            crop = CGRect(x: origin[0], y: origin[1], width: size[0], height: size[1])
        }
        return BayerRawMetadata(
            width: width,
            height: height,
            cfaPattern: pattern,
            blackLevel: levels,
            whiteLevel: white,
            asShotNeutral: any(50728),
            colorMatrix1: matrix(50721),
            colorMatrix2: matrix(50722),
            forwardMatrix1: matrix(50964),
            forwardMatrix2: matrix(50965),
            calibrationIlluminant1: any(50778).first.map { Int($0) },
            calibrationIlluminant2: any(50779).first.map { Int($0) },
            orientation: Int((mainTags[274].map { values($0) } ?? raw(274)).first ?? 1),
            defaultCrop: crop
        )
    }

    // MARK: Mosaic

    func mosaic(width: Int, height: Int) -> [UInt16]? {
        let compression = Int(raw(259).first ?? 1)
        let bits = Int(raw(258).first ?? 16)
        guard compression == 1 || compression == 7 else { return nil }
        guard compression == 7 || bits == 16 || bits == 8 else { return nil }

        // Tiles (322-325) or strips (273, 278, 279).
        let blockWidth: Int, blockHeight: Int
        let offsets: [Double], counts: [Double]
        if let tileWidth = raw(322).first, let tileHeight = raw(323).first, let offsetsEntry = rawTags[324],
           let countsEntry = rawTags[325] {
            blockWidth = Int(tileWidth)
            blockHeight = Int(tileHeight)
            offsets = values(offsetsEntry, limit: 65536)
            counts = values(countsEntry, limit: 65536)
        } else if let offsetsEntry = rawTags[273], let countsEntry = rawTags[279] {
            blockWidth = width
            blockHeight = Int(raw(278).first ?? Double(height))
            offsets = values(offsetsEntry, limit: 65536)
            counts = values(countsEntry, limit: 65536)
        } else {
            return nil
        }
        guard blockWidth > 0, blockHeight > 0, blockWidth <= 16384, !offsets.isEmpty, offsets.count == counts.count else {
            return nil
        }
        let across = (width + blockWidth - 1) / blockWidth
        let down = (height + min(blockHeight, height) - 1) / min(blockHeight, height)
        guard offsets.count >= across * down else { return nil }

        var output = [UInt16](repeating: 0, count: width * height)
        let littleEndian = littleEndian
        let ok: Bool = data.withUnsafeBytes { (file: UnsafeRawBufferPointer) -> Bool in
            for index in 0..<(across * down) {
                let offset = Int(offsets[index]), length = Int(counts[index])
                guard offset >= 0, length > 0, offset + length <= file.count else { return false }
                let block = UnsafeRawBufferPointer(rebasing: file[offset..<(offset + length)])
                let originX = (index % across) * blockWidth, originY = (index / across) * blockHeight
                let columns = min(blockWidth, width - originX), rows = min(blockHeight, height - originY)
                guard columns > 0, rows > 0 else { continue }

                if compression == 7 {
                    guard let decoded = LosslessJPEG.decode(block), decoded.rowWidth > 0 else { return false }
                    // A tile is usually stored as half-width pixels of two components; the values
                    // are the tile's samples in order either way.
                    let rowWidth = decoded.samples.count == blockWidth * blockHeight ? blockWidth : decoded.rowWidth
                    guard rowWidth >= columns, decoded.samples.count >= rowWidth * rows else { return false }
                    for row in 0..<rows {
                        let source = row * rowWidth, destination = (originY + row) * width + originX
                        for column in 0..<columns { output[destination + column] = decoded.samples[source + column] }
                    }
                } else {
                    let bytesPerSample = bits / 8
                    guard length >= blockWidth * rows * bytesPerSample else { return false }
                    for row in 0..<rows {
                        let source = row * blockWidth * bytesPerSample, destination = (originY + row) * width + originX
                        for column in 0..<columns {
                            let at = source + column * bytesPerSample
                            if bytesPerSample == 1 {
                                output[destination + column] = UInt16(block[at])
                            } else {
                                let a = UInt16(block[at]), b = UInt16(block[at + 1])
                                output[destination + column] = littleEndian ? a | b << 8 : a << 8 | b
                            }
                        }
                    }
                }
            }
            return true
        }
        return ok ? output : nil
    }
}

/// Lossless JPEG (ITU-T T.81 process 14, marker SOF3), the compression of DNG mosaic data.
enum LosslessJPEG {
    struct Decoded {
        /// Samples per row of the stream: frame width times component count.
        let rowWidth: Int
        let samples: [UInt16]
    }

    /// A 16-bit lookup: the top byte is the code length, the low byte the symbol; 0 is no code.
    private static func table(counts: [Int], symbols: [UInt8]) -> [UInt16]? {
        var lookup = [UInt16](repeating: 0, count: 65536)
        var code = 0, next = 0
        for length in 1...16 {
            for _ in 0..<counts[length - 1] {
                guard next < symbols.count, code < (1 << length) else { return nil }
                let entry = UInt16(length) << 8 | UInt16(symbols[next])
                let first = code << (16 - length), last = (code + 1) << (16 - length)
                for slot in first..<last { lookup[slot] = entry }
                code += 1
                next += 1
            }
            code <<= 1
        }
        return lookup
    }

    static func decode(_ bytes: UnsafeRawBufferPointer) -> Decoded? {
        let count = bytes.count
        guard count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        func u16(_ at: Int) -> Int? { at + 1 < count ? Int(bytes[at]) << 8 | Int(bytes[at + 1]) : nil }

        var tables: [Int: [UInt16]] = [:]
        var precision = 0, frameHeight = 0, frameWidth = 0
        var componentIDs: [Int] = []
        var componentTables: [Int] = []
        var predictor = 1, pointTransform = 0
        var position = 2
        var scanStart = -1

        while position + 4 <= count {
            guard bytes[position] == 0xFF else { return nil }
            let marker = bytes[position + 1]
            if marker == 0xFF { position += 1; continue }
            guard let length = u16(position + 2), length >= 2, position + 2 + length <= count else { return nil }
            let body = position + 4, end = position + 2 + length
            switch marker {
            case 0xC4: // Huffman tables
                var at = body
                while at + 17 <= end {
                    let identifier = Int(bytes[at] & 0x0F)
                    let counts = (0..<16).map { Int(bytes[at + 1 + $0]) }
                    let total = counts.reduce(0, +)
                    guard at + 17 + total <= end else { return nil }
                    let symbols = (0..<total).map { bytes[at + 17 + $0] }
                    guard let lookup = table(counts: counts, symbols: symbols) else { return nil }
                    tables[identifier] = lookup
                    at += 17 + total
                }
            case 0xC3: // lossless frame
                guard body + 6 <= end, let height = u16(body + 1), let width = u16(body + 3) else { return nil }
                precision = Int(bytes[body])
                frameHeight = height
                frameWidth = width
                let components = Int(bytes[body + 5])
                guard components >= 1, components <= 4, body + 6 + components * 3 <= end else { return nil }
                componentIDs = (0..<components).map { Int(bytes[body + 6 + $0 * 3]) }
            case 0xDA: // scan
                let components = Int(bytes[body])
                guard components == componentIDs.count, body + 1 + components * 2 + 3 <= end else { return nil }
                componentTables = (0..<components).map { Int(bytes[body + 2 + $0 * 2] >> 4) }
                predictor = Int(bytes[body + 1 + components * 2])
                pointTransform = Int(bytes[body + 3 + components * 2] & 0x0F)
                scanStart = end
            case 0xC0, 0xC1, 0xC2, 0xDD: // not lossless, or restart intervals: not handled
                return nil
            default:
                break
            }
            position = end
            if scanStart >= 0 { break }
        }

        let components = componentIDs.count
        guard scanStart >= 0, components > 0, frameWidth > 0, frameHeight > 0,
              (2...16).contains(precision), (1...7).contains(predictor), pointTransform < precision else { return nil }
        let lookups = componentTables.compactMap { tables[$0] }
        guard lookups.count == components else { return nil }
        let rowWidth = frameWidth * components
        let total = rowWidth * frameHeight
        guard total > 0, total <= 16384 * 16384 else { return nil }

        var output = [UInt16](repeating: 0, count: total)
        var buffer: UInt64 = 0
        var bits = 0
        var cursor = scanStart
        var failed = false

        // One table after another, so a component's code is at `component * 65536 + bits`.
        let joined = lookups.flatMap { $0 }
        output.withUnsafeMutableBufferPointer { out in
            joined.withUnsafeBufferPointer { codes in
                let start = 1 << (precision - pointTransform - 1)
                var index = 0
                for row in 0..<frameHeight {
                    for column in 0..<frameWidth {
                        for component in 0..<components {
                            // Refill to at least 49 bits; a marker or the end of data reads as zeros.
                            while bits <= 48 {
                                var value: UInt64 = 0
                                if cursor < count {
                                    let next = bytes[cursor]
                                    if next == 0xFF {
                                        if cursor + 1 < count, bytes[cursor + 1] == 0 { value = 0xFF; cursor += 2 }
                                    } else {
                                        value = UInt64(next)
                                        cursor += 1
                                    }
                                }
                                buffer = buffer << 8 | value
                                bits += 8
                            }
                            let entry = codes[component << 16 | Int((buffer >> UInt64(bits - 16)) & 0xFFFF)]
                            let length = Int(entry >> 8)
                            if length == 0 { failed = true; return }
                            bits -= length
                            let category = Int(entry & 0xFF)
                            var difference = 0
                            if category == 16 {
                                difference = 32768
                            } else if category > 0 {
                                if category > 16 { failed = true; return }
                                let raw = Int((buffer >> UInt64(bits - category)) & UInt64((1 << category) - 1))
                                bits -= category
                                difference = raw < (1 << (category - 1)) ? raw - (1 << category) + 1 : raw
                            }

                            let prediction: Int
                            if row == 0 {
                                prediction = column == 0 ? start : Int(out[index - components])
                            } else if column == 0 {
                                prediction = Int(out[index - rowWidth])
                            } else {
                                let left = Int(out[index - components])
                                let above = Int(out[index - rowWidth])
                                let corner = Int(out[index - rowWidth - components])
                                switch predictor {
                                case 1: prediction = left
                                case 2: prediction = above
                                case 3: prediction = corner
                                case 4: prediction = left + above - corner
                                case 5: prediction = left + ((above - corner) >> 1)
                                case 6: prediction = above + ((left - corner) >> 1)
                                default: prediction = (left + above) >> 1
                                }
                            }
                            out[index] = UInt16(truncatingIfNeeded: prediction + difference)
                            index += 1
                        }
                    }
                }
            }
        }
        guard !failed else { return nil }
        if pointTransform > 0 {
            for index in output.indices { output[index] = output[index] << UInt16(pointTransform) }
        }
        return Decoded(rowWidth: rowWidth, samples: output)
    }
}
