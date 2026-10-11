import Foundation

// PERF1011A1: export only this process without reading a 32 MB diagnostic log
// into a String and an array of parsed lines. Segments end on JSON boundaries.
public enum CameraSessionLogExporter {
    public enum ExportError: Error { case invalidLimit, oversizedRecord, sourceIsDestination }

    @discardableResult
    public static func export(source: URL, directory: URL, sessionID: String,
                              maximumSegmentBytes: Int = 4 * 1_024 * 1_024) throws -> [String] {
        guard maximumSegmentBytes > 0 else { throw ExportError.invalidLimit }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var names = [String]()
        var output: FileHandle?
        defer { try? output?.close() }
        var writtenBytes = 0
        var outputBuffer = Data()
        let marker = Data(sessionID.utf8)

        func flush() throws {
            guard !outputBuffer.isEmpty else { return }
            try output?.write(contentsOf: outputBuffer)
            outputBuffer.removeAll(keepingCapacity: true)
        }

        func nextSegment() throws {
            try flush()
            try output?.close()
            let name = names.isEmpty ? "diagnostics.jsonl" : "diagnostics-\(names.count).jsonl"
            let url = directory.appendingPathComponent(name)
            guard url.standardizedFileURL != source.standardizedFileURL else { throw ExportError.sourceIsDestination }
            try Data().write(to: url, options: .atomic)
            output = try FileHandle(forWritingTo: url)
            names.append(name)
            writtenBytes = 0
        }

        func append(_ line: Data.SubSequence) throws {
            guard line.range(of: marker) != nil else { return }
            func belongsToSession() -> Bool {
                guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return false }
                return row["sessionID"] as? String == sessionID
            }
            #if canImport(ObjectiveC)
            let matches = autoreleasepool { belongsToSession() }
            #else
            let matches = belongsToSession()
            #endif
            guard matches else { return }
            guard line.count < maximumSegmentBytes else { throw ExportError.oversizedRecord }
            if writtenBytes > maximumSegmentBytes - line.count - 1 { try nextSegment() }
            outputBuffer.append(line)
            outputBuffer.append(0x0A)
            writtenBytes += line.count + 1
            if outputBuffer.count >= 64 * 1_024 { try flush() }
        }

        try nextSegment()
        var pending = Data()
        while let chunk = try input.read(upToCount: 64 * 1_024), !chunk.isEmpty {
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: 0x0A) {
                try append(pending[start..<newline])
                start = pending.index(after: newline)
            }
            pending = Data(pending[start...])
            // A malformed log must not grow the carry buffer without bound.
            guard pending.count <= 1_024 * 1_024 else { throw ExportError.oversizedRecord }
        }
        if !pending.isEmpty { try append(pending[...]) }
        try flush()
        try output?.close()
        output = nil
        let manifest = try JSONSerialization.data(withJSONObject: [
            "session_id": sessionID, "segments": names, "maximum_segment_bytes": maximumSegmentBytes
        ], options: [.sortedKeys])
        try manifest.write(to: directory.appendingPathComponent("diagnostics-manifest.json"), options: .atomic)
        return names
    }
}
