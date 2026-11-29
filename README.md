<p align="center">
  <img src="assets/extension-icon.png" width="112" height="112" alt="SnapRay Icon" />
</p>

<h1 align="center">SnapRay</h1>

<p align="center">
  <strong>A fast macOS Raycast extension for region capture with border auto-snap, native continuous rounded corners, in-place annotation &amp; mosaic redaction, and ScreenCaptureKit MP4 recording.</strong>
</p>

<p align="center">
  一款面向 macOS 的 Raycast 截屏、原地标注打码与区域 MP4 录屏插件，由 TypeScript Raycast 扩展与原生 Swift 助手应用 <code>SnapRayHelper.app</code> 驱动。
</p>

---

## Features / 核心特性

- **Smart Border Auto-Snap / 智能边框贴合**
  - **Free-Drag by Default**: Moving in open window interiors displays a clean crosshair for instant custom dragging without blocking your view.
  - **Border-Proximity Window & UI Element Snap**: Approaching any window border (or pressing `Space` / `Tab`) highlights the window or inner UI control (`AXUIElement`) for one-click capture.
  - **Dual-Layer Manual Drag Snapping**: Dragging or resizing magnetically snaps to top-level windows, inner `AXUIElement` controls, **and** native Retina pixel borders (even subtle 1px hairlines on rounded cards/chat bubbles in Electron & web apps). Hold `⌘` to bypass snapping for 1px manual precision.
- **Native macOS Continuous Rounded Corners / 原生 macOS 连续圆角裁切**
  - Window and full-screen captures automatically apply Apple's continuous squircle rounded corners with transparent PNG/clipboard outer corners.
  - Window captures asynchronously measure each window's real alpha corner radius via `ScreenCaptureKit` (falling back to OS-appropriate continuous radius), with a one-click **`圆角` (`C`)** toggle on the toolbar.
- **In-Place Annotation & Irreversible Mosaic Redaction / 选区原地标注与打码**
  - **Drawing Tools**: Rectangle (`1`), Ellipse (`2`), **5 Arrow Styles** (`3`: Filled / Tapered / Open / Double-Headed / Dashed), Line (`4`), Freehand Pen (`5`), Highlighter (`6`), Inline Text (`7`), **Resizable Step Numbers** (`8`: `S/M/L/XL`, slider, scroll wheel, `[` / `]`, live cursor preview), Move/Select (`V`), Undo (`⌘Z`) / Redo (`⇧⌘Z`).
  - **Mosaic / Redaction (`M`)**: Pixelate (`CIPixellate`), Gaussian Blur (`CIGaussianBlur`), and Solid Color Block — supporting both **box redaction** and **freehand brush redaction** with adjustable intensity, permanently baked at Retina resolution on export.
- **Native MP4 Region Recording / 原生区域录屏**
  - Powered by `ScreenCaptureKit` (`SCStream`) + `AVAssetWriter` (H.264 MP4, 30/60 FPS, even pixel dimensions).
  - Automatically excludes SnapRay's own dashed border and floating control pill from the recording; includes a temporary menu bar stop item for stopping from any Space.
- **Raycast History & Permissions Setup / 历史记录与权限管理**
  - **Capture History**: Browse recent screenshots and MP4 recordings in a Raycast Grid — copy, re-open for annotation/mosaic editing, reveal in Finder, or delete.
  - **Permissions & Setup**: Live macOS Screen Recording & Accessibility permission checks, direct System Settings shortcuts, and one-click stale TCC cache reset.

---

## Requirements / 环境要求

- **Pre-built GitHub Releases (Recommended / 推荐)**: **macOS 14.0+** & **Raycast** only (no Xcode, Swift, or Node.js required / 无需安装 Xcode、Swift 或 Node.js).
- **Building from Source / 仅源码构建需要**: Xcode Command Line Tools (`swift` 5.9+) & Node.js 20+.

---

## Installation / 安装与使用

### 1. 发给你的 AI Agent 一键安装（推荐 · 复制即用）

直接把下面这段提示词复制发给你的 Coding Agent（如 Antigravity、Claude Code、Codex、Cursor），静待完成即可：

```text
请帮我安装 GitHub 仓库 https://github.com/Rhythmicc/raycast-snapray 的 Raycast 截屏插件 SnapRay：
1. 优先通过该仓库的 scripts/install-release.sh 下载并安装最新 GitHub Release 预编译包（Universal SnapRayHelper.app + 已编译的 Raycast 扩展），校验 SHA-256 哈希；若网络受限或 Release 下载失败，再回退到克隆仓库本地构建。
2. 确认 ~/Library/Application Support/SnapRay/SnapRayHelper.app 已正确签名且注册了 snapray:// URL Scheme，同时确认 Raycast 扩展已安装到 ~/.config/raycast/extensions/snapray。
3. 安装完成后，汇报结果并一步步指导我在 Raycast 绑定全局快捷键以及开启 macOS 屏幕录制和辅助功能权限。
```

<details>
<summary>English Agent Prompt (Click to expand)</summary>

```text
Please install the SnapRay Raycast extension from https://github.com/Rhythmicc/raycast-snapray on my Mac:
1. Run scripts/install-release.sh from that repository to download and install the latest prebuilt GitHub Release (Universal SnapRayHelper.app + compiled Raycast extension) with SHA-256 verification; fall back to cloning and building from source only if the release download fails.
2. Verify ~/Library/Application Support/SnapRay/SnapRayHelper.app is properly signed and registered for snapray://, and confirm the Raycast extension is installed in ~/.config/raycast/extensions/snapray.
3. Report the installation status and guide me step by step to bind a Raycast hotkey and grant macOS Screen Recording & Accessibility permissions.
```

</details>

### 2. 免构建一键安装（GitHub Releases · 无需 Xcode / Node.js）

直接从最新 [GitHub Releases](https://github.com/Rhythmicc/raycast-snapray/releases/latest) 安装通用二进制（支持 Apple Silicon & Intel Mac）：

```bash
curl -fsSL https://raw.githubusercontent.com/Rhythmicc/raycast-snapray/main/scripts/install-release.sh | bash
```

也可以在 [Releases 页面](https://github.com/Rhythmicc/raycast-snapray/releases/latest)手动下载预编译压缩包：
- `SnapRayHelper-<version>-macos-universal.zip` → 解压 `SnapRayHelper.app` 到 `~/Library/Application Support/SnapRay/`
- `SnapRay-<version>-raycast-extension.zip` → 解压 `snapray/` 到 `~/.config/raycast/extensions/`

> 如果安装后 Raycast 根搜索未立即显示 SnapRay，退出并重新打开 Raycast 即可自动加载。

### 3. 从源码构建（开发者选项）

```bash
git clone https://github.com/Rhythmicc/raycast-snapray.git
cd raycast-snapray
npm install
npm run dev
```

或执行 `npm run build` 后在 Raycast 中运行 **Import Extension** 选择仓库目录。

---

## Post-Install Setup / 安装后配置

### 1. Bind a Global Hotkey / 绑定全局快捷键

Open **Raycast Settings → Extensions → SnapRay → Capture Region** and record your preferred global shortcut (e.g., `⌥⌘A` or `⇧⌘A`).

### 2. Grant macOS Permissions / 授予系统权限

Open **SnapRay → Permissions & Setup** in Raycast:
- **Screen Recording (Required / 必选)**: Needed for frozen screenshots, window border snapping, and MP4 recording.
- **Accessibility (Recommended / 推荐)**: Enables UI control / sub-element snapping inside windows (window & pixel visual snapping still work without it).

#### Tip: Preserving Permissions Across Local Rebuilds / 本地重编免重复授权

Because macOS TCC binds ad-hoc signed apps to their binary hash (`cdhash`), rebuilding locally after editing Swift code can invalidate an existing TCC grant. To make permissions persist across rebuilds:
1. Open **Keychain Access** → **Certificate Assistant → Create a Certificate…**
2. Name it `SnapRay Local Dev`, set **Identity Type** to *Self Signed Root* and **Certificate Type** to *Code Signing*.
3. Double-click the certificate → **Trust** → set **Code Signing** to *Always Trust*.

`scripts/build-helper.sh` automatically detects `SnapRay Local Dev` (or `SNAPRAY_SIGN_IDENTITY` / an `Apple Development` certificate) and signs `SnapRayHelper.app` with it.

---

## Keyboard Shortcuts / 快捷键一览

| Phase / 阶段 | Shortcut / 快捷键 | Action / 功能 |
| --- | --- | --- |
| Hover / 悬停 | `Drag` | Freehand region select (auto-snaps to window, UI & visual borders) / 自由框选（自动磁吸边框） |
| Hover / 悬停 | Move near border + `Click` | Capture window / element / screen / 靠近边缘单击选定窗口或控件 |
| Hover / 悬停 | `Space` | Toggle window/element highlight anywhere / 随时切换选窗口模式 |
| Hover / 悬停 | `Tab` / `Scroll` | Cycle element → window → full screen / 切换层级 |
| Hover / 悬停 | Hold `⌥ Option` | Window-only snap / 仅贴合窗口 |
| Drag / 拖选 | Hold `⌘ Command` | Temporarily disable magnetic & visual snap / 临时关闭磁吸 |
| Selected / 已选 | `E` / `R` / `C` | Edit in-place / Record MP4 / Toggle macOS rounded corners |
| Selected & Edit | `⌘C` / `Enter` / `Double-click` | Copy to clipboard / 复制到剪贴板 |
| Selected & Edit | `⌘S` / `⇧⌘S` | Quick Save / Save As |
| Edit / 编辑 | `1`–`8` | Rect / Ellipse / Arrow / Line / Pen / Highlighter / Text / Step |
| Edit / 编辑 | `M` / `V` | Mosaic (Pixelate / Blur / Solid) / Select & Move |
| Edit / 编辑 | `[` `]` / `Scroll` | Resize Step Number badge / 调节序号尺寸 |
| Edit / 编辑 | `⌘Z` / `⇧⌘Z` / `⌫` | Undo / Redo / Delete selected annotation |
| Global / 全局 | `Esc` / `Right-click` | Cancel capture / 取消 |

---

## Project Structure / 项目结构

```text
raycast-snapray/
├── package.json                  # Raycast extension manifest & preferences
├── src/
│   ├── capture.ts                # No-view hotkey trigger command
│   ├── history.tsx               # Capture History Grid command
│   ├── setup.tsx                 # Permissions & Setup command
│   └── lib/helper.ts             # Config sync, LaunchServices bridge & history store
├── native/
│   ├── Package.swift             # SwiftPM manifest (macOS 14+)
│   ├── Sources/SnapRayCore/      # Pure testable geometry, visual edge detector, rounded mask, annotation & mosaic engine
│   ├── Sources/SnapRayHelper/    # Native LSUIElement app (ScreenCaptureKit, AXUIElement, overlay canvas, SwiftUI HUDs, MP4 recorder)
│   └── Tests/SnapRayHelperTests/ # Unit tests (`npm run test:native`)
└── scripts/
    ├── build-helper.sh           # Builds, packages, signs & registers SnapRayHelper.app
    └── generate-icon.swift       # CoreGraphics 512x512 icon generator
```

## Development & Tests / 开发与测试

```bash
# Run native Swift unit tests
npm run test:native

# Force rebuild & re-sign SnapRayHelper.app
bash scripts/build-helper.sh --force

# Typecheck & build Raycast extension
npx tsc --noEmit && npm run build
```

## License

[MIT](LICENSE) © 2026 Rhythmicc
