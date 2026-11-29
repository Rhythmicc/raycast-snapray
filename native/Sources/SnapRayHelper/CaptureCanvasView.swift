import AppKit
import CoreGraphics
import Foundation
import SnapRayCore

enum CapturePhase: Equatable {
    case hovering
    case draggingNewSelection
    case regionSelected
    case annotating
}

@MainActor
protocol CaptureCanvasDelegate: AnyObject {
    func canvasDidActivate(_ canvas: CaptureCanvasView)
    func canvas(_ canvas: CaptureCanvasView, didUpdateSelection rectInScreenPoints: CGRect?, phase: CapturePhase)
    func canvasDidRequestQuickCopy(_ canvas: CaptureCanvasView)
    func canvasDidRequestCancel(_ canvas: CaptureCanvasView)
    func canvasDidChangeDocumentState(_ canvas: CaptureCanvasView)
    func canvas(_ canvas: CaptureCanvasView, handleKeyEvent event: NSEvent) -> Bool
}

final class CaptureCanvasView: NSView {
    let snapshot: DisplaySnapshot
    let snapDetector: ElementSnapDetector
    let toolbarVM: ToolbarViewModel
    let autoRoundedCorners: Bool
    let document = AnnotationDocument()
    weak var delegate: CaptureCanvasDelegate?

    private(set) var phase: CapturePhase = .hovering
    private(set) var selectionRect: CGRect? // View-local AppKit coords (bottom-left of this display)
    private(set) var selectionTargetKind: CaptureTargetKind = .custom
    private(set) var croppedBaseImage: CGImage?
    private(set) var mosaicEngine: MosaicEngine?

    private var hoverCandidates: [SnapCandidate] = []
    private var hoverCycleIndex: Int = 0
    private var explicitSnapMode: Bool = false
    private var lastMousePoint: CGPoint = .zero
    private var isMouseInside: Bool = false
    private var windowSnapRects: [CGRect] = []
    private var innerElementSnapRects: [CGRect] = []
    private var activeGuides: [GuideLine] = []
    private var cornerDetectTask: Task<Void, Never>?

    private lazy var visualEdgeDetector: VisualEdgeDetector? = {
        VisualEdgeDetector(image: snapshot.image, logicalSize: bounds.size)
    }()

    // Selection dragging / resizing state
    private enum DragOperation {
        case none
        case potentialDragOrClick(start: CGPoint, snappedCandidate: SnapCandidate?)
        case creatingSelection(anchor: CGPoint)
        case movingSelection(startPoint: CGPoint, initialRect: CGRect)
        case resizingSelection(handle: ResizeHandle, initialRect: CGRect)
        case drawingAnnotation(startLocal: CGPoint)
        case movingAnnotation(lastLocal: CGPoint, didSnapshot: Bool)
    }

    private enum ResizeHandle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        var movingEdges: MovingEdges {
            switch self {
            case .topLeft: return [.minX, .maxY]
            case .top: return [.maxY]
            case .topRight: return [.maxX, .maxY]
            case .right: return [.maxX]
            case .bottomRight: return [.maxX, .minY]
            case .bottom: return [.minY]
            case .bottomLeft: return [.minX, .minY]
            case .left: return [.minX]
            }
        }
    }

    private var dragOp: DragOperation = .none
    private var activeDraft: AnnotationItem?
    private var inlineTextView: InlineAnnotationTextView?
    private var inlineTextOriginLocal: CGPoint = .zero
    private var trackingAreaRef: NSTrackingArea?

    init(
        snapshot: DisplaySnapshot,
        snapDetector: ElementSnapDetector,
        toolbarVM: ToolbarViewModel,
        autoRoundedCorners: Bool = true
    ) {
        self.snapshot = snapshot
        self.snapDetector = snapDetector
        self.toolbarVM = toolbarVM
        self.autoRoundedCorners = autoRoundedCorners
        self.windowSnapRects = snapDetector.windowRectsInScreenLocal(snapshot.frame)
        super.init(frame: CGRect(origin: .zero, size: snapshot.frame.size))
        self.wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - Public Controls

    func resetToHovering() {
        cornerDetectTask?.cancel()
        cornerDetectTask = nil
        commitInlineTextIfNeeded()
        phase = .hovering
        explicitSnapMode = false
        hoverCandidates = []
        selectionRect = nil
        selectionTargetKind = .custom
        croppedBaseImage = nil
        mosaicEngine = nil
        activeDraft = nil
        activeGuides = []
        document.clear()
        needsDisplay = true
    }

    func enterAnnotatingMode() {
        guard let sel = selectionRect, sel.width >= 4, sel.height >= 4 else { return }
        if croppedBaseImage == nil {
            if let crop = ScreenSnapshotService.cropImage(snapshot.image, selectionInViewPoints: sel, screenSize: bounds.size) {
                croppedBaseImage = crop
                mosaicEngine = MosaicEngine(baseImage: crop, backingScale: snapshot.backingScale)
            }
        }
        phase = .annotating
        activeGuides = []
        toolbarVM.isAnnotating = true
        delegate?.canvas(self, didUpdateSelection: sel, phase: .annotating)
        delegate?.canvasDidChangeDocumentState(self)
        needsDisplay = true
    }

    func updateSelectedStepRadius(_ radius: CGFloat) {
        if document.updateSelectedStepRadius(radius) {
            delegate?.canvasDidChangeDocumentState(self)
        }
        needsDisplay = true
    }

    func exportFinalImage() -> CGImage? {
        commitInlineTextIfNeeded()
        guard let sel = selectionRect, sel.width >= 1, sel.height >= 1 else { return nil }
        let base: CGImage
        if let existing = croppedBaseImage {
            base = existing
        } else if let fresh = ScreenSnapshotService.cropImage(snapshot.image, selectionInViewPoints: sel, screenSize: bounds.size) {
            base = fresh
        } else {
            return nil
        }

        let radius = effectiveCornerRadius
        if document.items.isEmpty && radius <= 0.5 {
            return base
        }

        return AnnotationRenderer.exportImage(
            baseImage: base,
            items: document.items,
            canvasPointSize: sel.size,
            backingScale: snapshot.backingScale,
            mosaicEngine: mosaicEngine,
            cornerRadius: radius
        )
    }

    func undo() {
        commitInlineTextIfNeeded()
        if document.undo() {
            delegate?.canvasDidChangeDocumentState(self)
            needsDisplay = true
        }
    }

    func redo() {
        commitInlineTextIfNeeded()
        if document.redo() {
            delegate?.canvasDidChangeDocumentState(self)
            needsDisplay = true
        }
    }

    func deleteSelectedAnnotation() {
        if document.deleteSelected() {
            delegate?.canvasDidChangeDocumentState(self)
            needsDisplay = true
        }
    }

    func cycleHoverCandidate(delta: Int = 1) {
        guard phase == .hovering, !hoverCandidates.isEmpty else { return }
        let count = hoverCandidates.count
        hoverCycleIndex = ((hoverCycleIndex + delta) % count + count) % count
        needsDisplay = true
    }

    func refreshHoverAtCurrentMouse() {
        guard phase == .hovering else { return }
        let globalMouse = NSEvent.mouseLocation
        guard snapshot.frame.contains(globalMouse) else { return }
        isMouseInside = true
        lastMousePoint = CGPoint(x: globalMouse.x - snapshot.frame.origin.x, y: globalMouse.y - snapshot.frame.origin.y)
        updateHoverSnap(atViewPoint: lastMousePoint)
    }

    var isEditingInlineText: Bool {
        inlineTextView != nil
    }

    private var effectiveCornerRadius: CGFloat {
        toolbarVM.roundedCornersEnabled ? toolbarVM.cornerRadius : 0
    }

    private func previewHoverCornerRadius(for candidate: SnapCandidate?) -> CGFloat {
        guard autoRoundedCorners, let kind = candidate?.kind else { return 0 }
        switch kind {
        case .window:
            return RoundedCornerMask.defaultMacOSWindowRadius()
        case .screen:
            return RoundedCornerMask.defaultMacOSScreenRadius()
        case .element, .custom:
            return 0
        }
    }

    private func applyTargetKindForRoundedCorners(_ kind: CaptureTargetKind) {
        selectionTargetKind = kind
        cornerDetectTask?.cancel()
        cornerDetectTask = nil

        guard autoRoundedCorners else {
            toolbarVM.roundedCornersEnabled = false
            return
        }

        switch kind {
        case .window(let winID):
            toolbarVM.roundedCornersEnabled = true
            toolbarVM.cornerRadius = RoundedCornerMask.defaultMacOSWindowRadius()
            let windowsByID = snapshot.scWindowsByID
            let scale = snapshot.backingScale
            cornerDetectTask = Task { [weak self] in
                let measured = await ScreenSnapshotService.detectWindowCornerRadius(
                    for: winID,
                    scWindowsByID: windowsByID,
                    backingScale: scale
                )
                guard !Task.isCancelled, let measured = measured else { return }
                await MainActor.run {
                    guard let self = self, self.selectionTargetKind == .window(windowID: winID) else { return }
                    self.toolbarVM.cornerRadius = measured
                    self.needsDisplay = true
                }
            }

        case .screen:
            toolbarVM.roundedCornersEnabled = true
            toolbarVM.cornerRadius = RoundedCornerMask.defaultMacOSScreenRadius()

        case .element, .custom:
            toolbarVM.roundedCornersEnabled = false
            toolbarVM.cornerRadius = RoundedCornerMask.defaultMacOSWindowRadius()
        }
    }

    // MARK: - Coordinate Helpers

    private func globalAppKitPoint(fromViewPoint pt: CGPoint) -> CGPoint {
        CGPoint(x: snapshot.frame.origin.x + pt.x, y: snapshot.frame.origin.y + pt.y)
    }

    private func viewRect(fromGlobalAppKitRect rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -snapshot.frame.origin.x, dy: -snapshot.frame.origin.y).intersection(bounds)
    }

    private func viewToSelectionLocal(_ viewPoint: CGPoint, selection: CGRect) -> CGPoint {
        CGPoint(x: viewPoint.x - selection.minX, y: selection.maxY - viewPoint.y)
    }

    private var currentHoverCandidate: SnapCandidate? {
        guard !hoverCandidates.isEmpty else { return nil }
        let idx = min(max(0, hoverCycleIndex), hoverCandidates.count - 1)
        return hoverCandidates[idx]
    }

    // MARK: - Mouse & Keyboard Events

    override func mouseEntered(with event: NSEvent) {
        isMouseInside = true
        if phase == .hovering {
            let pt = convert(event.locationInWindow, from: nil)
            lastMousePoint = pt
            updateHoverSnap(atViewPoint: pt)
        }
    }

    override func mouseExited(with event: NSEvent) {
        isMouseInside = false
        if phase == .hovering || phase == .annotating {
            needsDisplay = true
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        lastMousePoint = pt
        isMouseInside = true

        if phase == .hovering {
            updateHoverSnap(atViewPoint: pt)
            NSCursor.crosshair.set()
            needsDisplay = true
        } else if phase == .regionSelected {
            updateCursorForSelectedPhase(at: pt)
        } else if phase == .annotating {
            updateCursorForAnnotatingPhase(at: pt)
            needsDisplay = true
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if phase == .hovering, abs(event.scrollingDeltaY) > 1 {
            cycleHoverCandidate(delta: event.scrollingDeltaY > 0 ? 1 : -1)
            return
        }
        if phase == .annotating && toolbarVM.activeTool == .stepNumber, abs(event.scrollingDeltaY) > 0.5 {
            let delta: CGFloat = event.scrollingDeltaY > 0 ? 1.0 : -1.0
            let next = max(10.0, min(34.0, toolbarVM.stepRadius + delta))
            if abs(next - toolbarVM.stepRadius) >= 0.5 {
                toolbarVM.stepRadius = next
                toolbarVM.onStepRadiusChanged?(next)
                needsDisplay = true
            }
        }
    }

    override func flagsChanged(with event: NSEvent) {
        if phase == .hovering, isMouseInside {
            updateHoverSnap(atViewPoint: lastMousePoint)
        }
        super.flagsChanged(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        delegate?.canvasDidRequestCancel(self)
    }

    override func keyDown(with event: NSEvent) {
        if inlineTextView != nil {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 49 && phase == .hovering { // Space: toggle explicit window/element snap under cursor
            explicitSnapMode.toggle()
            updateHoverSnap(atViewPoint: lastMousePoint)
            return
        }
        if event.keyCode == 48 && phase == .hovering { // Tab
            if !explicitSnapMode && hoverCandidates.isEmpty {
                explicitSnapMode = true
                updateHoverSnap(atViewPoint: lastMousePoint)
            } else {
                let delta = event.modifierFlags.contains(.shift) ? -1 : 1
                cycleHoverCandidate(delta: delta)
            }
            return
        }
        if delegate?.canvas(self, handleKeyEvent: event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        delegate?.canvasDidActivate(self)
        let pt = convert(event.locationInWindow, from: nil)
        lastMousePoint = pt

        switch phase {
        case .hovering:
            refreshInnerElementRects(aroundViewPoint: pt)
            dragOp = .potentialDragOrClick(start: pt, snappedCandidate: currentHoverCandidate)

        case .draggingNewSelection:
            break

        case .regionSelected:
            guard let sel = selectionRect else { return }
            if event.clickCount == 2 && sel.contains(pt) {
                delegate?.canvasDidRequestQuickCopy(self)
                return
            }
            if let handle = hitTestResizeHandle(at: pt, selection: sel) {
                refreshInnerElementRects(aroundViewPoint: pt)
                dragOp = .resizingSelection(handle: handle, initialRect: sel)
            } else if sel.contains(pt) {
                refreshInnerElementRects(aroundViewPoint: pt)
                dragOp = .movingSelection(startPoint: pt, initialRect: sel)
            } else {
                // Start a fresh selection drag outside current box
                refreshInnerElementRects(aroundViewPoint: pt)
                let disableSnap = event.modifierFlags.contains(.command)
                let anchor = snapDragAnchor(pt, disableSnap: disableSnap)
                selectionRect = CGRect(origin: anchor, size: .zero)
                croppedBaseImage = nil
                mosaicEngine = nil
                phase = .draggingNewSelection
                dragOp = .creatingSelection(anchor: anchor)
                delegate?.canvas(self, didUpdateSelection: nil, phase: .draggingNewSelection)
                needsDisplay = true
            }

        case .annotating:
            handleAnnotatingMouseDown(at: pt)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = clampToBounds(convert(event.locationInWindow, from: nil))
        lastMousePoint = pt
        let disableSnap = event.modifierFlags.contains(.command)

        switch dragOp {
        case .none:
            break

        case .potentialDragOrClick(let start, _):
            if hypot(pt.x - start.x, pt.y - start.y) >= 5 {
                let snappedAnchor = snapDragAnchor(start, disableSnap: disableSnap)
                phase = .draggingNewSelection
                dragOp = .creatingSelection(anchor: snappedAnchor)
                updateSelectionFromDrag(anchor: snappedAnchor, current: pt, disableSnap: disableSnap)
            }

        case .creatingSelection(let anchor):
            updateSelectionFromDrag(anchor: anchor, current: pt, disableSnap: disableSnap)

        case .movingSelection(let startPt, let initial):
            let dx = pt.x - startPt.x
            let dy = pt.y - startPt.y
            var moved = initial.offsetBy(dx: dx, dy: dy)
            moved.origin.x = max(0, min(bounds.width - moved.width, moved.origin.x))
            moved.origin.y = max(0, min(bounds.height - moved.height, moved.origin.y))
            let snapped = snapSelectionRect(
                moved,
                movingEdges: .moveAll,
                isMovingWholeRect: true,
                disableSnap: disableSnap
            )
            selectionRect = snapped.rect.intersection(bounds)
            activeGuides = snapped.guides
            croppedBaseImage = nil
            mosaicEngine = nil
            delegate?.canvas(self, didUpdateSelection: selectionRect, phase: .regionSelected)
            needsDisplay = true

        case .resizingSelection(let handle, let initial):
            var minX = initial.minX
            var maxX = initial.maxX
            var minY = initial.minY
            var maxY = initial.maxY

            let edges = handle.movingEdges
            if edges.contains(.minX) { minX = min(pt.x, maxX - 12) }
            if edges.contains(.maxX) { maxX = max(pt.x, minX + 12) }
            if edges.contains(.minY) { minY = min(pt.y, maxY - 12) }
            if edges.contains(.maxY) { maxY = max(pt.y, minY + 12) }

            let raw = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            let snapped = snapSelectionRect(
                raw,
                movingEdges: edges,
                isMovingWholeRect: false,
                disableSnap: disableSnap
            )
            selectionRect = snapped.rect.intersection(bounds)
            activeGuides = snapped.guides
            croppedBaseImage = nil
            mosaicEngine = nil
            delegate?.canvas(self, didUpdateSelection: selectionRect, phase: .regionSelected)
            needsDisplay = true

        case .drawingAnnotation(let startLocal):
            guard let sel = selectionRect else { return }
            let curLocal = viewToSelectionLocal(pt, selection: sel)
            updateAnnotationDraft(startLocal: startLocal, currentLocal: curLocal, shiftHeld: event.modifierFlags.contains(.shift))
            needsDisplay = true

        case .movingAnnotation(let lastLocal, var didSnapshot):
            guard let sel = selectionRect else { return }
            let curLocal = viewToSelectionLocal(pt, selection: sel)
            let delta = CGPoint(x: curLocal.x - lastLocal.x, y: curLocal.y - lastLocal.y)
            if !didSnapshot {
                document.beginMutationBatch()
                didSnapshot = true
            }
            document.moveSelected(by: delta, recordUndo: false)
            dragOp = .movingAnnotation(lastLocal: curLocal, didSnapshot: didSnapshot)
            delegate?.canvasDidChangeDocumentState(self)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch dragOp {
        case .potentialDragOrClick(_, let candidate):
            if let cand = candidate {
                let rect = viewRect(fromGlobalAppKitRect: cand.rect)
                if rect.width >= 10, rect.height >= 10 {
                    selectionRect = rect.integral
                    applyTargetKindForRoundedCorners(cand.kind)
                    phase = .regionSelected
                    activeGuides = []
                    delegate?.canvas(self, didUpdateSelection: selectionRect, phase: .regionSelected)
                    needsDisplay = true
                }
            }

        case .creatingSelection:
            activeGuides = []
            if let sel = selectionRect, sel.width >= 10, sel.height >= 10 {
                let integralSel = sel.integral
                selectionRect = integralSel
                let matchedKind = snapDetector.detectMatchedTargetKind(forViewRect: integralSel, on: snapshot.frame)
                applyTargetKindForRoundedCorners(matchedKind)
                phase = .regionSelected
                delegate?.canvas(self, didUpdateSelection: selectionRect, phase: .regionSelected)
            } else {
                selectionRect = nil
                phase = .hovering
                delegate?.canvas(self, didUpdateSelection: nil, phase: .hovering)
            }
            needsDisplay = true

        case .movingSelection, .resizingSelection:
            activeGuides = []
            if let sel = selectionRect {
                let integralSel = sel.integral
                selectionRect = integralSel
                let matchedKind = snapDetector.detectMatchedTargetKind(forViewRect: integralSel, on: snapshot.frame)
                applyTargetKindForRoundedCorners(matchedKind)
                delegate?.canvas(self, didUpdateSelection: selectionRect, phase: .regionSelected)
            }
            needsDisplay = true

        case .drawingAnnotation:
            if let draft = activeDraft {
                if isMeaningfulAnnotation(draft) {
                    document.push(draft)
                    delegate?.canvasDidChangeDocumentState(self)
                }
                activeDraft = nil
                needsDisplay = true
            }

        case .movingAnnotation:
            delegate?.canvasDidChangeDocumentState(self)

        case .none:
            break
        }
        dragOp = .none
    }

    // MARK: - Selection Dragging & Dual-Layer Border Snapping Logic

    private func refreshInnerElementRects(aroundViewPoint pt: CGPoint) {
        let globalPt = globalAppKitPoint(fromViewPoint: pt)
        snapDetector.collectInnerElementRects(forWindowContaining: globalPt, on: snapshot.frame) { [weak self] rects in
            guard let self = self else { return }
            self.innerElementSnapRects = rects
        }
    }

    private func snapDragAnchor(_ point: CGPoint, disableSnap: Bool) -> CGPoint {
        guard !disableSnap else { return point }
        // First check structural borders within 6pt
        let structural = windowSnapRects + innerElementSnapRects
        var x = point.x
        var y = point.y
        var bestDX: CGFloat = 6.5
        var bestDY: CGFloat = 6.5
        var snappedX = false
        var snappedY = false

        for r in structural {
            for edgeX in [r.minX, r.maxX] {
                let d = abs(edgeX - point.x)
                if d < bestDX && point.y >= r.minY - 12 && point.y <= r.maxY + 12 {
                    bestDX = d
                    x = edgeX
                    snappedX = true
                }
            }
            for edgeY in [r.minY, r.maxY] {
                let d = abs(edgeY - point.y)
                if d < bestDY && point.x >= r.minX - 12 && point.x <= r.maxX + 12 {
                    bestDY = d
                    y = edgeY
                    snappedY = true
                }
            }
        }

        if (!snappedX || !snappedY), let visual = visualEdgeDetector {
            let vAnchor = visual.snapAnchorPoint(point, searchRadius: 7.0)
            if !snappedX { x = vAnchor.x }
            if !snappedY { y = vAnchor.y }
        }
        return CGPoint(x: x, y: y)
    }

    private func snapSelectionRect(
        _ raw: CGRect,
        movingEdges: MovingEdges,
        isMovingWholeRect: Bool,
        disableSnap: Bool
    ) -> SnapResult {
        guard !disableSnap else {
            return SnapResult(rect: raw, guides: [])
        }

        let structuralTargets = windowSnapRects + innerElementSnapRects
        let structural = EdgeSnapper.snapRect(
            raw,
            movingEdges: movingEdges,
            isMovingWholeRect: isMovingWholeRect,
            against: structuralTargets,
            screenBounds: bounds,
            threshold: 8.0,
            disabled: false
        )

        guard !isMovingWholeRect, let visual = visualEdgeDetector else {
            return structural
        }

        let hasStructuralV = structural.guides.contains { guide in
            if case .vertical = guide { return true }
            return false
        }
        let hasStructuralH = structural.guides.contains { guide in
            if case .horizontal = guide { return true }
            return false
        }

        if hasStructuralV && hasStructuralH {
            return structural
        }

        let visualResult = visual.snapRectEdges(
            structural.rect,
            movingEdges: movingEdges,
            skipVertical: hasStructuralV,
            skipHorizontal: hasStructuralH,
            searchRadius: 10.0,
            disabled: false
        )

        return SnapResult(
            rect: visualResult.rect,
            guides: structural.guides + visualResult.guides
        )
    }

    private func updateSelectionFromDrag(anchor: CGPoint, current: CGPoint, disableSnap: Bool) {
        let minX = min(anchor.x, current.x)
        let maxX = max(anchor.x, current.x)
        let minY = min(anchor.y, current.y)
        let maxY = max(anchor.y, current.y)
        var edges: MovingEdges = []
        edges.insert(current.x >= anchor.x ? .maxX : .minX)
        edges.insert(current.y >= anchor.y ? .maxY : .minY)

        let raw = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        let snapped = snapSelectionRect(raw, movingEdges: edges, isMovingWholeRect: false, disableSnap: disableSnap)
        selectionRect = snapped.rect.intersection(bounds)
        activeGuides = snapped.guides
        needsDisplay = true
    }

    private func updateHoverSnap(atViewPoint viewPoint: CGPoint) {
        let globalPt = globalAppKitPoint(fromViewPoint: viewPoint)
        let forceWindowOnly = NSEvent.modifierFlags.contains(.option)
        let requireBorderProximity = !(explicitSnapMode || forceWindowOnly)

        // Pre-warm inner element rects for manual drag snapping in this window
        refreshInnerElementRects(aroundViewPoint: viewPoint)

        // Immediate synchronous baseline: empty in window interior (free-drag mode),
        // or immediate border-proximity window/screen match when near an edge.
        let immediate = requireBorderProximity
            ? snapDetector.borderProximityWindowCandidates(at: globalPt, on: snapshot.frame)
            : snapDetector.windowCandidates(at: globalPt, on: snapshot.frame)
        if immediate.isEmpty && !hoverCandidates.isEmpty && requireBorderProximity {
            hoverCandidates = []
            hoverCycleIndex = 0
            needsDisplay = true
        } else if !immediate.isEmpty && hoverCandidates.isEmpty {
            hoverCandidates = immediate
            hoverCycleIndex = 0
            needsDisplay = true
        }

        snapDetector.resolveCandidates(
            at: globalPt,
            on: snapshot.frame,
            forceWindowOnly: forceWindowOnly,
            requireBorderProximity: requireBorderProximity
        ) { [weak self] candidates in
            guard let self = self, self.phase == .hovering else { return }
            if candidates != self.hoverCandidates {
                self.hoverCandidates = candidates
                self.hoverCycleIndex = 0
                self.needsDisplay = true
            }
        }
    }

    // MARK: - Annotation Interaction

    private func handleAnnotatingMouseDown(at viewPoint: CGPoint) {
        guard let sel = selectionRect else { return }

        if inlineTextView != nil {
            commitInlineTextIfNeeded()
        }

        guard sel.contains(viewPoint) else { return }
        let localPt = viewToSelectionLocal(viewPoint, selection: sel)

        switch toolbarVM.activeTool {
        case .select:
            if let hit = document.hitTest(point: localPt) {
                document.selectedID = hit.id
                if case .stepNumber(_, _, _, let existingRadius) = hit.kind {
                    toolbarVM.stepRadius = existingRadius
                }
                dragOp = .movingAnnotation(lastLocal: localPt, didSnapshot: false)
            } else {
                document.selectedID = nil
                dragOp = .none
            }
            delegate?.canvasDidChangeDocumentState(self)
            needsDisplay = true

        case .stepNumber:
            let num = document.nextStepNumber
            let radius = max(8.0, min(40.0, toolbarVM.stepRadius))
            let item = AnnotationItem(kind: .stepNumber(center: localPt, number: num, color: toolbarVM.activeColor, radius: radius))
            document.push(item)
            delegate?.canvasDidChangeDocumentState(self)
            needsDisplay = true

        case .text:
            beginInlineText(atLocal: localPt, selection: sel)

        case .rectangle, .ellipse, .arrow, .line, .pen, .highlighter, .mosaic:
            document.selectedID = nil
            dragOp = .drawingAnnotation(startLocal: localPt)
            updateAnnotationDraft(startLocal: localPt, currentLocal: localPt, shiftHeld: false)
            needsDisplay = true
        }
    }

    private func updateAnnotationDraft(startLocal: CGPoint, currentLocal: CGPoint, shiftHeld: Bool) {
        var endPt = currentLocal
        if shiftHeld {
            switch toolbarVM.activeTool {
            case .rectangle, .ellipse, .mosaic:
                let dx = endPt.x - startLocal.x
                let dy = endPt.y - startLocal.y
                let side = max(abs(dx), abs(dy))
                endPt = CGPoint(x: startLocal.x + (dx >= 0 ? side : -side), y: startLocal.y + (dy >= 0 ? side : -side))
            case .line, .arrow:
                let dx = endPt.x - startLocal.x
                let dy = endPt.y - startLocal.y
                let angle = round(atan2(dy, dx) / (.pi / 4)) * (.pi / 4)
                let dist = hypot(dx, dy)
                endPt = CGPoint(x: startLocal.x + cos(angle) * dist, y: startLocal.y + sin(angle) * dist)
            default:
                break
            }
        }

        let rect = CGRect(
            x: min(startLocal.x, endPt.x),
            y: min(startLocal.y, endPt.y),
            width: abs(endPt.x - startLocal.x),
            height: abs(endPt.y - startLocal.y)
        )

        switch toolbarVM.activeTool {
        case .rectangle:
            activeDraft = AnnotationItem(kind: .rectangle(rect: rect, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .ellipse:
            activeDraft = AnnotationItem(kind: .ellipse(rect: rect, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .arrow:
            activeDraft = AnnotationItem(kind: .arrow(start: startLocal, end: endPt, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth, style: toolbarVM.arrowStyle))
        case .line:
            activeDraft = AnnotationItem(kind: .line(start: startLocal, end: endPt, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .pen:
            var pts: [CGPoint] = []
            if case .pen(let existing, _, _) = activeDraft?.kind { pts = existing }
            if pts.last.map({ hypot($0.x - endPt.x, $0.y - endPt.y) >= 1.5 }) ?? true {
                pts.append(endPt)
            }
            activeDraft = AnnotationItem(kind: .pen(points: pts, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .highlighter:
            var pts: [CGPoint] = []
            if case .highlighter(let existing, _, _) = activeDraft?.kind { pts = existing }
            if pts.last.map({ hypot($0.x - endPt.x, $0.y - endPt.y) >= 2.0 }) ?? true {
                pts.append(endPt)
            }
            activeDraft = AnnotationItem(kind: .highlighter(points: pts, color: toolbarVM.activeColor, lineWidth: toolbarVM.lineWidth))
        case .mosaic:
            if toolbarVM.mosaicShape == .rect {
                activeDraft = AnnotationItem(
                    kind: .mosaicRect(
                        rect: rect,
                        style: toolbarVM.mosaicStyle,
                        intensity: toolbarVM.mosaicIntensity,
                        color: toolbarVM.activeColor
                    )
                )
            } else {
                var pts: [CGPoint] = []
                if case .mosaicBrush(let existing, _, _, _, _) = activeDraft?.kind { pts = existing }
                if pts.last.map({ hypot($0.x - endPt.x, $0.y - endPt.y) >= 2.0 }) ?? true {
                    pts.append(endPt)
                }
                let brushWidth = max(16, toolbarVM.lineWidth * 5.0)
                activeDraft = AnnotationItem(
                    kind: .mosaicBrush(
                        points: pts,
                        lineWidth: brushWidth,
                        style: toolbarVM.mosaicStyle,
                        intensity: toolbarVM.mosaicIntensity,
                        color: toolbarVM.activeColor
                    )
                )
            }
        case .text, .stepNumber, .select:
            break
        }
    }

    private func isMeaningfulAnnotation(_ item: AnnotationItem) -> Bool {
        switch item.kind {
        case .rectangle(let r, _, _), .ellipse(let r, _, _), .mosaicRect(let r, _, _, _):
            return r.width >= 3 || r.height >= 3
        case .arrow(let s, let e, _, _, _), .line(let s, let e, _, _):
            return hypot(e.x - s.x, e.y - s.y) >= 4
        case .pen(let pts, _, _), .highlighter(let pts, _, _), .mosaicBrush(let pts, _, _, _, _):
            return !pts.isEmpty
        case .text(_, let t, _, _):
            return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .stepNumber:
            return true
        }
    }

    // MARK: - Inline Text Editor

    private func beginInlineText(atLocal localPt: CGPoint, selection: CGRect) {
        commitInlineTextIfNeeded()
        inlineTextOriginLocal = localPt

        let maxW = max(80, selection.width - localPt.x - 6)
        let boxH = max(36, toolbarVM.fontSize * 2.2)
        let viewX = selection.minX + localPt.x - 4
        let viewY = max(selection.minY + 4, selection.maxY - localPt.y - boxH + 4)

        let tv = InlineAnnotationTextView(frame: CGRect(x: viewX, y: viewY, width: min(320, maxW), height: boxH))
        tv.font = NSFont.systemFont(ofSize: toolbarVM.fontSize, weight: .semibold)
        tv.textColor = toolbarVM.activeColor.nsColor
        tv.insertionPointColor = toolbarVM.activeColor.nsColor
        tv.backgroundColor = NSColor.black.withAlphaComponent(0.32)
        tv.drawsBackground = true
        tv.isRichText = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.textContainerInset = NSSize(width: 4, height: 4)
        tv.wantsLayer = true
        tv.layer?.cornerRadius = 5
        tv.layer?.borderWidth = 1
        tv.layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        tv.onCommit = { [weak self] in
            self?.commitInlineTextIfNeeded()
        }
        tv.onCancel = { [weak self] in
            self?.cancelInlineText()
        }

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
            let item = AnnotationItem(
                kind: .text(
                    origin: inlineTextOriginLocal,
                    text: text,
                    color: toolbarVM.activeColor,
                    fontSize: toolbarVM.fontSize
                )
            )
            document.push(item)
            delegate?.canvasDidChangeDocumentState(self)
        }
        needsDisplay = true
    }

    private func cancelInlineText() {
        inlineTextView?.removeFromSuperview()
        inlineTextView = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    // MARK: - Resize Handle Helpers

    private func handlePoint(_ handle: ResizeHandle, for rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .top: return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    private func hitTestResizeHandle(at pt: CGPoint, selection: CGRect) -> ResizeHandle? {
        for handle in ResizeHandle.allCases {
            let hp = handlePoint(handle, for: selection)
            if hypot(pt.x - hp.x, pt.y - hp.y) <= 9 {
                return handle
            }
        }
        return nil
    }

    private func updateCursorForSelectedPhase(at pt: CGPoint) {
        guard let sel = selectionRect else {
            NSCursor.crosshair.set()
            return
        }
        if let handle = hitTestResizeHandle(at: pt, selection: sel) {
            switch handle {
            case .left, .right: NSCursor.resizeLeftRight.set()
            case .top, .bottom: NSCursor.resizeUpDown.set()
            default: NSCursor.crosshair.set()
            }
        } else if sel.contains(pt) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    private func updateCursorForAnnotatingPhase(at pt: CGPoint) {
        guard let sel = selectionRect, sel.contains(pt) else {
            NSCursor.arrow.set()
            return
        }
        switch toolbarVM.activeTool {
        case .select: NSCursor.arrow.set()
        case .text: NSCursor.iBeam.set()
        default: NSCursor.crosshair.set()
        }
    }

    private func clampToBounds(_ pt: CGPoint) -> CGPoint {
        CGPoint(x: max(0, min(bounds.width, pt.x)), y: max(0, min(bounds.height, pt.y)))
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Frozen screenshot background
        ctx.draw(snapshot.image, in: bounds)

        let activeCutout: CGRect?
        let activeCornerRadius: CGFloat
        switch phase {
        case .hovering:
            activeCutout = isMouseInside ? currentHoverCandidate.map { viewRect(fromGlobalAppKitRect: $0.rect) } : nil
            activeCornerRadius = previewHoverCornerRadius(for: currentHoverCandidate)
        case .draggingNewSelection:
            activeCutout = selectionRect
            activeCornerRadius = 0
        case .regionSelected, .annotating:
            activeCutout = selectionRect
            activeCornerRadius = effectiveCornerRadius
        }

        // 2. Dim overlay outside active cutout (lighter uniform dim in free-drag crosshair mode)
        ctx.saveGState()
        let maskPath = CGMutablePath()
        maskPath.addRect(bounds)
        if let cutout = activeCutout, cutout.width > 0, cutout.height > 0 {
            let cutoutPath = RoundedCornerMask.continuousPath(in: cutout, cornerRadius: activeCornerRadius)
            maskPath.addPath(cutoutPath)
            ctx.addPath(maskPath)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.42))
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.24))
            ctx.fill(bounds)
        }
        ctx.restoreGState()

        // 2b. Free-drag crosshair guides & top-center hint when no window/element border is hovered
        if phase == .hovering && isMouseInside && activeCutout == nil {
            drawFreeDragCrosshair(at: lastMousePoint, in: ctx)
            drawTopCenterHint("拖拽框选区域 · 移至窗口边缘或按 Space 选窗口 · Esc 取消", in: ctx)
        }

        // 3. Annotations inside selection (in-place, clipped to rounded cutout!)
        if let sel = selectionRect, phase == .annotating || !document.items.isEmpty {
            ctx.saveGState()
            if activeCornerRadius > 0.5 {
                let clipPath = RoundedCornerMask.continuousPath(in: sel, cornerRadius: activeCornerRadius)
                ctx.addPath(clipPath)
                ctx.clip()
            }
            ctx.translateBy(x: sel.minX, y: sel.maxY)
            ctx.scaleBy(x: 1, y: -1)
            AnnotationRenderer.draw(
                items: document.items,
                activeDraft: activeDraft,
                selectedID: toolbarVM.activeTool == .select ? document.selectedID : nil,
                in: ctx,
                canvasSize: sel.size,
                mosaicEngine: mosaicEngine
            )
            ctx.restoreGState()
        }

        // 4. Cutout border & handles
        if let cutout = activeCutout, cutout.width >= 1, cutout.height >= 1 {
            drawSelectionChrome(cutout: cutout, cornerRadius: activeCornerRadius, in: ctx)
        }

        // 5. Magnetic & visual border snap guide lines
        if !activeGuides.isEmpty {
            drawGuideLines(activeGuides, in: ctx)
        }

        // 6. Live tool cursor preview in annotate mode (brush ring / step-number size preview!)
        if phase == .annotating, isMouseInside, let sel = selectionRect, sel.contains(lastMousePoint) {
            if toolbarVM.activeTool == .mosaic && toolbarVM.mosaicShape == .brush {
                let d = max(16, toolbarVM.lineWidth * 5.0)
                ctx.saveGState()
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
                ctx.setLineWidth(1.2)
                ctx.strokeEllipse(in: CGRect(x: lastMousePoint.x - d / 2, y: lastMousePoint.y - d / 2, width: d, height: d))
                ctx.restoreGState()
            } else if toolbarVM.activeTool == .highlighter {
                let d = max(12, toolbarVM.lineWidth * 4.5)
                ctx.saveGState()
                ctx.setStrokeColor(toolbarVM.activeColor.cgColor)
                ctx.setLineWidth(1.2)
                ctx.strokeEllipse(in: CGRect(x: lastMousePoint.x - d / 2, y: lastMousePoint.y - d / 2, width: d, height: d))
                ctx.restoreGState()
            } else if toolbarVM.activeTool == .stepNumber {
                drawStepPreviewBadge(at: lastMousePoint, radius: toolbarVM.stepRadius, number: document.nextStepNumber, color: toolbarVM.activeColor, in: ctx)
            }
        }

        // 7. Magnifier loupe while hovering or dragging selection
        if (phase == .hovering && isMouseInside) || phase == .draggingNewSelection {
            drawMagnifierLoupe(around: lastMousePoint, in: ctx)
        }
    }

    private func drawFreeDragCrosshair(at pt: CGPoint, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
        ctx.setLineWidth(2.0)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: pt.x, y: bounds.minY))
        ctx.addLine(to: CGPoint(x: pt.x, y: bounds.maxY))
        ctx.move(to: CGPoint(x: bounds.minX, y: pt.y))
        ctx.addLine(to: CGPoint(x: bounds.maxX, y: pt.y))
        ctx.strokePath()

        ctx.setStrokeColor(CGColor(red: 0.85, green: 0.96, blue: 1.0, alpha: 0.65))
        ctx.setLineWidth(1.0)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: pt.x, y: bounds.minY))
        ctx.addLine(to: CGPoint(x: pt.x, y: bounds.maxY))
        ctx.move(to: CGPoint(x: bounds.minX, y: pt.y))
        ctx.addLine(to: CGPoint(x: bounds.maxX, y: pt.y))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawTopCenterHint(_ text: String, in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.95),
        ]
        let nsText = text as NSString
        let textSize = nsText.size(withAttributes: attrs)
        let pillW = textSize.width + 24
        let pillH: CGFloat = 28
        let pillRect = CGRect(
            x: round(bounds.midX - pillW / 2),
            y: round(bounds.maxY - pillH - 36),
            width: pillW,
            height: pillH
        )
        let path = CGPath(roundedRect: pillRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 0.82))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.restoreGState()

        nsText.draw(at: CGPoint(x: pillRect.minX + 12, y: pillRect.minY + (pillH - textSize.height) / 2), withAttributes: attrs)
    }

    private func drawStepPreviewBadge(at pt: CGPoint, radius: CGFloat, number: Int, color: RGBAColor, in ctx: CGContext) {
        let rect = CGRect(x: pt.x - radius, y: pt.y - radius, width: radius * 2, height: radius * 2)
        ctx.saveGState()
        ctx.setAlpha(0.55)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: rect)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
        ctx.setLineWidth(1.2)
        ctx.strokeEllipse(in: rect)

        let label = "\(number)" as NSString
        let font = NSFont.systemFont(ofSize: radius * 1.12, weight: .bold)
        let isLight = (color.r * 0.299 + color.g * 0.587 + color.b * 0.114) > 0.78
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: isLight ? NSColor.black : NSColor.white,
        ]
        let size = label.size(withAttributes: attrs)
        label.draw(at: CGPoint(x: pt.x - size.width / 2, y: pt.y - size.height / 2), withAttributes: attrs)
        ctx.restoreGState()
    }

    private func drawSelectionChrome(cutout: CGRect, cornerRadius: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        let borderPath = RoundedCornerMask.continuousPath(
            in: phase == .hovering ? cutout.insetBy(dx: 1, dy: 1) : cutout,
            cornerRadius: cornerRadius
        )

        switch phase {
        case .hovering:
            let accent = (currentHoverCandidate?.isElement == true)
                ? CGColor(red: 0.18, green: 0.82, blue: 1.0, alpha: 0.98)
                : CGColor(red: 0.25, green: 0.62, blue: 1.0, alpha: 0.98)
            ctx.addPath(borderPath)
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(2.5)
            ctx.strokePath()

            let w = Int(round(cutout.width))
            let h = Int(round(cutout.height))
            let name = currentHoverCandidate?.label ?? "选区"
            let cornerTag = cornerRadius > 0.5 ? " · 圆角" : ""
            let extra = hoverCandidates.count > 1 ? " · Tab 切换层级" : ""
            drawBadgePill(text: "\(name)  \(w) × \(h)\(cornerTag)\(extra)", nearTopLeftOf: cutout, in: ctx)

        case .draggingNewSelection:
            ctx.addPath(borderPath)
            ctx.setStrokeColor(CGColor(red: 0.20, green: 0.78, blue: 1.0, alpha: 0.98))
            ctx.setLineWidth(1.5)
            ctx.strokePath()
            let w = Int(round(cutout.width))
            let h = Int(round(cutout.height))
            let snapTag = activeGuides.isEmpty ? "" : " · 已贴合边框"
            drawBadgePill(text: "\(w) × \(h)\(snapTag)", nearTopLeftOf: cutout, in: ctx)

        case .regionSelected:
            ctx.addPath(borderPath)
            ctx.setStrokeColor(CGColor(red: 0.20, green: 0.78, blue: 1.0, alpha: 0.98))
            ctx.setLineWidth(1.5)
            ctx.strokePath()

            // 8 circular handles
            for handle in ResizeHandle.allCases {
                let hp = handlePoint(handle, for: cutout)
                let hr = CGRect(x: hp.x - 4, y: hp.y - 4, width: 8, height: 8)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                ctx.fillEllipse(in: hr)
                ctx.setStrokeColor(CGColor(red: 0.12, green: 0.58, blue: 1.0, alpha: 1))
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: hr)
            }

            let w = Int(round(cutout.width))
            let h = Int(round(cutout.height))
            let cornerTag = cornerRadius > 0.5 ? " · 圆角 \(Int(round(cornerRadius)))pt" : ""
            drawBadgePill(text: "\(w) × \(h)\(cornerTag)  ·  双击复制", nearTopLeftOf: cutout, in: ctx)

        case .annotating:
            ctx.addPath(borderPath)
            ctx.setStrokeColor(CGColor(red: 0.35, green: 0.78, blue: 1.0, alpha: 0.9))
            ctx.setLineWidth(1.5)
            ctx.strokePath()
            let w = Int(round(cutout.width))
            let h = Int(round(cutout.height))
            let cornerTag = cornerRadius > 0.5 ? " · 圆角" : ""
            drawBadgePill(text: "编辑模式 · \(w) × \(h)\(cornerTag)", nearTopLeftOf: cutout, in: ctx)
        }
        ctx.restoreGState()
    }

    private func drawGuideLines(_ guides: [GuideLine], in ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0.15, green: 0.90, blue: 1.0, alpha: 0.92))
        ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        for guide in guides {
            ctx.beginPath()
            switch guide {
            case .vertical(let x, let minY, let maxY):
                ctx.move(to: CGPoint(x: x, y: minY))
                ctx.addLine(to: CGPoint(x: x, y: maxY))
            case .horizontal(let y, let minX, let maxX):
                ctx.move(to: CGPoint(x: minX, y: y))
                ctx.addLine(to: CGPoint(x: maxX, y: y))
            }
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private func drawBadgePill(text: String, nearTopLeftOf rect: CGRect, in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let nsText = text as NSString
        let textSize = nsText.size(withAttributes: attrs)
        let pillW = textSize.width + 16
        let pillH: CGFloat = 24

        var x = rect.minX
        var y = rect.maxY + 8
        if y + pillH > bounds.maxY - 8 {
            y = max(bounds.minY + 8, rect.maxY - pillH - 8)
            x = rect.minX + 8
        }
        x = max(8, min(bounds.maxX - pillW - 8, x))

        let pillRect = CGRect(x: x, y: y, width: pillW, height: pillH)
        let path = CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 0.86))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.restoreGState()

        nsText.draw(at: CGPoint(x: pillRect.minX + 8, y: pillRect.minY + (pillH - textSize.height) / 2), withAttributes: attrs)
    }

    private func drawMagnifierLoupe(around pt: CGPoint, in ctx: CGContext) {
        let loupeW: CGFloat = 112
        let loupeH: CGFloat = 84
        let footerH: CGFloat = 22
        let totalH = loupeH + footerH

        var originX = pt.x + 22
        var originY = pt.y - totalH - 18
        if originX + loupeW > bounds.maxX - 10 { originX = pt.x - loupeW - 22 }
        if originY < bounds.minY + 10 { originY = pt.y + 22 }

        let container = CGRect(x: originX, y: originY, width: loupeW, height: totalH)
        let imageBox = CGRect(x: originX, y: originY + footerH, width: loupeW, height: loupeH)

        // Sample 28x21 logical points around cursor (4x zoom)
        let sampleW: CGFloat = 28
        let sampleH: CGFloat = 21
        let sampleRect = CGRect(
            x: max(0, min(bounds.width - sampleW, pt.x - sampleW / 2)),
            y: max(0, min(bounds.height - sampleH, pt.y - sampleH / 2)),
            width: sampleW,
            height: sampleH
        )
        guard let zoomed = ScreenSnapshotService.cropImage(snapshot.image, selectionInViewPoints: sampleRect, screenSize: bounds.size) else {
            return
        }

        let clipPath = CGPath(roundedRect: container, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()

        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 0.92))
        ctx.fill(container)

        ctx.interpolationQuality = .none
        ctx.draw(zoomed, in: imageBox)

        // Crosshair inside magnifier
        ctx.setStrokeColor(CGColor(red: 0.20, green: 0.85, blue: 1.0, alpha: 0.85))
        ctx.setLineWidth(1)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: imageBox.midX, y: imageBox.minY))
        ctx.addLine(to: CGPoint(x: imageBox.midX, y: imageBox.maxY))
        ctx.move(to: CGPoint(x: imageBox.minX, y: imageBox.midY))
        ctx.addLine(to: CGPoint(x: imageBox.maxX, y: imageBox.midY))
        ctx.strokePath()

        let coordText = "\(Int(round(pt.x))), \(Int(round(bounds.height - pt.y)))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.9),
        ]
        let tSize = coordText.size(withAttributes: attrs)
        coordText.draw(at: CGPoint(x: container.midX - tSize.width / 2, y: container.minY + (footerH - tSize.height) / 2), withAttributes: attrs)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

private final class InlineAnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancel?()
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76) && event.modifierFlags.contains(.command) { // Cmd+Enter
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }
}
