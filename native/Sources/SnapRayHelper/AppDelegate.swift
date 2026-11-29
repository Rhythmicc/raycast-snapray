import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import SnapRayCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var handledURLOnLaunch = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        SnapRayPaths.ensureSupportDirectoriesExist()
        writeLiveStatusAsync(terminateIfUnprivileged: false)

        let args = CommandLine.arguments
        if args.contains("--capture") {
            DispatchQueue.main.async {
                CaptureCoordinator.shared.startCapture()
            }
        } else if let idx = args.firstIndex(of: "--edit"), idx + 1 < args.count {
            let path = args[idx + 1]
            DispatchQueue.main.async {
                CaptureCoordinator.shared.openForReEdit(path: path)
            }
        } else if args.contains("--request-permissions") {
            requestAllPermissions()
        } else if args.contains("--refresh-status") {
            writeLiveStatusAsync(terminateIfUnprivileged: true)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        handledURLOnLaunch = true
        for url in urls {
            handleCustomURL(url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep accessory helper alive once authorized so subsequent hotkey triggers respond instantly (<20ms)
        false
    }

    private func handleCustomURL(_ url: URL) {
        guard url.scheme?.lowercased() == "snapray" else { return }
        let action = (url.host ?? "").lowercased()
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)

        switch action {
        case "capture":
            DispatchQueue.main.async {
                CaptureCoordinator.shared.startCapture()
            }

        case "edit":
            if let path = components?.queryItems?.first(where: { $0.name == "path" })?.value, !path.isEmpty {
                DispatchQueue.main.async {
                    CaptureCoordinator.shared.openForReEdit(path: path)
                }
            }

        case "refresh-status":
            writeLiveStatusAsync(terminateIfUnprivileged: true)

        case "request-permissions":
            requestAllPermissions()

        case "reset-permissions":
            ScreenSnapshotService.resetOwnTCCPermission(service: "ScreenCapture")
            ScreenSnapshotService.resetOwnTCCPermission(service: "Accessibility")
            _ = CGRequestScreenCaptureAccess()
            if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(settings)
            }
            NSApp.terminate(nil)

        case "quit":
            NSApp.terminate(nil)

        default:
            break
        }
    }

    private func writeLiveStatusAsync(terminateIfUnprivileged: Bool) {
        Task {
            let liveScreen = await ScreenSnapshotService.checkLiveScreenRecordingAccess()
            let status = HelperStatus(
                screenRecording: liveScreen,
                accessibility: AXIsProcessTrusted(),
                appPath: Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.bundlePath : SnapRayPaths.helperAppURL.path,
                version: SnapRayPaths.helperVersion
            )
            try? status.save()
            if terminateIfUnprivileged && !liveScreen {
                await MainActor.run {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func requestAllPermissions() {
        _ = CGRequestScreenCaptureAccess()
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        writeLiveStatusAsync(terminateIfUnprivileged: true)
    }

    static func currentStatus() -> HelperStatus {
        HelperStatus(
            screenRecording: CGPreflightScreenCaptureAccess(),
            accessibility: AXIsProcessTrusted(),
            appPath: Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.bundlePath : SnapRayPaths.helperAppURL.path,
            version: SnapRayPaths.helperVersion
        )
    }
}
