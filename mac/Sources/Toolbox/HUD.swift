import SwiftUI
import AppKit

/// Kurze Einblendung unten in der Mitte, wie bei der Lautstärke von macOS.
enum HUD {
    private static var panel: NSPanel?
    private static var hide: DispatchWorkItem?

    static func show(symbol: String, text: String) {
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 56), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.level = .statusBar; p.ignoresMouseEvents = true; p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .transient]
            return p
        }()
        panel = p
        p.contentView = NSHostingView(rootView:
            HStack(spacing: 10) { Image(systemName: symbol).font(.title2); Text(text).font(.headline) }
                .frame(width: 200, height: 56)
                .modifier(PanelBackground(radius: 28)))
        if let f = NSScreen.main?.visibleFrame { p.setFrameOrigin(NSPoint(x: f.midX - 100, y: f.minY + 90)) }
        p.alphaValue = 1; p.orderFrontRegardless()
        hide?.cancel()
        let w = DispatchWorkItem { NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 }) { p.orderOut(nil) } }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: w)
    }
}
