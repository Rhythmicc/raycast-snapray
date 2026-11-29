import AppKit
import CoreGraphics
import Foundation
import SnapRayCore
import SwiftUI

final class ReEditWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var toolbarPanel: NSPanel?
    private var canvasView: ReEditCanvasView?
    private let toolbarVM = ToolbarViewModel()
    private let historyStore = HistoryStore()
    private var sourceURL: URL?

    var onClose: (() -> Void)?

    @MainActor
    func openImage(at url: URL) {
        close()
        guard let nsImage = NSImage(contentsOf: url),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            ToastHUD.shared.show(title: "无法打开图片", subtitle: url.lastPathComponent, icon: "exclamationmark.triangle.fill")
            return
        }

        sourceURL = url
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens[0]
        let maxW = screen.visibleFrame.width * 0.80
        let maxH = screen.visibleFrame.height * 0.74
        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let fitScale = min(1.0, min(maxW / max(1, imgW), maxH / max(1, imgH)))
        let displaySize = CGSize(width: max(240, round(imgW * fitScale)), height: max(180, round(imgH * fitScale)))

        toolbarVM.isAnnotating = true
        toolbarVM.allowRecord = false
        toolbarVM.allowRoundedCorners = false
        toolbarVM.roundedCornersEnabled = false
        toolbarVM.activeTool = .mosaic

        let canvas = ReEditCanvasView(baseImage: cgImage, displaySize: displaySize, toolbarVM: toolbarVM)
        canvas.onDocumentChanged = { [weak self] in
            self?.syncToolbarState()
        }
        canvas.onKeyEvent = { [weak self] event in
            self?.handleKeyEvent(event) ?? false
        }
        self.canvasView = canvas

        toolbarVM.onUndo = { [weak self] in self?.canvasView?.undo() }
        toolbarVM.onRedo = { [weak self] in self?.canvasView?.redo() }
        toolbarVM.onDeleteSelected = { [weak self] in self?.canvasView?.deleteSelected() }
        toolbarVM.onCopy = { [weak self] in self?.performCopy() }
        toolbarVM.onSave = { [weak self] saveAs in self?.performSave(saveAs: saveAs) }
        toolbarVM.onCancel = { [weak self] in self?.close() }
        toolbarVM.onToolChanged = { [weak self] in
            self?.canvasView?.commitInlineTextIfNeeded()
            self?.canvasView?.needsDisplay = true
            self?.repositionToolbar()
        }
        toolbarVM.onStepRadiusChanged = { [weak self] newRadius in
            self?.canvasView?.updateSelectedStepRadius(newRadius)
        }

        let origin = CGPoint(
            x: round(screen.visibleFrame.midX - displaySize.width / 2),
            y: round(screen.visibleFrame.midY - displaySize.height / 2 + 24)
        )
        let win = NSWindow(
            contentRect: CGRect(origin: origin, size: displaySize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "SnapRay 编辑 · \(url.lastPathComponent)"
        win.level = .floating
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = canvas
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(canvas)
        self.window = win

        let hosting = FirstMouseHostingView(rootView: FloatingToolbarView(vm: toolbarVM))
        hosting.layoutSubtreeIfNeeded()
        let tSize = hosting.fittingSize
        let tPanel = KeyForwardingPanel(
            contentRect: CGRect(origin: .zero, size: tSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        tPanel.level = .floating
        tPanel.isOpaque = false
        tPanel.backgroundColor = .clear
        tPanel.hasShadow = true
        tPanel.contentView = hosting
        tPanel.onKeyEvent = { [weak self] event in self?.handleKeyEvent(event) ?? false }
        win.addChildWindow(tPanel, ordered: .above)
        self.toolbarPanel = tPanel

        repositionToolbar()
        syncToolbarState()
        NSApp.activate(ignoringOtherApps: true)
    }

    @MainActor
    func close() {
        canvasView?.commitInlineTextIfNeeded()
        if let tp = toolbarPanel, let win = window {
            win.removeChildWindow(tp)
        }
        toolbarPanel?.close()
        toolbarPanel = nil
        window?.close()
        window = nil
        canvasView = nil
        onClose?()
    }

    func windowWillClose(_ notification: Notification) {
        if let tp = toolbarPanel {
            window?.removeChildWindow(tp)
            tp.close()
            toolbarPanel = nil
        }
        canvasView = nil
        onClose?()
    }

    func windowDidMove(_ notification: Notification) {
        Task { @MainActor in
            repositionToolbar()
        }
    }

    @MainActor
    private func repositionToolbar() {
        guard let win = window, let tp = toolbarPanel, let hosting = tp.contentView else { return }
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let screenFrame = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = CoordinateSpace.clampPopoverOrigin(
            preferredBottomRightOf: win.frame,
            popoverSize: size,
            screenBounds: screenFrame,
            margin: 10
        )
        tp.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    @MainActor
    private func syncToolbarState() {
        guard let doc = canvasView?.document else { return }
        toolbarVM.canUndo = doc.canUndo
        toolbarVM.canRedo = doc.canRedo
        toolbarVM.hasSelection = doc.selectedID != nil
    }

    @MainActor
    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if event.keyCode == 53 { // Esc
            close()
            return true
        }
        if flags == .command && chars == "c" {
            performCopy()
            return true
        }
        if flags == .command && chars == "s" {
            performSave(saveAs: false)
            return true
        }
        if flags == [.command, .shift] && chars == "s" {
            performSave(saveAs: true)
            return true
        }
        if flags == .command && chars == "z" {
            canvasView?.undo()
            return true
        }
        if flags == [.command, .shift] && chars == "z" {
            canvasView?.redo()
            return true
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            canvasView?.deleteSelected()
            return true
        }
        if flags.isEmpty {
            if chars == "[" || chars == "]" {
                let delta: CGFloat = chars == "]" ? 2.0 : -2.0
                let next = max(10.0, min(34.0, toolbarVM.stepRadius + delta))
                toolbarVM.stepRadius = next
                canvasView?.updateSelectedStepRadius(next)
                return true
            }
            let map: [String: AnnotationTool] = [
                "1": .rectangle, "2": .ellipse, "3": .arrow, "4": .line,
                "5": .pen, "6": .highlighter, "7": .text, "8": .stepNumber,
                "m": .mosaic, "v": .select,
            ]
            if let tool = map[chars] {
                toolbarVM.activeTool = tool
                toolbarVM.onToolChanged?()
                return true
            }
        }
        return false
    }

    @MainActor
    private func performCopy() {
        guard let img = canvasView?.exportFullResolution() else { return }
        CaptureExporter.copyToClipboard(img, historyStore: historyStore)
        close()
        ToastHUD.shared.show(title: "已复制到剪贴板", subtitle: "\(img.width) × \(img.height)")
    }

    @MainActor
    private func performSave(saveAs: Bool) {
        guard let img = canvasView?.exportFullResolution() else { return }
        let config = AppConfig.load()
        if saveAs {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = CaptureExporter.defaultFilename(prefix: "SnapRay_Edited", ext: config.fileExtension)
            panel.directoryURL = config.expandedSaveURL
            if panel.runModal() == .OK, let dest = panel.url {
                if CaptureExporter.saveImage(img, to: dest, config: config, historyStore: historyStore) {
                    close()
                    ToastHUD.shared.show(title: "已保存标注图片", subtitle: dest.lastPathComponent, fileURLToReveal: dest)
                }
            }
        } else {
            let dest = CaptureExporter.nextSaveURL(config: config, prefix: "SnapRay_Edited")
            if CaptureExporter.saveImage(img, to: dest, config: config, historyStore: historyStore) {
                close()
                ToastHUD.shared.show(title: "已保存标注图片", subtitle: dest.lastPathComponent, fileURLToReveal: dest)
                if config.revealInFinderAfterSave {
                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                }
            }
        }
    }
}

private final class ReEditCanvasView: NSView {
    let baseImage: CGImage
    let toolbarVM: ToolbarViewModel
    let document = AnnotationDocument()
    let mosaicEngine: MosaicEngine
    let displaySize: CGSize
    let effectiveScale: CGFloat

    var onDocumentChanged: (() -> Void)?
    var onKeyEvent: ((NSEvent) -> Bool)?

    private var activeDraft: AnnotationItem?
    private var startLocal: CGPoint?
    private var lastMoveLocal: CGPoint?
    private var movedSnapshotDone = false
    private var inlineTextView: NSTextView?
    private var inlineTextOrigin: CGPoint = .zero

    init(baseImage: CGImage, displaySize: CGSize, toolbarVM: ToolbarViewModel) {
        self.baseImage = baseImage
        self.displaySize = displaySize
        self.toolbarVM = toolbarVM
        self.effectiveScale = max(1.0, CGFloat(baseImage.width) / max(1, displaySize.width))
        self.mosaicEngine = MosaicEngine(baseImage: baseImage, backingScale: effectiveScale)
        super.init(frame: CGRect(origin: .zero, size: displaySize))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { false }

    func undo() {
        commitInlineTextIfNeeded()
        if document.undo() { onDocumentChanged?(); needsDisplay = true }
    }

    func redo() {
        commitInlineTextIfNeeded()
        if document.redo() { onDocumentChanged?(); needsDisplay = true }
    }

    func deleteSelected() {
        if document.deleteSelected() { onDocumentChanged?(); needsDisplay = true }
    }

    func updateSelectedStepRadius(_ radius: CGFloat) {
        if document.updateSelectedStepRadius(radius) { onDocumentChanged?() }
        needsDisplay = true
    }

    func exportFullResolution() -> CGImage? {
        commitInlineTextIfNeeded()
        if document.items.isEmpty { return baseImage }
        return AnnotationRenderer.exportImage(
            baseImage: baseImage,
            items: document.items,
            canvasPointSize: displaySize,
            backingScale: effectiveScale,
            mosaicEngine: mosaicEngine
        )
    }

    private func toLocal(_ viewPt: CGPoint) -> CGPoint {
        CGPoint(x: viewPt.x, y: bounds.height - viewPt.y)
    }

    override func keyDown(with event: NSEvent) {
        if inlineTextView != nil {
            super.keyDown(with: event)
            return
        }
        if onKeyEvent?(event) == true { return }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        commitInlineTextIfNeeded()
        let pt = convert(event.locationInWindow, from: nil)
        let local = toLocal(pt)

        switch toolbarVM.activeTool {
        case .select:
            if let hit = document.hitTest(point: local) {
                document.selectedID = hit.id
                lastMoveLocal = local
                movedSnapshotDone = false
            } else {
                document.selectedID = nil
                lastMoveLocal = nil
            }
            onDocumentChanged?()
            needsDisplay = true
        case .stepNumber:
            let radius = max(8.0, min(40.0, toolbarVM.stepRadius))
            document.push(AnnotationItem(kind: .stepNumber(center: local, number: document.nextStepNumber, color: toolbarVM.activeColor, radius: radius)))
            onDocumentChanged?()
            needsDisplay = true
        case .text:
            beginInlineText(at: local)
        default:
            document.selectedID = nil
            startLocal = local
            updateDraft(from: local, to: local)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let local = toLocal(convert(event.locationInWindow, from: nil))
        if toolbarVM.activeTool == .select, let prev = lastMoveLocal {
            if !movedSnapshotDone {
                document.beginMutationBatch()
                movedSnapshotDone = true
            }
            document.moveSelected(by: CGPoint(x: local.x - prev.x, y: local.y - prev.y), recordUndo: false)
            lastMoveLocal = local
            needsDisplay = true
        } else if let s = startLocal {
            updateDraft(from: s, to: local)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let draft = activeDraft {
            document.push(draft)
            activeDraft = nil
            onDocumentChanged?()
            needsDisplay = true
        }
        startLocal = nil
        lastMoveLocal = nil
        movedSnapshotDone = false
    }

    private func updateDraft(from s: CGPoint, to e: CGPoint) {
        let rect = CGRect(x: min(s.x, e.x), y: min(s.y, e.y), width: abs(e.x - s.x), height: abs(e.y - s.y))
        switch toolbarVM.activeTool {
        case .rectangle:
            activeDraft = AnnotationItem(kind: .rectangle(rect: rect, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .ellipse:
            activeDraft = AnnotationItem(kind: .ellipse(rect: rect, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .arrow:
            activeDraft = AnnotationItem(kind: .arrow(start: s, end: e, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth, style: toolbarVM.arrowStyle))
        case .line:
            activeDraft = AnnotationItem(kind: .line(start: s, end: e, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .pen:
            var pts: [CGPoint] = []
            if case .pen(let ex, _, _) = activeDraft?.kind { pts = ex }
            pts.append(e)
            activeDraft = AnnotationItem(kind: .pen(points: pts, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .highlighter:
            var pts: [CGPoint] = []
            if case .highlighter(let ex, _, _) = activeDraft?.kind { pts = ex }
            pts.append(e)
            activeDraft = AnnotationItem(kind: .highlighter(points: pts, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .mosaic:
            if toolbarVM.mosaicShape == .rect {
                activeDraft = AnnotationItem(kind: .mosaicRect(rect: rect, style: toolbarVM.mosaicStyle, intensity: toolbarVM.mosaicIntensity, color: toolbarVM.activeColor))
            } else {
                var pts: [CGPoint] = []
                if case .mosaicBrush(let ex, _, _, _, _) = activeDraft?.kind { pts = ex }
                pts.append(e)
                activeDraft = AnnotationItem(kind: .mosaicBrush(points: pts, lineWidth: max(16, toolbarVM.lineWidth * 5.0), style: toolbarVM.mosaicStyle, intensity: toolbarVM.mosaicIntensity, color: toolbarVM.activeColor))
            }
        default:
            break
        }
    }

    private func beginInlineText(at local: CGPoint) {
        inlineTextOrigin = local
        let boxH = max(36, toolbarVM.fontSize * 2.2)
        let tv = NSTextView(frame: CGRect(x: local.x - 4, y: max(4, bounds.height - local.y - boxH + 4), width: min(280, max(90, bounds.width - local.x - 8)), height: boxH))
        tv.font = NSFont.systemFont(ofSize: toolbarVM.fontSize, weight: .semibold)
        tv.textColor = toolbarVM.activeColor.nsColor
        tv.backgroundColor = NSColor.black.withAlphaComponent(0.32)
        tv.drawsBackground = true
        tv.isRichText = false
        addSubview(tv)
        inlineTextView = tv
        window?.makeFirstResponder(tv)
    }

    func commitInlineTextIfNeeded() {
        guard let tv = inlineTextView else { return }
        let text = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        tv.removeFromSuperview()
        inlineTextView = nil
        window?.makeFirstResponder(self)
        if !text.isEmpty {
            document.push(AnnotationItem(kind: .text(origin: inlineTextOrigin, text: text, color: toolbarVM.activeColor, fontSize: toolbarVM.fontSize)))
            onDocumentChanged?()
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.draw(baseImage, in: bounds)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        AnnotationRenderer.draw(
            items: document.items,
            activeDraft: activeDraft,
            selectedID: toolbarVM.activeTool == .select ? document.selectedID : nil,
            in: ctx,
            canvasSize: bounds.size,
            mosaicEngine: mosaicEngine
        )
        ctx.restoreGState()
    }
}
