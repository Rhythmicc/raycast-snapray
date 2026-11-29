import AppKit
import Foundation
import SnapRayCore

let args = CommandLine.arguments

if args.contains("--help") || args.contains("-h") {
    print("""
    SnapRayHelper \(SnapRayPaths.helperVersion)
    Usage:
      SnapRayHelper --status-json         Print permission and installation status as JSON
      SnapRayHelper --capture             Start interactive screen region capture
      SnapRayHelper --edit <image-path>   Open an image for annotation & mosaic editing
      SnapRayHelper --request-permissions Trigger macOS Screen Recording & Accessibility prompts
    URL Scheme:
      snapray://capture
      snapray://edit?path=<url-encoded-path>
      snapray://refresh-status
      snapray://request-permissions
      snapray://quit
    """)
    exit(0)
}

if args.contains("--status-json") {
    let status = AppDelegate.currentStatus()
    try? status.save()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(status), let json = String(data: data, encoding: .utf8) {
        print(json)
        exit(0)
    } else {
        fputs("{\"error\":\"Failed to encode status\"}\n", stderr)
        exit(1)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
