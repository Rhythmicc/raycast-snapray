import AppKit
import CoreGraphics
import Foundation
import SnapRayCore
import SwiftUI

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Non-activating floating toolbar panel that NEVER steals key-window focus from the capture canvas,
/// eliminating dead first clicks when clicking toolbar buttons or switching annotation tools.
final class KeyForwardingPanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true { return }
        super.keyDown(with: event)
    }
}

enum CaptureExporter {
    static func defaultFilename(prefix: String = "SnapRay", ext: String) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        return "\(prefix)_\(fmt.string(from: Date())).\(ext)"
    }

    static func nextSaveURL(config: AppConfig, prefix: String = "SnapRay", extOverride: String? = nil) -> URL {
        let ext = extOverride ?? config.fileExtension
        return config.expandedSaveURL.appendingPathComponent(defaultFilename(prefix: prefix, ext: ext))
    }

    @discardableResult
    static func copyToClipboard(_ cgImage: CGImage, historyStore: HistoryStore) -> URL? {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let pngData = rep.representation(using: .png, properties: [:])
        let tiffData = rep.tiffRepresentation

        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        if let png = pngData {
            item.setData(png, forType: .png)
        }
        if let tiff = tiffData {
            item.setData(tiff, forType: .tiff)
        }
        pb.writeObjects([item])

        // Persist a cache copy so clipboard-only captures are accessible in Raycast History
        SnapRayPaths.ensureSupportDirectoriesExist()
        let cacheURL = SnapRayPaths.cacheDirectory.appendingPathComponent(defaultFilename(prefix: "Copy", ext: "png"))
        if let png = pngData {
            try? png.write(to: cacheURL, options: .atomic)
            historyStore.append(
                HistoryItem(
                    type: "image",
                    action: "copy",
                    filePath: cacheURL.path,
                    thumbnailPath: cacheURL.path,
                    width: cgImage.width,
                    height: cgImage.height
                )
            )
            return cacheURL
        }
        return nil
    }

    @discardableResult
    static func saveImage(_ cgImage: CGImage, to url: URL, config: AppConfig, historyStore: HistoryStore) -> Bool {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let ext = url.pathExtension.lowercased()
        let isJpeg = (ext == "jpg" || ext == "jpeg") || (ext.isEmpty && config.normalizedImageFormat == "jpeg")
        let data: Data?
        if isJpeg {
            data = rep.representation(using: .jpeg, properties: [.compressionFactor: config.jpegQuality])
        } else {
            data = rep.representation(using: .png, properties: [:])
        }
        guard let imageData = data else { return false }

        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try imageData.write(to: url, options: .atomic)
            historyStore.append(
                HistoryItem(
                    type: "image",
                    action: "save",
                    filePath: url.path,
                    thumbnailPath: url.path,
                    width: cgImage.width,
                    height: cgImage.height
                )
            )
            return true
        } catch {
            fputs("Failed to save image: \(error.localizedDescription)\n", stderr)
            return false
        }
    }
}

@MainActor
final class CaptureCoordinator: NSObject, CaptureCanvasDelegate {
    static let shared = CaptureCoordinator()

    private var overlayPanels: [OverlayPanel] = []
    private var canvasViews: [CaptureCanvasView] = []
    private weak var activeCanvas: CaptureCanvasView?
    private var toolbarPanel: KeyForwardingPanel?
    private let toolbarVM = ToolbarViewModel()
    private let historyStore = HistoryStore()
    private let reEditController = ReEditWindowController()

    private var screenRecorder: ScreenRecorder?
    private let recordingHUD = RecordingHUDController()
    private var isCapturingOverlay = false
    private var isRecording = false

    private override init() {
        super.init()
        setupToolbarCallbacks()
    }

    private func setupToolbarCallbacks() {
        toolbarVM.onEnterEdit = { [weak self] in
            Task { @MainActor in self?.enterEditMode() }
        }
        toolbarVM.onStartRecord = { [weak self] in
            Task { @MainActor in self?.startRecordingSelection() }
        }
        toolbarVM.onToggleRoundedCorners = { [weak self] in
            Task { @MainActor in self?.toggleRoundedCorners() }
        }
        toolbarVM.onCopy = { [weak self] in
            Task { @MainActor in self?.copySelection() }
        }
        toolbarVM.onSave = { [weak self] saveAs in
            Task { @MainActor in self?.saveSelection(saveAs: saveAs) }
        }
        toolbarVM.onCancel = { [weak self] in
            Task { @MainActor in self?.cancelCapture() }
        }
        toolbarVM.onUndo = { [weak self] in
            Task { @MainActor in
                self?.activeCanvas?.undo()
                self?.keepCanvasFocused()
            }
        }
        toolbarVM.onRedo = { [weak self] in
            Task { @MainActor in
                self?.activeCanvas?.redo()
                self?.keepCanvasFocused()
            }
        }
        toolbarVM.onDeleteSelected = { [weak self] in
            Task { @MainActor in
                self?.activeCanvas?.deleteSelectedAnnotation()
                self?.keepCanvasFocused()
            }
        }
        toolbarVM.onToolChanged = { [weak self] in
            Task { @MainActor in
                self?.activeCanvas?.commitInlineTextIfNeeded()
                self?.activeCanvas?.needsDisplay = true
                self?.repositionToolbar()
                self?.keepCanvasFocused()
            }
        }
        toolbarVM.onStepRadiusChanged = { [weak self] newRadius in
            Task { @MainActor in
                self?.activeCanvas?.updateSelectedStepRadius(newRadius)
                self?.keepCanvasFocused()
            }
        }

        recordingHUD.onStop = { [weak self] in
            Task { @MainActor in await self?.stopRecording(discard: false) }
        }
        recordingHUD.onCancel = { [weak self] in
            Task { @MainActor in await self?.stopRecording(discard: true) }
        }
    }

    @MainActor
    func startCapture() {
        // If already recording, stop & save cleanly on hotkey re-press!
        if isRecording {
            Task { await stopRecording(discard: false) }
            return
        }
        if isCapturingOverlay {
            cancelCapture()
            return
        }

        let config = AppConfig.load()
        // Snapshot window list BEFORE showing overlays
        let detector = ElementSnapDetector(enableElementSnap: config.enableElementSnap)

        Task {
            do {
                let snapshots = try await ScreenSnapshotService.captureAllDisplays()
                await MainActor.run {
                    self.presentOverlays(
                        snapshots: snapshots,
                        detector: detector,
                        autoRoundedCorners: config.autoRoundedCorners
                    )
                }
            } catch let err as ScreenSnapshotError where err == .permissionDenied {
                await MainActor.run {
                    ScreenSnapshotService.presentPermissionAlert(
                        title: "需要「屏幕录制」权限",
                        message: "SnapRayHelper 需要 macOS 屏幕录制权限才能截取屏幕与录制 MP4。请在系统设置中勾选 SnapRayHelper 后重试。",
                        settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                    )
                }
            } catch {
                await MainActor.run {
                    ToastHUD.shared.show(
                        title: "截屏启动失败",
                        subtitle: error.localizedDescription,
                        icon: "exclamationmark.triangle.fill"
                    )
                }
            }
        }
    }

    @MainActor
    func openForReEdit(path: String) {
        if isCapturingOverlay {
            cancelCapture()
        }
        reEditController.openImage(at: URL(fileURLWithPath: path))
    }

    @MainActor
    private func presentOverlays(
        snapshots: [DisplaySnapshot],
        detector: ElementSnapDetector,
        autoRoundedCorners: Bool
    ) {
        tearDownOverlays()
        isCapturingOverlay = true
        toolbarVM.isAnnotating = false
        toolbarVM.allowRecord = true
        toolbarVM.allowRoundedCorners = true
        toolbarVM.roundedCornersEnabled = false
        toolbarVM.cornerRadius = RoundedCornerMask.defaultMacOSWindowRadius()
        toolbarVM.activeTool = .rectangle
        toolbarVM.canUndo = false
        toolbarVM.canRedo = false
        toolbarVM.hasSelection = false

        let mouseLocation = NSEvent.mouseLocation
        var initialKeyPanel: OverlayPanel?
        var initialCanvas: CaptureCanvasView?

        for snap in snapshots {
            let panel = OverlayPanel(
                contentRect: snap.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .screenSaver
            panel.isOpaque = true
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.acceptsMouseMovedEvents = true
            panel.ignoresMouseEvents = false

            let canvas = CaptureCanvasView(
                snapshot: snap,
                snapDetector: detector,
                toolbarVM: toolbarVM,
                autoRoundedCorners: autoRoundedCorners
            )
            canvas.delegate = self
            panel.contentView = canvas

            panel.orderFrontRegardless()
            overlayPanels.append(panel)
            canvasViews.append(canvas)

            if snap.frame.contains(mouseLocation) {
                initialKeyPanel = panel
                initialCanvas = canvas
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        if let keyPanel = initialKeyPanel ?? overlayPanels.first {
            keyPanel.makeKeyAndOrderFront(nil)
            if let c = initialCanvas ?? canvasViews.first {
                activeCanvas = c
                keyPanel.makeFirstResponder(c)
                c.refreshHoverAtCurrentMouse()
            }
        }
    }

    @MainActor
    private func tearDownOverlays() {
        toolbarPanel?.close()
        toolbarPanel = nil
        for panel in overlayPanels {
            panel.close()
        }
        overlayPanels.removeAll()
        canvasViews.removeAll()
        activeCanvas = nil
        isCapturingOverlay = false
        NSCursor.arrow.set()
    }

    @MainActor
    func cancelCapture() {
        tearDownOverlays()
    }

    // MARK: - CaptureCanvasDelegate

    func canvasDidActivate(_ canvas: CaptureCanvasView) {
        if activeCanvas !== canvas {
            activeCanvas?.resetToHovering()
            activeCanvas = canvas
            canvas.window?.makeKeyAndOrderFront(nil)
            canvas.window?.makeFirstResponder(canvas)
        }
    }

    func canvas(_ canvas: CaptureCanvasView, didUpdateSelection rectInScreenPoints: CGRect?, phase: CapturePhase) {
        activeCanvas = canvas
        if let rect = rectInScreenPoints, (phase == .regionSelected || phase == .annotating) {
            showOrUpdateToolbar(for: canvas, selectionInView: rect)
        } else {
            toolbarPanel?.orderOut(nil)
        }
    }

    func canvasDidRequestQuickCopy(_ canvas: CaptureCanvasView) {
        activeCanvas = canvas
        copySelection()
    }

    func canvasDidRequestCancel(_ canvas: CaptureCanvasView) {
        cancelCapture()
    }

    func canvasDidChangeDocumentState(_ canvas: CaptureCanvasView) {
        toolbarVM.canUndo = canvas.document.canUndo
        toolbarVM.canRedo = canvas.document.canRedo
        toolbarVM.hasSelection = canvas.document.selectedID != nil
        repositionToolbar()
    }

    func canvas(_ canvas: CaptureCanvasView, handleKeyEvent event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if event.keyCode == 53 { // Escape
            cancelCapture()
            return true
        }

        if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty { // Enter / Return
            if canvas.phase == .regionSelected || canvas.phase == .annotating {
                copySelection()
                return true
            }
        }

        if flags == .command && chars == "c" {
            if canvas.phase == .regionSelected || canvas.phase == .annotating {
                copySelection()
                return true
            }
        }

        if flags == .command && chars == "s" {
            if canvas.phase == .regionSelected || canvas.phase == .annotating {
                saveSelection(saveAs: false)
                return true
            }
        }

        if flags == [.command, .shift] && chars == "s" {
            if canvas.phase == .regionSelected || canvas.phase == .annotating {
                saveSelection(saveAs: true)
                return true
            }
        }

        if canvas.phase == .regionSelected && flags.isEmpty {
            if chars == "e" {
                enterEditMode()
                return true
            }
            if chars == "r" {
                startRecordingSelection()
                return true
            }
            if chars == "c" {
                toggleRoundedCorners()
                return true
            }
        }

        if canvas.phase == .annotating {
            if flags == .command && chars == "z" {
                canvas.undo()
                return true
            }
            if flags == [.command, .shift] && chars == "z" {
                canvas.redo()
                return true
            }
            if event.keyCode == 51 || event.keyCode == 117 {
                canvas.deleteSelectedAnnotation()
                return true
            }
            if flags.isEmpty {
                if chars == "c" {
                    toggleRoundedCorners()
                    return true
                }
                if chars == "[" || chars == "]" {
                    let delta: CGFloat = chars == "]" ? 2.0 : -2.0
                    let next = max(10.0, min(34.0, toolbarVM.stepRadius + delta))
                    toolbarVM.stepRadius = next
                    canvas.updateSelectedStepRadius(next)
                    return true
                }
                let toolMap: [String: AnnotationTool] = [
                    "1": .rectangle, "2": .ellipse, "3": .arrow, "4": .line,
                    "5": .pen, "6": .highlighter, "7": .text, "8": .stepNumber,
                    "m": .mosaic, "v": .select,
                ]
                if let tool = toolMap[chars] {
                    toolbarVM.activeTool = tool
                    toolbarVM.onToolChanged?()
                    return true
                }
            }
        }

        return false
    }

    // MARK: - Floating Toolbar Management

    @MainActor
    private func showOrUpdateToolbar(for canvas: CaptureCanvasView, selectionInView: CGRect) {
        if toolbarPanel == nil {
            let hosting = FirstMouseHostingView(rootView: FloatingToolbarView(vm: toolbarVM))
            hosting.layoutSubtreeIfNeeded()
            let panel = KeyForwardingPanel(
                contentRect: CGRect(origin: .zero, size: hosting.fittingSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = hosting
            panel.onKeyEvent = { [weak self] event in
                guard let self = self, let active = self.activeCanvas else { return false }
                return self.canvas(active, handleKeyEvent: event)
            }
            toolbarPanel = panel
        }

        repositionToolbar(selectionInView: selectionInView, on: canvas)
        toolbarPanel?.orderFrontRegardless()
    }

    @MainActor
    private func repositionToolbar(selectionInView: CGRect? = nil, on canvas: CaptureCanvasView? = nil) {
        guard let panel = toolbarPanel,
              let targetCanvas = canvas ?? activeCanvas,
              let sel = selectionInView ?? targetCanvas.selectionRect,
              let hosting = panel.contentView else { return }

        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let screenFrame = targetCanvas.snapshot.frame
        let globalSelection = sel.offsetBy(dx: screenFrame.origin.x, dy: screenFrame.origin.y)
        let origin = CoordinateSpace.clampPopoverOrigin(
            preferredBottomRightOf: globalSelection,
            popoverSize: size,
            screenBounds: screenFrame,
            margin: 10
        )
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.invalidateShadow()
    }

    @MainActor
    private func keepCanvasFocused() {
        guard let canvas = activeCanvas, !canvas.isEditingInlineText else { return }
        canvas.window?.makeKeyAndOrderFront(nil)
        canvas.window?.makeFirstResponder(canvas)
    }

    // MARK: - Actions: Edit / Rounded Corners / Copy / Save / Record

    @MainActor
    private func toggleRoundedCorners() {
        toolbarVM.roundedCornersEnabled.toggle()
        if toolbarVM.roundedCornersEnabled && toolbarVM.cornerRadius < 1.0 {
            toolbarVM.cornerRadius = RoundedCornerMask.defaultMacOSWindowRadius()
        }
        activeCanvas?.needsDisplay = true
        keepCanvasFocused()
    }

    @MainActor
    private func enterEditMode() {
        guard let canvas = activeCanvas else { return }
        canvas.enterAnnotatingMode()
        keepCanvasFocused()
        DispatchQueue.main.async { [weak self] in
            self?.repositionToolbar()
            self?.keepCanvasFocused()
        }
    }

    @MainActor
    private func copySelection() {
        guard let canvas = activeCanvas,
              let finalImage = canvas.exportFinalImage() else { return }
        tearDownOverlays()
        CaptureExporter.copyToClipboard(finalImage, historyStore: historyStore)
        ToastHUD.shared.show(title: "已复制到剪贴板", subtitle: "\(finalImage.width) × \(finalImage.height)")
    }

    @MainActor
    private func saveSelection(saveAs: Bool) {
        guard let canvas = activeCanvas,
              let finalImage = canvas.exportFinalImage() else { return }
        let config = AppConfig.load()
        tearDownOverlays()

        if saveAs {
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = CaptureExporter.defaultFilename(ext: config.fileExtension)
            panel.directoryURL = config.expandedSaveURL
            if panel.runModal() == .OK, let dest = panel.url {
                if CaptureExporter.saveImage(finalImage, to: dest, config: config, historyStore: historyStore) {
                    ToastHUD.shared.show(title: "已保存截图", subtitle: dest.lastPathComponent, fileURLToReveal: dest)
                }
            }
        } else {
            let dest = CaptureExporter.nextSaveURL(config: config)
            if CaptureExporter.saveImage(finalImage, to: dest, config: config, historyStore: historyStore) {
                ToastHUD.shared.show(title: "已保存截图", subtitle: dest.lastPathComponent, fileURLToReveal: dest)
                if config.revealInFinderAfterSave {
                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                }
            } else {
                ToastHUD.shared.show(title: "保存失败", subtitle: dest.path, icon: "exclamationmark.triangle.fill")
            }
        }
    }

    @MainActor
    private func startRecordingSelection() {
        guard let canvas = activeCanvas,
              let sel = canvas.selectionRect,
              sel.width >= 16,
              sel.height >= 16 else { return }

        let screen = canvas.snapshot.screen
        let globalRect = sel.offsetBy(dx: canvas.snapshot.frame.origin.x, dy: canvas.snapshot.frame.origin.y)
        let config = AppConfig.load()
        let outputURL = CaptureExporter.nextSaveURL(config: config, prefix: "SnapRay_Rec", extOverride: "mp4")

        // Close frozen screenshot overlay before starting live ScreenCaptureKit stream!
        tearDownOverlays()
        isRecording = true

        let recorder = ScreenRecorder()
        self.screenRecorder = recorder
        recordingHUD.show(selectionGlobalAppKitRect: globalRect, screen: screen)

        Task {
            do {
                try await recorder.startRecording(
                    selectionGlobalAppKitRect: globalRect,
                    screen: screen,
                    fps: config.clampedRecordingFps,
                    outputURL: outputURL
                )
            } catch {
                await MainActor.run {
                    self.isRecording = false
                    self.screenRecorder = nil
                    self.recordingHUD.hide()
                    ToastHUD.shared.show(
                        title: "录屏启动失败",
                        subtitle: error.localizedDescription,
                        icon: "exclamationmark.triangle.fill"
                    )
                }
            }
        }
    }

    @MainActor
    private func stopRecording(discard: Bool) async {
        guard isRecording, let recorder = screenRecorder else { return }
        isRecording = false
        screenRecorder = nil
        recordingHUD.hide()

        let config = AppConfig.load()
        do {
            guard let result = try await recorder.stopRecording(discard: discard) else {
                if discard {
                    ToastHUD.shared.show(title: "已取消录屏", icon: "xmark.circle.fill")
                }
                return
            }

            historyStore.append(
                HistoryItem(
                    type: "video",
                    action: "record",
                    filePath: result.fileURL.path,
                    thumbnailPath: result.thumbnailURL?.path,
                    width: result.width,
                    height: result.height,
                    durationSeconds: result.durationSeconds
                )
            )

            if config.copyPathAfterRecord {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(result.fileURL.path, forType: .string)
            }

            let durText = String(format: "%.1fs · %d×%d", result.durationSeconds, result.width, result.height)
            ToastHUD.shared.show(
                title: "已保存 MP4 录屏",
                subtitle: "\(result.fileURL.lastPathComponent) (\(durText))",
                icon: "video.circle.fill",
                fileURLToReveal: result.fileURL,
                duration: 3.5
            )

            if config.revealInFinderAfterSave {
                NSWorkspace.shared.activateFileViewerSelecting([result.fileURL])
            }
        } catch {
            ToastHUD.shared.show(
                title: "保存录屏失败",
                subtitle: error.localizedDescription,
                icon: "exclamationmark.triangle.fill"
            )
        }
    }
}

private extension ScreenSnapshotError {
    static func == (lhs: ScreenSnapshotError, rhs: ScreenSnapshotError) -> Bool {
        switch (lhs, rhs) {
        case (.permissionDenied, .permissionDenied),
             (.noDisplaysAvailable, .noDisplaysAvailable):
            return true
        default:
            return false
        }
    }
}
