import AppKit
import SnapRayCore
import SwiftUI

/// `NSHostingView` subclass that accepts first-mouse clicks and disables implicit window-drag
/// hijacking so style/tool buttons inside a non-activating floating toolbar click cleanly every time.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}

final class ToolbarViewModel: ObservableObject {
    @Published var isAnnotating: Bool = false
    @Published var allowRecord: Bool = true
    @Published var allowRoundedCorners: Bool = true
    @Published var roundedCornersEnabled: Bool = false
    @Published var cornerRadius: CGFloat = RoundedCornerMask.defaultMacOSWindowRadius()

    @Published var activeTool: AnnotationTool = .rectangle
    @Published var activeColor: RGBAColor = .red
    @Published var lineWidth: CGFloat = 4.0
    @Published var arrowStyle: ArrowStyle = .filled
    @Published var fontSize: CGFloat = 20.0
    @Published var stepRadius: CGFloat = 15.0
    @Published var mosaicStyle: MosaicStyle = .pixelate
    @Published var mosaicShape: MosaicShape = .rect
    @Published var mosaicIntensity: CGFloat = 14.0
    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false
    @Published var hasSelection: Bool = false

    var onEnterEdit: (() -> Void)?
    var onStartRecord: (() -> Void)?
    var onToggleRoundedCorners: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: ((Bool) -> Void)? // Bool = saveAs
    var onCancel: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onDeleteSelected: (() -> Void)?
    var onToolChanged: (() -> Void)?
    var onStepRadiusChanged: ((CGFloat) -> Void)?
}

struct FloatingToolbarView: View {
    @ObservedObject var vm: ToolbarViewModel

    private let cornerRadius: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if vm.isAnnotating {
                annotationToolRow
                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 1)
                contextualPropertyRow
                    .frame(minHeight: 26, alignment: .leading)
            } else {
                primaryActionRow
            }
        }
        .frame(minWidth: vm.isAnnotating ? 530 : nil, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow, cornerRadius: cornerRadius)
        )
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .fixedSize()
    }

    // MARK: - Primary Action Bar (Region Selected)

    private var primaryActionRow: some View {
        HStack(spacing: 4) {
            ActionBarButton(icon: "pencil.tip.crop.circle", label: "编辑", shortcut: "E") {
                vm.onEnterEdit?()
            }
            if vm.allowRecord {
                ActionBarButton(icon: "record.circle", label: "录制", shortcut: "R", iconColor: Color(red: 1.0, green: 0.33, blue: 0.35)) {
                    vm.onStartRecord?()
                }
            }
            if vm.allowRoundedCorners {
                ActionBarButton(
                    icon: vm.roundedCornersEnabled ? "app.fill" : "app",
                    label: "圆角",
                    shortcut: "C",
                    iconColor: vm.roundedCornersEnabled ? Color(red: 0.35, green: 0.85, blue: 1.0) : .white.opacity(0.82),
                    isHighlighted: vm.roundedCornersEnabled
                ) {
                    vm.onToggleRoundedCorners?()
                }
            }
            toolbarDivider
            ActionBarButton(icon: "square.and.arrow.down", label: "保存", shortcut: "⌘S") {
                let shiftHeld = NSEvent.modifierFlags.contains(.shift)
                vm.onSave?(shiftHeld)
            }
            ActionBarButton(icon: "doc.on.doc.fill", label: "复制", shortcut: "⌘C", isPrimary: true) {
                vm.onCopy?()
            }
            ActionBarButton(icon: "xmark", label: nil, shortcut: "Esc") {
                vm.onCancel?()
            }
        }
    }

    // MARK: - Annotation Mode Row 1 (Tools + Actions)

    private var annotationToolRow: some View {
        HStack(spacing: 3) {
            ToolIconButton(icon: "rectangle", tip: "矩形 (1)", selected: vm.activeTool == .rectangle) {
                vm.activeTool = .rectangle
                vm.onToolChanged?()
            }
            ToolIconButton(icon: "circle", tip: "椭圆 (2)", selected: vm.activeTool == .ellipse) {
                vm.activeTool = .ellipse
                vm.onToolChanged?()
            }
            ToolIconButton(icon: "arrow.up.right", tip: "箭头 (3)", selected: vm.activeTool == .arrow) {
                vm.activeTool = .arrow
                vm.onToolChanged?()
            }
            ToolIconButton(icon: "line.diagonal", tip: "直线 (4)", selected: vm.activeTool == .line) {
                vm.activeTool = .line
                vm.onToolChanged?()
            }
            ToolIconButton(icon: "scribble.variable", tip: "画笔 (5)", selected: vm.activeTool == .pen) {
                vm.activeTool = .pen
                vm.onToolChanged?()
            }
            ToolIconButton(icon: "highlighter", tip: "高亮 (6)", selected: vm.activeTool == .highlighter) {
                vm.activeTool = .highlighter
                vm.onToolChanged?()
            }
            ToolIconButton(icon: "textformat", tip: "文字 (7)", selected: vm.activeTool == .text) {
                vm.activeTool = .text
                vm.onToolChanged?()
            }
            ToolIconButton(icon: "1.circle.fill", tip: "序号 (8)", selected: vm.activeTool == .stepNumber) {
                vm.activeTool = .stepNumber
                vm.onToolChanged?()
            }
            ToolIconButton(icon: "checkerboard.rectangle", tip: "打码 (M)", selected: vm.activeTool == .mosaic, accentHighlight: true) {
                vm.activeTool = .mosaic
                vm.onToolChanged?()
            }
            ToolIconButton(icon: "cursorarrow", tip: "选择移动 (V)", selected: vm.activeTool == .select) {
                vm.activeTool = .select
                vm.onToolChanged?()
            }

            toolbarDivider

            IconOnlyButton(icon: "arrow.uturn.backward", tip: "撤销 (⌘Z)", disabled: !vm.canUndo) {
                vm.onUndo?()
            }
            IconOnlyButton(icon: "arrow.uturn.forward", tip: "重做 (⇧⌘Z)", disabled: !vm.canRedo) {
                vm.onRedo?()
            }
            if vm.hasSelection {
                IconOnlyButton(icon: "trash", tip: "删除选中 (⌫)", disabled: false) {
                    vm.onDeleteSelected?()
                }
            }
            if vm.allowRoundedCorners {
                IconOnlyButton(
                    icon: vm.roundedCornersEnabled ? "app.fill" : "app",
                    tip: vm.roundedCornersEnabled ? "已开启 macOS 圆角裁切 (C 关闭)" : "开启 macOS 圆角裁切 (C)",
                    disabled: false,
                    highlighted: vm.roundedCornersEnabled
                ) {
                    vm.onToggleRoundedCorners?()
                }
            }

            Spacer(minLength: 4)
            toolbarDivider

            ActionBarButton(icon: "square.and.arrow.down", label: "保存", shortcut: "⌘S") {
                let shiftHeld = NSEvent.modifierFlags.contains(.shift)
                vm.onSave?(shiftHeld)
            }
            ActionBarButton(icon: "doc.on.doc.fill", label: "复制", shortcut: "⌘C", isPrimary: true) {
                vm.onCopy?()
            }
            ActionBarButton(icon: "xmark", label: nil, shortcut: "Esc") {
                vm.onCancel?()
            }
        }
    }

    // MARK: - Annotation Mode Row 2 (Contextual Properties)

    private var contextualPropertyRow: some View {
        HStack(spacing: 8) {
            if vm.activeTool == .mosaic {
                HStack(spacing: 2) {
                    SegmentPillButton(title: "马赛克", selected: vm.mosaicStyle == .pixelate) {
                        vm.mosaicStyle = .pixelate
                        vm.onToolChanged?()
                    }
                    SegmentPillButton(title: "模糊", selected: vm.mosaicStyle == .blur) {
                        vm.mosaicStyle = .blur
                        vm.onToolChanged?()
                    }
                    SegmentPillButton(title: "遮挡", selected: vm.mosaicStyle == .solid) {
                        vm.mosaicStyle = .solid
                        vm.onToolChanged?()
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                HStack(spacing: 2) {
                    SegmentPillButton(title: "框选", icon: "rectangle.dashed", selected: vm.mosaicShape == .rect) {
                        vm.mosaicShape = .rect
                        vm.onToolChanged?()
                    }
                    SegmentPillButton(title: "涂抹", icon: "paintbrush.pointed", selected: vm.mosaicShape == .brush) {
                        vm.mosaicShape = .brush
                        vm.onToolChanged?()
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                if vm.mosaicStyle == .solid {
                    colorSwatchStrip
                } else {
                    HStack(spacing: 6) {
                        Text("强度")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.75))
                        Slider(value: $vm.mosaicIntensity, in: 6...32, step: 2)
                            .frame(width: 92)
                            .controlSize(.small)
                        if vm.mosaicShape == .brush {
                            strokePresetStrip
                        }
                    }
                }
            } else if vm.activeTool == .arrow {
                HStack(spacing: 2) {
                    SegmentPillButton(title: "经典", selected: vm.arrowStyle == .filled) {
                        vm.arrowStyle = .filled
                        vm.onToolChanged?()
                    }
                    SegmentPillButton(title: "锥形", selected: vm.arrowStyle == .tapered) {
                        vm.arrowStyle = .tapered
                        vm.onToolChanged?()
                    }
                    SegmentPillButton(title: "线条", selected: vm.arrowStyle == .open) {
                        vm.arrowStyle = .open
                        vm.onToolChanged?()
                    }
                    SegmentPillButton(title: "双向", selected: vm.arrowStyle == .doubleHeaded) {
                        vm.arrowStyle = .doubleHeaded
                        vm.onToolChanged?()
                    }
                    SegmentPillButton(title: "虚线", selected: vm.arrowStyle == .dashed) {
                        vm.arrowStyle = .dashed
                        vm.onToolChanged?()
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                toolbarDivider
                colorSwatchStrip
                toolbarDivider
                strokePresetStrip
            } else if vm.activeTool == .text {
                colorSwatchStrip
                toolbarDivider
                HStack(spacing: 4) {
                    ForEach([14.0, 18.0, 24.0, 32.0], id: \.self) { size in
                        SegmentPillButton(title: "\(Int(size))", selected: abs(vm.fontSize - size) < 0.5) {
                            vm.fontSize = size
                            vm.onToolChanged?()
                        }
                    }
                }
            } else if vm.activeTool == .stepNumber {
                colorSwatchStrip
                toolbarDivider
                HStack(spacing: 3) {
                    ForEach([("S", 11.0), ("M", 15.0), ("L", 20.0), ("XL", 26.0)], id: \.0) { label, rad in
                        SegmentPillButton(title: label, selected: abs(vm.stepRadius - rad) < 1.5) {
                            vm.stepRadius = rad
                            vm.onStepRadiusChanged?(rad)
                        }
                        .help("序号尺寸 \(label) (直径 \(Int(rad * 2))pt)")
                    }
                }
                HStack(spacing: 5) {
                    Slider(
                        value: Binding(
                            get: { vm.stepRadius },
                            set: { newVal in
                                vm.stepRadius = newVal
                                vm.onStepRadiusChanged?(newVal)
                            }
                        ),
                        in: 10...34,
                        step: 1
                    )
                    .frame(width: 84)
                    .controlSize(.small)
                    Text("\(Int(round(vm.stepRadius * 2)))pt")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.75))
                        .frame(width: 32, alignment: .trailing)
                }
            } else if vm.activeTool == .select {
                Text("拖拽已有标注移动 · 选中序号可按 [ ] 调大小 · Delete 删除 · ⌘Z 撤销")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
            } else {
                colorSwatchStrip
                toolbarDivider
                strokePresetStrip
            }
        }
    }

    private var colorSwatchStrip: some View {
        HStack(spacing: 2) {
            ForEach(RGBAColor.presets, id: \.self) { color in
                ColorSwatchButton(color: color, isSelected: vm.activeColor == color) {
                    vm.activeColor = color
                    vm.onToolChanged?()
                }
            }
        }
    }

    private var strokePresetStrip: some View {
        HStack(spacing: 3) {
            ForEach([(2.0, 5.0), (4.0, 8.0), (7.0, 11.0)], id: \.0) { width, dot in
                StrokePresetButton(dotSize: dot, isSelected: abs(vm.lineWidth - width) < 0.5) {
                    vm.lineWidth = width
                    vm.onToolChanged?()
                }
            }
        }
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 2)
    }
}

// MARK: - Full-Hit-Area Interactive Toolbar Buttons

private struct ToolIconButton: View {
    let icon: String
    let tip: String
    let selected: Bool
    var accentHighlight: Bool = false
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(
                    selected
                        ? .white
                        : (accentHighlight ? Color(red: 0.45, green: 0.85, blue: 1.0) : .white.opacity(0.86))
                )
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            selected
                                ? Color.accentColor
                                : Color.white.opacity(hovered ? 0.14 : 0.001)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(tip)
    }
}

private struct SegmentPillButton: View {
    let title: String
    var icon: String? = nil
    let selected: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(selected ? .white : .white.opacity(hovered ? 0.96 : 0.78))
            .padding(.horizontal, 7.5)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                        selected
                            ? Color.accentColor
                            : Color.white.opacity(hovered ? 0.14 : 0.001)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct ColorSwatchButton: View {
    let color: RGBAColor
    let isSelected: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color(red: color.r, green: color.g, blue: color.b))
                    .frame(width: 15, height: 15)
                    .overlay(
                        Circle()
                            .stroke(
                                isSelected ? Color.white : Color.white.opacity(hovered ? 0.7 : 0.25),
                                lineWidth: isSelected ? 2.2 : 1
                            )
                    )
                    .scaleEffect(isSelected ? 1.12 : (hovered ? 1.08 : 1.0))
            }
            .frame(width: 22, height: 22)
            .background(Color.white.opacity(0.001))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct StrokePresetButton: View {
    let dotSize: CGFloat
    let isSelected: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.24)
                            : Color.white.opacity(hovered ? 0.12 : 0.001)
                    )
                Circle()
                    .fill(isSelected ? Color.white : Color.white.opacity(hovered ? 0.92 : 0.68))
                    .frame(width: dotSize, height: dotSize)
            }
            .frame(width: 26, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct ActionBarButton: View {
    let icon: String
    let label: String?
    let shortcut: String
    var iconColor: Color = .white
    var isPrimary: Bool = false
    var isHighlighted: Bool = false
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(isPrimary ? .white : iconColor)
                if let label = label {
                    Text(label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, label == nil ? 8 : 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isPrimary
                            ? Color.accentColor.opacity(hovered ? 1.0 : 0.88)
                            : (isHighlighted
                                ? Color.accentColor.opacity(hovered ? 0.42 : 0.30)
                                : Color.white.opacity(hovered ? 0.16 : 0.001))
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label != nil ? "\(label!) (\(shortcut))" : shortcut)
    }
}

private struct IconOnlyButton: View {
    let icon: String
    let tip: String
    let disabled: Bool
    var highlighted: Bool = false
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(
                    disabled
                        ? .white.opacity(0.3)
                        : (highlighted ? Color(red: 0.35, green: 0.85, blue: 1.0) : .white.opacity(0.88))
                )
                .frame(width: 26, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            highlighted
                                ? Color.accentColor.opacity(0.28)
                                : (!disabled && hovered ? Color.white.opacity(0.14) : Color.white.opacity(0.001))
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovered = $0 }
        .help(tip)
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    var cornerRadius: CGFloat = 12

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.maskImage = Self.roundedMaskImage(cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.layer?.cornerRadius = cornerRadius
        nsView.maskImage = Self.roundedMaskImage(cornerRadius: cornerRadius)
    }

    /// Generates a 9-slice stretchable continuous-squircle mask image so WindowServer's
    /// behind-window blur layer never bleeds discolored squares outside the rounded corners.
    private static func roundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let r = max(1, cornerRadius)
        let edge = r * 2 + 2
        let size = NSSize(width: edge, height: edge)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let path = RoundedCornerMask.continuousPath(in: rect, cornerRadius: r)
            ctx.addPath(path)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }
}
