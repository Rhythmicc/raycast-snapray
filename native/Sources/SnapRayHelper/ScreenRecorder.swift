import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import SnapRayCore

enum ScreenRecorderError: LocalizedError {
    case permissionDenied
    case displayNotFound
    case writerSetupFailed(String)
    case noFramesCaptured

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未授予「屏幕录制」权限，无法录制视频。"
        case .displayNotFound:
            return "找不到选区所在的显示器。"
        case .writerSetupFailed(let detail):
            return "视频编码器初始化失败：\(detail)"
        case .noFramesCaptured:
            return "录制时间过短，未采集到有效视频帧。"
        }
    }
}

struct RecordingResult {
    let fileURL: URL
    let thumbnailURL: URL?
    let width: Int
    let height: Int
    let durationSeconds: Double
}

final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    private let videoQueue = DispatchQueue(label: "com.snapray.recorder.video", qos: .userInitiated)

    private var stream: SCStream?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var outputURL: URL?
    private var outputWidth: Int = 0
    private var outputHeight: Int = 0
    private var sessionStarted = false
    private var writtenFrameCount = 0
    private var startTimestamp: Date = Date()
    private var isStopping = false

    func startRecording(
        selectionGlobalAppKitRect: CGRect,
        screen: NSScreen,
        fps: Int,
        outputURL: URL
    ) async throws {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            throw ScreenRecorderError.permissionDenied
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let targetDisplayID = ScreenSnapshotService.displayID(for: screen),
              let scDisplay = content.displays.first(where: { $0.displayID == targetDisplayID }) else {
            throw ScreenRecorderError.displayNotFound
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == myPID }
        let filter = SCContentFilter(
            display: scDisplay,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )

        let screenFrames = await MainActor.run { NSScreen.screens.map(\.frame) }
        let primaryHeight = CoordinateSpace.primaryDisplayHeight(screenFrames: screenFrames)
        let sourceRect = CoordinateSpace.appKitRectToDisplayLocalCG(
            rect: selectionGlobalAppKitRect,
            screenFrame: screen.frame,
            primaryHeight: primaryHeight
        )

        let scale = max(1.0, screen.backingScaleFactor)
        let (pixelW, pixelH) = CoordinateSpace.evenPixelDimensions(pointSize: sourceRect.size, scale: scale)
        let safeFPS = fps >= 60 ? 60 : 30

        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw ScreenRecorderError.writerSetupFailed(error.localizedDescription)
        }

        let targetBitrate = max(2_500_000, min(22_000_000, pixelW * pixelH * safeFPS / 8))
        let compressionProps: [String: Any] = [
            AVVideoAverageBitRateKey: targetBitrate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoMaxKeyFrameIntervalKey: safeFPS * 2,
        ]
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: pixelW,
            AVVideoHeightKey: pixelH,
            AVVideoCompressionPropertiesKey: compressionProps,
        ]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            throw ScreenRecorderError.writerSetupFailed("无法添加视频轨道")
        }
        writer.add(input)

        let streamConfig = SCStreamConfiguration()
        streamConfig.sourceRect = sourceRect
        streamConfig.width = pixelW
        streamConfig.height = pixelH
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(safeFPS))
        streamConfig.queueDepth = 5
        streamConfig.showsCursor = true
        streamConfig.capturesAudio = false
        streamConfig.scalesToFit = false

        videoQueue.sync {
            self.assetWriter = writer
            self.videoInput = input
            self.outputURL = outputURL
            self.outputWidth = pixelW
            self.outputHeight = pixelH
            self.sessionStarted = false
            self.writtenFrameCount = 0
            self.isStopping = false
            self.startTimestamp = Date()
        }

        let scStream = SCStream(filter: filter, configuration: streamConfig, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        try await scStream.startCapture()
        self.stream = scStream
    }

    func stopRecording(discard: Bool = false) async throws -> RecordingResult? {
        if let activeStream = stream {
            stream = nil
            try? await activeStream.stopCapture()
        }

        var writerRef: AVAssetWriter?
        var inputRef: AVAssetWriterInput?
        var urlRef: URL?
        var started = false
        var frameCount = 0
        var outW = 0
        var outH = 0
        var duration: Double = 0

        videoQueue.sync {
            self.isStopping = true
            writerRef = self.assetWriter
            inputRef = self.videoInput
            urlRef = self.outputURL
            started = self.sessionStarted
            frameCount = self.writtenFrameCount
            outW = self.outputWidth
            outH = self.outputHeight
            duration = max(0.1, Date().timeIntervalSince(self.startTimestamp))
            self.assetWriter = nil
            self.videoInput = nil
            self.outputURL = nil
            self.sessionStarted = false
        }

        guard let writer = writerRef, let fileURL = urlRef else {
            return nil
        }

        if discard {
            if writer.status == .writing {
                writer.cancelWriting()
            }
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }

        guard started, frameCount > 0, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: fileURL)
            throw ScreenRecorderError.noFramesCaptured
        }

        inputRef?.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }

        if writer.status != .completed {
            let msg = writer.error?.localizedDescription ?? "未知编码错误"
            try? FileManager.default.removeItem(at: fileURL)
            throw ScreenRecorderError.writerSetupFailed(msg)
        }

        let thumbURL = generateThumbnail(for: fileURL)
        return RecordingResult(
            fileURL: fileURL,
            thumbnailURL: thumbURL,
            width: outW,
            height: outH,
            durationSeconds: duration
        )
    }

    // MARK: - SCStreamOutput (Runs strictly on `videoQueue`)

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, !isStopping else { return }
        guard CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer),
              CMSampleBufferGetImageBuffer(sampleBuffer) != nil else {
            return
        }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        guard let writer = assetWriter, let input = videoInput else { return }

        if !sessionStarted {
            guard writer.startWriting() else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            writer.startSession(atSourceTime: pts)
            sessionStarted = true
        }

        guard writer.status == .writing, input.isReadyForMoreMediaData else { return }
        if input.append(sampleBuffer) {
            writtenFrameCount += 1
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        fputs("SCStream stopped with error: \(error.localizedDescription)\n", stderr)
    }

    private func generateThumbnail(for videoURL: URL) -> URL? {
        SnapRayPaths.ensureSupportDirectoriesExist()
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)

        guard let cgImg = try? generator.copyCGImage(at: .zero, actualTime: nil) else {
            return nil
        }
        let rep = NSBitmapImageRep(cgImage: cgImg)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else {
            return nil
        }

        let thumbURL = SnapRayPaths.cacheDirectory.appendingPathComponent("\(UUID().uuidString)_thumb.jpg")
        do {
            try data.write(to: thumbURL, options: .atomic)
            return thumbURL
        } catch {
            return nil
        }
    }
}
