import Foundation

public struct HistoryItem: Codable, Identifiable, Equatable {
    public let id: String
    public let type: String // "image" | "video"
    public let action: String // "copy" | "save" | "record"
    public let filePath: String
    public let thumbnailPath: String?
    public let width: Int
    public let height: Int
    public let durationSeconds: Double?
    public let createdAt: String

    public init(
        id: String = UUID().uuidString,
        type: String,
        action: String,
        filePath: String,
        thumbnailPath: String? = nil,
        width: Int,
        height: Int,
        durationSeconds: Double? = nil,
        createdAt: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.id = id
        self.type = type
        self.action = action
        self.filePath = filePath
        self.thumbnailPath = thumbnailPath
        self.width = width
        self.height = height
        self.durationSeconds = durationSeconds
        self.createdAt = createdAt
    }
}

public final class HistoryStore {
    public let fileURL: URL
    public let maxItems: Int
    private let lock = NSLock()

    public init(fileURL: URL = SnapRayPaths.historyFileURL, maxItems: Int = 200) {
        self.fileURL = fileURL
        self.maxItems = maxItems
    }

    public func load() -> [HistoryItem] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([HistoryItem].self, from: data) else {
            return []
        }
        return items
    }

    public func append(_ item: HistoryItem) {
        lock.lock()
        defer { lock.unlock() }
        var items = _loadUnlocked()
        items.insert(item, at: 0)
        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        _saveUnlocked(items)
    }

    public func remove(id: String) {
        lock.lock()
        defer { lock.unlock() }
        let items = _loadUnlocked().filter { $0.id != id }
        _saveUnlocked(items)
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        _saveUnlocked([])
    }

    private func _loadUnlocked() -> [HistoryItem] {
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([HistoryItem].self, from: data) else {
            return []
        }
        return items
    }

    private func _saveUnlocked(_ items: [HistoryItem]) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
