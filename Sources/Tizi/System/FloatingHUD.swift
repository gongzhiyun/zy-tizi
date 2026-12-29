import AppKit
import SwiftUI

/// Non-activating translucent macOS HUD banner shown briefly when global hotkeys trigger
/// while the main window is closed or in the background.
@MainActor
final class FloatingHUDController {
    static let shared = FloatingHUDController()

    private var panel: NSPanel?
    private var hostingView: NSHostingView<FloatingHUDView>?
    private var hideTask: Task<Void, Never>?
    private var showGeneration = 0

    private init() {}

    func show(symbol: String, title: String, subtitle: String? = nil, tint: Color = .green) {
        hideTask?.cancel()
        showGeneration &+= 1
        let generation = showGeneration
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        let content = FloatingHUDView(symbol: symbol, title: title, subtitle: subtitle, tint: tint)
        let hosting: NSHostingView<FloatingHUDView>
        if let existingHosting = hostingView {
            existingHosting.rootView = content
            existingHosting.invalidateIntrinsicContentSize()
            hosting = existingHosting
        } else {
            let created = NSHostingView(rootView: content)
            hostingView = created
            hosting = created
        }
        let size = hosting.fittingSize

        let targetPanel: NSPanel
        if let existing = panel {
            targetPanel = existing
        } else {
            let p = NSPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .statusBar
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.contentView = hosting
            panel = p
            targetPanel = p
        }

        let pointer = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let screen = targetScreen {
            let visible = screen.visibleFrame
            let x = visible.midX - size.width / 2
            let finalY = visible.maxY - size.height - 20
            let startY = reduceMotion ? finalY : finalY + 6
            targetPanel.setFrame(NSRect(x: x, y: startY, width: size.width, height: size.height), display: true)
            targetPanel.alphaValue = reduceMotion ? 1 : 0
            targetPanel.orderFrontRegardless()
            if !reduceMotion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    targetPanel.animator().alphaValue = 1
                    targetPanel.animator().setFrameOrigin(NSPoint(x: x, y: finalY))
                }
            }
        } else {
            targetPanel.alphaValue = 1
            targetPanel.orderFrontRegardless()
        }

        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled, self.showGeneration == generation else { return }
            if reduceMotion {
                targetPanel.orderOut(nil)
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.22
                    targetPanel.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    Task { @MainActor in
                        guard self?.showGeneration == generation else { return }
                        targetPanel.orderOut(nil)
                    }
                })
            }
        }
    }
}

private struct FloatingHUDView: View {
    let symbol: String
    let title: String
    let subtitle: String?
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.15))
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 16)
        .padding(.vertical, 8)
        .tiziFloatingMaterial(in: Capsule())
        .padding(12)
    }
}
