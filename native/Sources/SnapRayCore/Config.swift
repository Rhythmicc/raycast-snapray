import Foundation

public enum SnapRayPaths {
    public static let helperVersion = "1.0.0"
    public static let bundleIdentifier = "com.snapray.helper"

    public static var supportDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("SnapRay", isDirectory: true)
    }

    public static var configFileURL: URL {
        supportDirectory.appendingPathComponent("config.json")
    }

    public static var historyFileURL: URL {
        supportDirectory.appendingPathComponent("history.json")
    }

    public static var statusFileURL: URL {
        supportDirectory.appendingPathComponent("status.json")
    }

    public static var cacheDirectory: URL {
        supportDirectory.appendingPathComponent("cache", isDirectory: true)
    }

    public static var helperAppURL: URL {
        supportDirectory.appendingPathComponent("SnapRayHelper.app", isDirectory: true)
    }

    public static func ensureSupportDirectoriesExist() {
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }
}

public struct AppConfig: Codable, Equatable {
    public var saveDir: String
    public var imageFormat: String
    public var jpegQuality: Double
    public var recordingFps: Int
    public var enableElementSnap: Bool
    public var autoRoundedCorners: Bool
    public var revealInFinderAfterSave: Bool
    public var copyPathAfterRecord: Bool

    public static let `default` = AppConfig(
        saveDir: "~/Pictures/SnapRay",
        imageFormat: "png",
        jpegQuality: 0.92,
        recordingFps: 30,
        enableElementSnap: true,
        autoRoundedCorners: true,
        revealInFinderAfterSave: false,
        copyPathAfterRecord: true
    )

    public init(
        saveDir: String = "~/Pictures/SnapRay",
        imageFormat: String = "png",
        jpegQuality: Double = 0.92,
        recordingFps: Int = 30,
        enableElementSnap: Bool = true,
        autoRoundedCorners: Bool = true,
        revealInFinderAfterSave: Bool = false,
        copyPathAfterRecord: Bool = true
    ) {
        self.saveDir = saveDir
        self.imageFormat = imageFormat
        self.jpegQuality = jpegQuality
        self.recordingFps = recordingFps
        self.enableElementSnap = enableElementSnap
        self.autoRoundedCorners = autoRoundedCorners
        self.revealInFinderAfterSave = revealInFinderAfterSave
        self.copyPathAfterRecord = copyPathAfterRecord
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig.default
        self.saveDir = try container.decodeIfPresent(String.self, forKey: .saveDir) ?? d.saveDir
        self.imageFormat = try container.decodeIfPresent(String.self, forKey: .imageFormat) ?? d.imageFormat
        self.jpegQuality = try container.decodeIfPresent(Double.self, forKey: .jpegQuality) ?? d.jpegQuality
        self.recordingFps = try container.decodeIfPresent(Int.self, forKey: .recordingFps) ?? d.recordingFps
        self.enableElementSnap = try container.decodeIfPresent(Bool.self, forKey: .enableElementSnap) ?? d.enableElementSnap
        self.autoRoundedCorners = try container.decodeIfPresent(Bool.self, forKey: .autoRoundedCorners) ?? d.autoRoundedCorners
        self.revealInFinderAfterSave = try container.decodeIfPresent(Bool.self, forKey: .revealInFinderAfterSave) ?? d.revealInFinderAfterSave
        self.copyPathAfterRecord = try container.decodeIfPresent(Bool.self, forKey: .copyPathAfterRecord) ?? d.copyPathAfterRecord
    }

    public var expandedSaveURL: URL {
        let trimmed = saveDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = trimmed.isEmpty ? AppConfig.default.saveDir : trimmed
        let expanded = (effective as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    public var normalizedImageFormat: String {
        let lower = imageFormat.lowercased()
        return (lower == "jpg" || lower == "jpeg") ? "jpeg" : "png"
    }

    public var fileExtension: String {
        normalizedImageFormat == "jpeg" ? "jpg" : "png"
    }

    public var clampedRecordingFps: Int {
        recordingFps >= 60 ? 60 : 30
    }

    public static func load(from url: URL = SnapRayPaths.configFileURL) -> AppConfig {
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return .default
        }
        return config
    }

    public func save(to url: URL = SnapRayPaths.configFileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }
}

public struct HelperStatus: Codable, Equatable {
    public var screenRecording: Bool
    public var accessibility: Bool
    public var appPath: String
    public var version: String
    public var updatedAt: String

    public init(
        screenRecording: Bool,
        accessibility: Bool,
        appPath: String = SnapRayPaths.helperAppURL.path,
        version: String = SnapRayPaths.helperVersion,
        updatedAt: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.screenRecording = screenRecording
        self.accessibility = accessibility
        self.appPath = appPath
        self.version = version
        self.updatedAt = updatedAt
    }

    public func save(to url: URL = SnapRayPaths.statusFileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }
}
