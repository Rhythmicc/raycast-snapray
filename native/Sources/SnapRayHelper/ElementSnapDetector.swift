import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import SnapRayCore

struct WindowSnapshot {
    let windowID: CGWindowID
    let ownerPID: pid_t
    let ownerName: String
    let title: String
    let appKitFrame: CGRect
    let cgFrame: CGRect
}

struct SnapCandidate: Equatable {
    let rect: CGRect // AppKit global coordinates
    let label: String
    let kind: CaptureTargetKind

    var isElement: Bool {
        kind == .element
    }
}

final class ElementSnapDetector {
    private let primaryHeight: CGFloat
    private let windows: [WindowSnapshot]
    private let enableElementSnap: Bool
    private let axQueue = DispatchQueue(label: "com.snapray.axsnap", qos: .userInteractive)
    private var latestRequestID: Int64 = 0
    private let requestLock = NSLock()

    // Cached inner UI element rects (in screen-local AppKit coordinates) per windowID
    private var innerRectsCache: [CGWindowID: [CGRect]] = [:]
    private let cacheLock = NSLock()

    init(enableElementSnap: Bool) {
        self.enableElementSnap = enableElementSnap
        let screenFrames = NSScreen.screens.map(\.frame)
        self.primaryHeight = CoordinateSpace.primaryDisplayHeight(screenFrames: screenFrames)
        self.windows = ElementSnapDetector.captureVisibleWindows(primaryHeight: self.primaryHeight)
    }

    /// Returns visible window rects on the given screen in view-local (screen-relative AppKit) coordinates
    /// for magnetic edge snapping during drag/resize.
    func windowRectsInScreenLocal(_ screenFrame: CGRect) -> [CGRect] {
        windows.compactMap { win in
            let inter = win.appKitFrame.intersection(screenFrame)
            guard !inter.isNull, inter.width >= 24, inter.height >= 24 else { return nil }
            return inter.offsetBy(dx: -screenFrame.origin.x, dy: -screenFrame.origin.y)
        }
    }

    /// Checks whether a view-local selection rect closely matches the entire screen or a visible window
    /// so manual drag/resize captures that fit a window/screen also receive automatic macOS rounded corners.
    func detectMatchedTargetKind(
        forViewRect viewRect: CGRect,
        on screenFrame: CGRect,
        tolerance: CGFloat = 3.0
    ) -> CaptureTargetKind {
        let localScreen = CGRect(origin: .zero, size: screenFrame.size)
        if rectsMatch(viewRect, localScreen, tolerance: tolerance) {
            return .screen
        }
        let globalRect = viewRect.offsetBy(dx: screenFrame.origin.x, dy: screenFrame.origin.y)
        for win in windows {
            let clipped = win.appKitFrame.intersection(screenFrame)
            guard !clipped.isNull, clipped.width >= 24, clipped.height >= 24 else { continue }
            if rectsMatch(globalRect, clipped, tolerance: tolerance) {
                return .window(windowID: win.windowID)
            }
        }
        return .custom
    }

    /// Fast synchronous window-only candidate list (used when explicit Space/Tab/Option snap is active).
    func windowCandidates(at appKitPoint: CGPoint, on screenFrame: CGRect) -> [SnapCandidate] {
        var result: [SnapCandidate] = []
        if let topWin = topmostWindow(at: appKitPoint) {
            let clipped = topWin.appKitFrame.intersection(screenFrame)
            if !clipped.isNull, clipped.width >= 20, clipped.height >= 20 {
                let label = topWin.title.isEmpty ? topWin.ownerName : "\(topWin.ownerName) · \(topWin.title)"
                result.append(SnapCandidate(rect: clipped, label: label, kind: .window(windowID: topWin.windowID)))
            }
        }
        appendIfDistinct(&result, SnapCandidate(rect: screenFrame, label: "整个屏幕", kind: .screen))
        return result
    }

    /// Border-proximity candidate list: only highlights a window when the cursor is near its border band
    /// (leaving the open window interior free for direct drag selection), and only highlights full screen
    /// when the cursor is against an outer screen edge.
    func borderProximityWindowCandidates(at appKitPoint: CGPoint, on screenFrame: CGRect) -> [SnapCandidate] {
        var result: [SnapCandidate] = []

        // Check topmost window containing cursor first
        if let topWin = topmostWindow(at: appKitPoint) {
            let clipped = topWin.appKitFrame.intersection(screenFrame)
            if !clipped.isNull,
               clipped.width >= 24,
               clipped.height >= 24,
               BorderProximity.isNearWindowBorder(point: appKitPoint, rect: clipped, innerBand: 24.0, outerBand: 8.0) {
                let label = topWin.title.isEmpty ? topWin.ownerName : "\(topWin.ownerName) · \(topWin.title)"
                result.append(SnapCandidate(rect: clipped, label: label, kind: .window(windowID: topWin.windowID)))
            }
        } else {
            // Cursor is outside all windows: allow snapping if within outerBand (8pt) of a visible window's outer edge
            for win in windows {
                let clipped = win.appKitFrame.intersection(screenFrame)
                guard !clipped.isNull, clipped.width >= 24, clipped.height >= 24 else { continue }
                if BorderProximity.isNearWindowBorder(point: appKitPoint, rect: clipped, innerBand: 24.0, outerBand: 8.0) {
                    let label = win.title.isEmpty ? win.ownerName : "\(win.ownerName) · \(win.title)"
                    appendIfDistinct(&result, SnapCandidate(rect: clipped, label: label, kind: .window(windowID: win.windowID)))
                    break
                }
            }
        }

        if BorderProximity.isNearScreenEdge(point: appKitPoint, screenBounds: screenFrame, edgeBand: 10.0) {
            appendIfDistinct(&result, SnapCandidate(rect: screenFrame, label: "整个屏幕", kind: .screen))
        }

        return result
    }

    /// Resolves snap hierarchy asynchronously on a dedicated background queue without ever querying systemWide AX.
    /// When `requireBorderProximity == true` (default hover), returns only elements/windows whose border band
    /// is near `appKitPoint` (returning empty `[]` in open interior space for clean freehand dragging).
    func resolveCandidates(
        at appKitPoint: CGPoint,
        on screenFrame: CGRect,
        forceWindowOnly: Bool,
        requireBorderProximity: Bool = true,
        completion: @escaping ([SnapCandidate]) -> Void
    ) {
        let baseCandidates = requireBorderProximity
            ? borderProximityWindowCandidates(at: appKitPoint, on: screenFrame)
            : windowCandidates(at: appKitPoint, on: screenFrame)

        guard enableElementSnap,
              !forceWindowOnly,
              AXIsProcessTrusted(),
              let topWin = topmostWindow(at: appKitPoint) else {
            completion(baseCandidates)
            return
        }

        requestLock.lock()
        latestRequestID += 1
        let myID = latestRequestID
        requestLock.unlock()

        let cgPoint = CoordinateSpace.appKitPointToCG(point: appKitPoint, primaryHeight: primaryHeight)
        let primaryH = self.primaryHeight
        let windowClip = topWin.appKitFrame.intersection(screenFrame)

        axQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.isCurrentRequest(myID) else { return }

            var elementCandidates = Self.queryAXHierarchy(
                pid: topWin.ownerPID,
                cgPoint: cgPoint,
                windowClip: windowClip,
                primaryHeight: primaryH,
                ownerName: topWin.ownerName
            )

            if requireBorderProximity {
                elementCandidates = elementCandidates.filter { elem in
                    // Skip container elements that essentially fill the whole window
                    let fillsWindow = abs(elem.rect.width - windowClip.width) <= 12 &&
                        abs(elem.rect.height - windowClip.height) <= 12
                    guard !fillsWindow else { return false }
                    return BorderProximity.isNearElementBorder(point: appKitPoint, rect: elem.rect)
                }
            }

            guard self.isCurrentRequest(myID) else { return }

            var merged: [SnapCandidate] = []
            for elem in elementCandidates {
                Self.appendIfDistinctStatic(&merged, elem)
            }
            for base in baseCandidates {
                Self.appendIfDistinctStatic(&merged, base)
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.isCurrentRequest(myID) else { return }
                completion(merged)
            }
        }
    }

    /// Collects visible inner UI control / panel rects (in screen-local AppKit coords) for the topmost window
    /// at `appKitPoint`, cached per `windowID`, so manual drag & resize snaps directly to bordered controls inside apps.
    func collectInnerElementRects(
        forWindowContaining appKitPoint: CGPoint,
        on screenFrame: CGRect,
        completion: @escaping ([CGRect]) -> Void
    ) {
        guard enableElementSnap,
              AXIsProcessTrusted(),
              let topWin = topmostWindow(at: appKitPoint) else {
            completion([])
            return
        }

        cacheLock.lock()
        if let cached = innerRectsCache[topWin.windowID] {
            cacheLock.unlock()
            completion(cached)
            return
        }
        cacheLock.unlock()

        let cgPoint = CoordinateSpace.appKitPointToCG(point: appKitPoint, primaryHeight: primaryHeight)
        let primaryH = self.primaryHeight
        let windowClip = topWin.appKitFrame.intersection(screenFrame)

        axQueue.async { [weak self] in
            guard let self = self else { return }
            let rects = Self.collectAXDescendantRects(
                pid: topWin.ownerPID,
                targetCGFrame: topWin.cgFrame,
                fallbackCGPoint: cgPoint,
                windowClip: windowClip,
                screenFrame: screenFrame,
                primaryHeight: primaryH
            )

            self.cacheLock.lock()
            self.innerRectsCache[topWin.windowID] = rects
            self.cacheLock.unlock()

            DispatchQueue.main.async {
                completion(rects)
            }
        }
    }

    private func isCurrentRequest(_ id: Int64) -> Bool {
        requestLock.lock()
        defer { requestLock.unlock() }
        return latestRequestID == id
    }

    private func topmostWindow(at appKitPoint: CGPoint) -> WindowSnapshot? {
        for win in windows {
            if win.appKitFrame.contains(appKitPoint) {
                return win
            }
        }
        return nil
    }

    private func rectsMatch(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance &&
            abs(a.minY - b.minY) <= tolerance &&
            abs(a.maxX - b.maxX) <= tolerance &&
            abs(a.maxY - b.maxY) <= tolerance
    }

    private func appendIfDistinct(_ list: inout [SnapCandidate], _ candidate: SnapCandidate) {
        Self.appendIfDistinctStatic(&list, candidate)
    }

    private static func appendIfDistinctStatic(_ list: inout [SnapCandidate], _ candidate: SnapCandidate) {
        for existing in list {
            if abs(existing.rect.minX - candidate.rect.minX) <= 4 &&
                abs(existing.rect.minY - candidate.rect.minY) <= 4 &&
                abs(existing.rect.width - candidate.rect.width) <= 4 &&
                abs(existing.rect.height - candidate.rect.height) <= 4 {
                return
            }
        }
        list.append(candidate)
    }

    private static func captureVisibleWindows(primaryHeight: CGFloat) -> [WindowSnapshot] {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        var snapshots: [WindowSnapshot] = []

        for info in rawList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != myPID else { continue }

            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            guard layer >= 0 && layer < 25 else { continue }

            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha > 0.05 else { continue }

            let ownerName = info[kCGWindowOwnerName as String] as? String ?? ""
            if ownerName == "Window Server" || ownerName == "Dock" || ownerName == "Control Center" {
                continue
            }

            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let cgBounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  cgBounds.width >= 24,
                  cgBounds.height >= 24 else { continue }

            let appKitFrame = CoordinateSpace.cgToAppKit(rect: cgBounds, primaryHeight: primaryHeight)
            let windowID = info[kCGWindowNumber as String] as? CGWindowID ?? 0
            let title = info[kCGWindowName as String] as? String ?? ""

            snapshots.append(
                WindowSnapshot(
                    windowID: windowID,
                    ownerPID: pid,
                    ownerName: ownerName,
                    title: title,
                    appKitFrame: appKitFrame,
                    cgFrame: cgBounds
                )
            )
        }
        return snapshots
    }

    private static func queryAXHierarchy(
        pid: pid_t,
        cgPoint: CGPoint,
        windowClip: CGRect,
        primaryHeight: CGFloat,
        ownerName: String
    ) -> [SnapCandidate] {
        guard !windowClip.isNull, windowClip.width >= 20, windowClip.height >= 20 else {
            return []
        }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.08)

        var hitElementRef: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(appElement, Float(cgPoint.x), Float(cgPoint.y), &hitElementRef)
        guard err == .success, var current = hitElementRef else {
            return []
        }

        var results: [SnapCandidate] = []
        for _ in 0..<10 {
            if let cgRect = axFrame(of: current) {
                let appKitRect = CoordinateSpace.cgToAppKit(rect: cgRect, primaryHeight: primaryHeight)
                let clipped = appKitRect.intersection(windowClip)
                if !clipped.isNull,
                   clipped.width >= 16,
                   clipped.height >= 16,
                   clipped.width <= windowClip.width + 2,
                   clipped.height <= windowClip.height + 2 {
                    let role = axStringAttribute(current, kAXRoleDescriptionAttribute)
                        ?? axStringAttribute(current, kAXRoleAttribute)
                        ?? "元素"
                    let cleanRole = role.replacingOccurrences(of: "AX", with: "")
                    let label = "\(ownerName) · \(cleanRole)"
                    appendIfDistinctStatic(&results, SnapCandidate(rect: clipped, label: label, kind: .element))
                }
            }

            var parentRef: CFTypeRef?
            let pErr = AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentRef)
            guard pErr == .success, let parent = parentRef, CFGetTypeID(parent) == AXUIElementGetTypeID() else {
                break
            }
            current = (parent as! AXUIElement)
        }

        return results
    }

    private static func collectAXDescendantRects(
        pid: pid_t,
        targetCGFrame: CGRect,
        fallbackCGPoint: CGPoint,
        windowClip: CGRect,
        screenFrame: CGRect,
        primaryHeight: CGFloat
    ) -> [CGRect] {
        guard !windowClip.isNull, windowClip.width >= 24, windowClip.height >= 24 else { return [] }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.05)

        // Find matching AXWindow root
        var rootWindow: AXUIElement?
        var winsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &winsRef) == .success,
           let axWindows = winsRef as? [AXUIElement] {
            for w in axWindows {
                if let f = axFrame(of: w),
                   abs(f.minX - targetCGFrame.minX) <= 12 &&
                    abs(f.minY - targetCGFrame.minY) <= 12 &&
                    abs(f.width - targetCGFrame.width) <= 24 {
                    rootWindow = w
                    break
                }
            }
        }

        if rootWindow == nil {
            var hitRef: AXUIElement?
            if AXUIElementCopyElementAtPosition(appElement, Float(fallbackCGPoint.x), Float(fallbackCGPoint.y), &hitRef) == .success,
               let hit = hitRef {
                var winRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(hit, kAXWindowAttribute as CFString, &winRef) == .success,
                   let w = winRef, CFGetTypeID(w) == AXUIElementGetTypeID() {
                    rootWindow = (w as! AXUIElement)
                }
            }
        }

        guard let startElem = rootWindow else { return [] }

        // Bounded BFS: max depth 5, max 160 nodes, 45ms budget
        let deadline = CFAbsoluteTimeGetCurrent() + 0.045
        var queue: [(element: AXUIElement, depth: Int)] = [(startElem, 0)]
        var head = 0
        var visited = 0
        var collected: [CGRect] = []

        while head < queue.count && visited < 160 && CFAbsoluteTimeGetCurrent() < deadline {
            let (elem, depth) = queue[head]
            head += 1
            visited += 1

            if depth > 0, let cgRect = axFrame(of: elem) {
                let appKitRect = CoordinateSpace.cgToAppKit(rect: cgRect, primaryHeight: primaryHeight)
                let clipped = appKitRect.intersection(windowClip)
                if !clipped.isNull,
                   clipped.width >= 20,
                   clipped.height >= 20,
                   clipped.width <= windowClip.width + 1,
                   clipped.height <= windowClip.height + 1 {
                    let local = clipped.offsetBy(dx: -screenFrame.origin.x, dy: -screenFrame.origin.y)
                    let isDup = collected.contains { existing in
                        abs(existing.minX - local.minX) <= 3 &&
                            abs(existing.minY - local.minY) <= 3 &&
                            abs(existing.width - local.width) <= 3 &&
                            abs(existing.height - local.height) <= 3
                    }
                    if !isDup {
                        collected.append(local)
                    }
                }
            }

            if depth < 5 {
                var childrenRef: CFTypeRef?
                let err = AXUIElementCopyAttributeValue(elem, kAXChildrenAttribute as CFString, &childrenRef)
                if err == .success, let children = childrenRef as? [AXUIElement] {
                    for child in children.prefix(32) {
                        queue.append((child, depth + 1))
                    }
                }
            }
        }

        return collected
    }

    private static func axFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
              let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size) else {
            return nil
        }
        guard size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func axStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }
}
