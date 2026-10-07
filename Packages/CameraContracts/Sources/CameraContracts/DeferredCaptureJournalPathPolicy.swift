import Foundation

// RFC0051006: Preserve stage keys and relocate only the same durable take.
public enum DeferredCaptureJournalPathPolicy {
    public static func stageComponent(_ value: String) -> String {
        let result = String(value.map { character in
            character.isLetter || character.isNumber || character == "-" || character == "_"
                ? character
                : "-"
        })
        return result.isEmpty ? "stage" : result
    }

    public static func rebasedJournalData(_ data: Data, storedDirectory: URL,
                                               actualDirectory: URL) throws -> Data {
        let marker = "/Library/Application Support/ShotGuide/"
        let oldPath = storedDirectory.standardizedFileURL.path
        let newPath = actualDirectory.standardizedFileURL.path
        guard oldPath != newPath,
              let oldMarker = oldPath.range(of: marker), let newMarker = newPath.range(of: marker),
              oldPath[oldMarker.lowerBound...] == newPath[newMarker.lowerBound...] else { return data }
        let oldRoot = String(oldPath[..<oldMarker.lowerBound])
        let newRoot = String(newPath[..<newMarker.lowerBound])
        func path(_ text: String) -> String {
            if text.hasPrefix(oldRoot + "/") { return newRoot + text.dropFirst(oldRoot.count) }
            if let url = URL(string: text), url.isFileURL, url.path.hasPrefix(oldRoot + "/") {
                return URL(fileURLWithPath: newRoot + url.path.dropFirst(oldRoot.count),
                           isDirectory: url.hasDirectoryPath).absoluteString
            }
            return text
        }
        func relocate(_ value: Any) -> Any {
            if let text = value as? String { return path(text) }
            if let array = value as? [Any] { return array.map(relocate) }
            if let object = value as? [String: Any] {
                var result: [String: Any] = [:]
                for (key, value) in object where path(key) == key { result[key] = relocate(value) }
                for (key, value) in object where result[path(key)] == nil { result[path(key)] = relocate(value) }
                return result
            }
            return value
        }
        return try JSONSerialization.data(withJSONObject: relocate(JSONSerialization.jsonObject(with: data)),
                                          options: [.sortedKeys])
    }
}
