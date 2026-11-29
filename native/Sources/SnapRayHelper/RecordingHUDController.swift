import AppKit
import SnapRayCore
import SwiftUI

final class RecordingHUDViewModel: ObservableObject {
    @Published var elapsedSeconds: Int = 0
    @Published var pulseOn: Bool = true
    let resolutionText: String
    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?

    init(resolutionText: String) {
        self.resolutionText = resolutionText
    }

    var formattedTime: String {
        let mins = elapsedSeconds / 60
        let secs = elapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

@MainActor
final class RecordingHUDController {
    private var borderPanel: NSPanel?
    private var controlPanel: NSPanel?
    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var startDate: Date = Date()
    private var viewModel: RecordingHUDViewModel?

    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?

    @MainActor
    func show(selectionGlobalAppKitRect: CGRect, screen: NSScreen) {
        hide()
        startDate = Date()

        // 1. Click-through dashed red recording border slightly outside selection
        let borderRect = selectionGlobalAppKitRect.insetBy(dx: -3, dy: -3)
        let bPanel = NSPanel(
            contentRect: borderRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        bPanel.level = .statusBar
        bPanel.isOpaque = false
        bPanel.backgroundColor = .clear
        bPanel.hasShadow = false
        bPanel.ignoresMouseEvents = true
        bPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        bPanel.contentView = RecordingBorderView(frame: CGRect(origin: .zero, size: borderRect.size))
        bPanel.orderFrontRegardless()
        self.borderPanel = bPanel

        // 2. Draggable floating control pill
        let resText = "\(Int(round(selectionGlobalAppKitRect.width))) × \(Int(round(selectionGlobalAppKitRect.height)))"
        let vm = RecordingHUDViewModel(resolutionText: resText)
        vm.onStop = { [weak self] in self?.onStop?() }
        vm.onCancel = { [weak self] in self?.onCancel?() }
        self.viewModel = vm

        let hosting = NSHostingView(rootView: RecordingControlPillView(vm: vm))
        hosting.layoutSubtreeIfNeeded()
        let pillSize = hosting.fittingSize
        let origin = CoordinateSpace.clampPopoverOrigin(
            preferredBottomRightOf: selectionGlobalAppKitRect,
            popoverSize: pillSize,
            screenBounds: screen.visibleFrame,
            margin: 14
        )

        let cPanel = NSPanel(
            contentRect: CGRect(origin: origin, size: pillSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        cPanel.level = .statusBar
        cPanel.isOpaque = false
        cPanel.backgroundColor = .clear
        cPanel.hasShadow = true
        cPanel.isMovableByWindowBackground = true
        cPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        cPanel.contentView = hosting
        cPanel.orderFrontRegardless()
        self.controlPanel = cPanel

        // 3. Temporary Menu Bar status item for stopping from any Space
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "● 00:00"
        item.button?.contentTintColor = .systemRed
        let menu = NSMenu()
        let stopItem = NSMenuItem(title: "停止录制并保存 MP4", action: #selector(menuStopClicked), keyEquivalent: "")
        stopItem.target = self
        menu.addItem(stopItem)
        let cancelItem = NSMenuItem(title: "取消并丢弃录制", action: #selector(menuCancelClicked), keyEquivalent: "")
        cancelItem.target = self
        menu.addItem(cancelItem)
        item.menu = menu
        self.statusItem = item

        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, let vm = self.viewModel else { return }
                let elapsed = Int(Date().timeIntervalSince(self.startDate))
                vm.elapsedSeconds = elapsed
                vm.pulseOn.toggle()
                self.statusItem?.button?.title = "● \(vm.formattedTime)"
            }
        }
    }

    @MainActor
    func hide() {
        timer?.invalidate()
        timer = nil
        borderPanel?.close()
        borderPanel = nil
        controlPanel?.close()
        controlPanel = nil
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        viewModel = nil
    }

    @objc private func menuStopClicked() {
        onStop?()
    }

    @objc private func menuCancelClicked() {
        onCancel?()
    }
}

private final class RecordingBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let insetRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        ctx.setStrokeColor(CGColor(red: 1.0, green: 0.25, blue: 0.28, alpha: 0.92))
        ctx.setLineWidth(2.0)
        ctx.setLineDash(phase: 0, lengths: [7, 5])
        ctx.stroke(insetRect)
    }
}

private struct RecordingControlPillView: View {
    @ObservedObject var vm: RecordingHUDViewModel

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(red: 1.0, green: 0.26, blue: 0.28))
                    .frame(width: 9, height: 9)
                    .opacity(vm.pulseOn ? 1.0 : 0.35)
                Text(vm.formattedTime)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
            }

            Text(vm.resolutionText)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(.white.opacity(0.65))

            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 1, height: 16)

            Button {
                vm.onStop?()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10))
                    Text("停止保存")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(red: 0.92, green: 0.22, blue: 0.26))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                vm.onCancel?()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("取消录制")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow, cornerRadius: 12)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
        )
        .fixedSize()
    }
}
