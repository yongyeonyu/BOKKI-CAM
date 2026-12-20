import Foundation

/// On-disk interchange v1. Unix seconds, no media, paths, GPS or routing preferences.
struct CreatorAsset: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case photo, video }
    enum Role: String, Codable, Sendable { case primary, original, processed }
    var localIdentifier: String
    var kind: Kind
    var capturedAt: Double
    var duration: Double
    var role: Role
    var id: String { localIdentifier }
    var group: String {
        guard let ms = Int64(exactly: (capturedAt * 1000).rounded()) else { return "invalid:" + id }
        return "\(kind.rawValue):\(ms)"
    }
}

struct CreatorManifest: Codable, Equatable, Identifiable, Sendable {
    let version: Int
    let id: UUID
    var name: String
    var updatedAt: Double
    var assets: [CreatorAsset]
    var filename: String { id.uuidString + ".bokkicreator" }

    init(name: String, now: Date) {
        version = 1
        id = UUID()
        self.name = name
        updatedAt = now.timeIntervalSince1970
        assets = []
    }

    mutating func add(_ items: [CreatorAsset], now: Date) {
        var seen = Set(assets.map(\.id))
        insertFresh(items.filter { seen.insert($0.id).inserted }, now: now)
    }

    /// CreatorLibrary has already checked these IDs across projects and pending questions.
    fileprivate mutating func insertFresh(_ fresh: [CreatorAsset], now: Date) {
        guard !fresh.isEmpty else { return }
        for item in fresh {
            if let last = assets.last, last.capturedAt > item.capturedAt {
                var low = 0, high = assets.count
                while low < high {
                    let middle = (low + high) / 2
                    if assets[middle].capturedAt <= item.capturedAt { low = middle + 1 }
                    else { high = middle }
                }
                assets.insert(item, at: low)
            } else {
                assets.append(item)
            }
        }
        updatedAt = max(now.timeIntervalSince1970, updatedAt.nextUp)
    }
}

/// A calendar interval is fixed when selected, including across timezone changes and DST.
struct CreatorPeriod: Codable, Equatable, Sendable {
    let start: Date
    let end: Date
    init?(first: Date, last: Date, calendar: Calendar = .current) {
        start = calendar.startOfDay(for: first)
        guard let until = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)),
              until > start else { return nil }
        end = until
    }
    func contains(_ date: Date) -> Bool { start <= date && date < end }
}

struct CreatorLibrary: Codable, Sendable {
    enum Mode: String, Codable, CaseIterable, Sendable {
        case off = "Off", ask = "Always Ask", selected = "Selected Project", dates = "Date Range"
    }
    struct Rule: Codable, Sendable {
        let since: Date
        let mode: Mode
        let project: UUID?
        let period: CreatorPeriod?
    }
    private(set) var projects: [CreatorManifest] = []
    private(set) var rules: [Rule] = []
    private(set) var pending: [[CreatorAsset]] = []
    private var skipped: Set<String> = []
    // Derived only from local state. Never write lookup tables into either JSON file.
    private enum CodingKeys: String, CodingKey { case projects, rules, pending, skipped }
    private var indexed = false
    private var knownIDs: Set<String> = []
    private var projectByGroup: [String: UUID] = [:]

    private mutating func prepareIndex() {
        guard !indexed else { return }
        for project in projects {
            for item in project.assets {
                knownIDs.insert(item.id)
                projectByGroup[item.group] = project.id
            }
        }
        for batch in pending { knownIDs.formUnion(batch.map(\.id)) }
        indexed = true
    }

    var mode: Mode { rules.last?.mode ?? .off }
    var selected: UUID? { rules.last?.project }
    var period: CreatorPeriod? { rules.last?.period }

    @discardableResult mutating func create(_ name: String, now: Date = Date()) -> UUID? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let manifest = CreatorManifest(name: String(title.prefix(100)), now: now)
        projects.insert(manifest, at: 0)
        return manifest.id
    }

    mutating func rename(_ id: UUID, to name: String, now: Date = Date()) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].name = String(title.prefix(100))
        projects[i].updatedAt = max(now.timeIntervalSince1970, projects[i].updatedAt.nextUp)
    }

    mutating func configure(_ mode: Mode, project: UUID? = nil, period: CreatorPeriod? = nil, now: Date = Date()) {
        if mode == .selected || mode == .dates {
            guard projects.contains(where: { $0.id == project }), mode != .dates || period != nil else { return }
        }
        rules.append(Rule(since: now, mode: mode, project: project, period: mode == .dates ? period : nil))
    }

    /// PhotoKit can finish the original and the rendered file in different transactions.
    @discardableResult mutating func receive(_ item: CreatorAsset, now: Date = Date()) -> Bool {
        guard !item.id.isEmpty, item.id.utf8.count <= 512, !item.id.contains(":"),
              !item.id.hasPrefix("bokki-"), item.id.rangeOfCharacter(from: .controlCharacters) == nil,
              !item.id.contains(where: { $0.isWhitespace }),
              item.capturedAt.isFinite, item.capturedAt > 0, item.capturedAt < 253_402_300_800,
              item.duration.isFinite, (0..<864_000).contains(item.duration), !skipped.contains(item.group) else { return false }
        prepareIndex()
        guard !knownIDs.contains(item.id) else { return false }
        let key = item.group
        if let owner = projectByGroup[key], let i = projects.firstIndex(where: { $0.id == owner }) {
            projects[i].insertFresh([item], now: now)
            knownIDs.insert(item.id)
            return true
        }
        if let i = pending.firstIndex(where: { $0.first?.group == key }) {
            pending[i].append(item)
            knownIDs.insert(item.id)
            return true
        }
        let date = Date(timeIntervalSince1970: item.capturedAt)
        guard let rule = rules.last(where: { $0.since <= date }) else { return false }
        switch rule.mode {
        case .off: return false
        case .ask: pending.append([item])
        case .selected, .dates:
            guard rule.mode != .dates || rule.period?.contains(date) == true,
                  let i = projects.firstIndex(where: { $0.id == rule.project }) else { return false }
            projects[i].insertFresh([item], now: now)
            projectByGroup[key] = projects[i].id
        }
        knownIDs.insert(item.id)
        return true
    }

    mutating func answer(_ project: UUID?, now: Date = Date()) {
        guard let batch = pending.first, let group = batch.first?.group else { return }
        if let project {
            guard let i = projects.firstIndex(where: { $0.id == project }) else { return }
            if indexed {
                projects[i].insertFresh(batch, now: now)
                projectByGroup[group] = project
            } else {
                projects[i].add(batch, now: now)
            }
        } else { skipped.insert(group) }
        pending.removeFirst()
    }

    mutating func removeCapture(_ group: String, from project: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == project }) else { return }
        skipped.insert(group)
        projectByGroup.removeValue(forKey: group)
        projects[i].assets.removeAll { $0.group == group }
        projects[i].updatedAt = max(Date().timeIntervalSince1970, projects[i].updatedAt.nextUp)
    }
}
