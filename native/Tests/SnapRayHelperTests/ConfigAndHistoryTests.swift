import Foundation
import SnapRayCore
import XCTest

final class ConfigAndHistoryTests: XCTestCase {
    func testConfigSaveLoadAndPartialFallback() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let configURL = tmpDir.appendingPathComponent("config.json")

        // Missing file returns defaults
        XCTAssertEqual(AppConfig.load(from: configURL), .default)

        // Save and reload full config
        let custom = AppConfig(
            saveDir: "~/Desktop/Captures",
            imageFormat: "jpeg",
            jpegQuality: 0.85,
            recordingFps: 60,
            enableElementSnap: false,
            revealInFinderAfterSave: true,
            copyPathAfterRecord: false
        )
        try custom.save(to: configURL)
        let loaded = AppConfig.load(from: configURL)
        XCTAssertEqual(loaded, custom)
        XCTAssertEqual(loaded.fileExtension, "jpg")
        XCTAssertEqual(loaded.clampedRecordingFps, 60)

        // Partial JSON fills missing keys from default
        try #"{"recordingFps": 60}"#.data(using: .utf8)!.write(to: configURL)
        let partial = AppConfig.load(from: configURL)
        XCTAssertEqual(partial.recordingFps, 60)
        XCTAssertEqual(partial.imageFormat, "png")
        XCTAssertTrue(partial.enableElementSnap)
    }

    func testHistoryStoreAppendCapAndRemove() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = HistoryStore(fileURL: tmpDir.appendingPathComponent("history.json"), maxItems: 3)
        XCTAssertTrue(store.load().isEmpty)

        for i in 1...5 {
            store.append(HistoryItem(id: "id-\(i)", type: "image", action: "save", filePath: "/tmp/\(i).png", width: 100, height: 80))
        }

        let items = store.load()
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.map(\.id), ["id-5", "id-4", "id-3"])

        store.remove(id: "id-4")
        XCTAssertEqual(store.load().map(\.id), ["id-5", "id-3"])

        store.clear()
        XCTAssertTrue(store.load().isEmpty)
    }
}
