import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import SnapRayCore

struct DisplaySnapshot {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let scDisplay: SCDisplay
    let image: CGImage
    let backingScale: CGFloat
    let frame: CGRect
    let scWindowsByID: [CGWindowID: SCWindow]
}

enum ScreenSnapshotError: LocalizedError {
    case permissionDenied
    case noDisplaysAvailable
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未授予「屏幕录制」权限。请在系统设置 -> 隐私与安全性 -> 屏幕与系统音频录制 中允许 SnapRayHelper。"
        case .noDisplaysAvailable:
            return "未检测到可截取的显示器。"
        case .captureFailed(let detail):
            return "截屏失败：\(detail)"
        }
    }
}

enum ScreenSnapshotService {
    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    @MainActor
    static func captureAllDisplays() async throws -> [DisplaySnapshot] {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            let nsErr = error as NSError
            let desc = error.localizedDescription.lowercased()
            let isTCC = !CGPreflightScreenCaptureAccess()
                || nsErr.code == -3801
                || desc.contains("declined")
                || desc.contains("permission")
                || desc.contains("authorized")
                || desc.contains("tcc")
            if isTCC {
                CGRequestScreenCaptureAccess()
                throw ScreenSnapshotError.permissionDenied
            }
            throw ScreenSnapshotError.captureFailed(error.localizedDescription)
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == myPID }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { throw ScreenSnapshotError.noDisplaysAvailable }

        var displayByID: [CGDirectDisplayID: SCDisplay] = [:]
        for d in content.displays {
            displayByID[d.displayID] = d
        }

        var windowsByID: [CGWindowID: SCWindow] = [:]
        for w in content.windows where w.owningApplication?.processID != myPID {
            windowsByID[w.windowID] = w
        }

        var snapshots: [DisplaySnapshot] = []
        for screen in screens {
            guard let id = displayID(for: screen),
                  let scDisplay = displayByID[id] else { continue }

            let scale = max(1.0, screen.backingScaleFactor)
            let filter = SCContentFilter(
                display: scDisplay,
                excludingApplications: excludedApps,
                exceptingWindows: []
            )
            let config = SCStreamConfiguration()
            config.width = max(2, Int(round(screen.frame.width * scale)))
            config.height = max(2, Int(round(screen.frame.height * scale)))
            config.showsCursor = false
            config.scalesToFit = false

            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
            snapshots.append(
                DisplaySnapshot(
                    screen: screen,
                    displayID: id,
                    scDisplay: scDisplay,
                    image: cgImage,
                    backingScale: scale,
                    frame: screen.frame,
                    scWindowsByID: windowsByID
                )
            )
        }

        guard !snapshots.isEmpty else {
            throw ScreenSnapshotError.noDisplaysAvailable
        }
        return snapshots
    }

    /// Captures the single target window via ScreenCaptureKit (`ignoreShadowsSingleWindow = true`)
    /// to measure its true macOS corner radius directly from its alpha silhouette.
    static func detectWindowCornerRadius(
        for windowID: CGWindowID,
        scWindowsByID: [CGWindowID: SCWindow],
        backingScale: CGFloat
    ) async -> CGFloat? {
        guard let scWin = scWindowsByID[windowID],
              scWin.frame.width >= 32,
              scWin.frame.height >= 32 else {
            return nil
        }

        let scale = max(1.0, backingScale)
        let filter = SCContentFilter(desktopIndependentWindow: scWin)
        let config = SCStreamConfiguration()
        config.width = max(2, Int(round(scWin.frame.width * scale)))
        config.height = max(2, Int(round(scWin.frame.height * scale)))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true

        guard let winImage = try? await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        ) else {
            return nil
        }

        return RoundedCornerMask.measureCornerRadiusFromAlpha(cgImage: winImage, backingScale: scale)
    }

    /// Crops a display's full frozen `CGImage` using a selection rect in **AppKit view-local coordinates**
    /// (origin at bottom-left of that display, size `screenSize`).
    static func cropImage(
        _ fullImage: CGImage,
        selectionInViewPoints: CGRect,
        screenSize: CGSize
    ) -> CGImage? {
        guard screenSize.width > 0, screenSize.height > 0 else { return nil }
        let std = selectionInViewPoints.standardized
        guard std.width >= 1, std.height >= 1 else { return nil }

        let scaleX = CGFloat(fullImage.width) / screenSize.width
        let scaleY = CGFloat(fullImage.height) / screenSize.height

        // CGImage.cropping(to:) uses top-left pixel coordinates!
        let cgX = max(0, min(CGFloat(fullImage.width - 1), floor(std.minX * scaleX)))
        let cgY = max(0, min(CGFloat(fullImage.height - 1), floor((screenSize.height - std.maxY) * scaleY)))
        let cgW = max(1, min(CGFloat(fullImage.width) - cgX, round(std.width * scaleX)))
        let cgH = max(1, min(CGFloat(fullImage.height) - cgY, round(std.height * scaleY)))

        let cropRect = CGRect(x: cgX, y: cgY, width: cgW, height: cgH).integral
        return fullImage.cropping(to: cropRect)
    }

    /// Performs an authoritative live ScreenCaptureKit check instead of relying solely on cached `CGPreflightScreenCaptureAccess()`.
    static func checkLiveScreenRecordingAccess() async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return !content.displays.isEmpty
        } catch {
            return false
        }
    }

    static func resetOwnTCCPermission(service: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = ["reset", service, SnapRayPaths.bundleIdentifier]
        try? task.run()
        task.waitUntilExit()
    }

    @MainActor
    static func presentPermissionAlert(title: String, message: String, settingsURL: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = """
        \(message)

        如果系统设置中已勾选 SnapRayHelper 但仍提示无权限，通常是因为重编后签名变化导致 macOS 权限缓存失效。请点击「重置旧权限记录并打开设置」重新勾选，助手会自动重启以立即生效。
        """
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "重置旧权限记录并打开设置")
        alert.addButton(withTitle: "取消")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn, let url = URL(string: settingsURL) {
            NSWorkspace.shared.open(url)
        } else if response == .alertSecondButtonReturn {
            resetOwnTCCPermission(service: "ScreenCapture")
            _ = CGRequestScreenCaptureAccess()
            if let url = URL(string: settingsURL) {
                NSWorkspace.shared.open(url)
            }
        }
        // Always terminate an unprivileged helper process so the next trigger starts fresh and picks up newly granted macOS TCC permissions!
        NSApp.terminate(nil)
    }
}
