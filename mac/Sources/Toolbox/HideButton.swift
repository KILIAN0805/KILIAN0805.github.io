import AppKit
import SwiftUI

/// Kleiner runder Knopf auf dem Schreibtisch: blendet alle Widgets, die Leiste und auf Wunsch die Schreibtisch-Symbole aus.
final class HideButtonView: NSView {
    var onClick: () -> Void = {}
    var onMenu: (NSEvent) -> Void = { _ in }
    var allOff = false { didSet { needsDisplay = true } }
    private var hover = false
    private var lastActive = Date()
    private var timer: Timer?
    /// Knopf ohne Maus: 0 immer sichtbar, 1 ganz leicht, 2 unsichtbar
    static var fadeMode: Int { get { UserDefaults.standard.object(forKey: "deskBtnFade") as? Int ?? 1 } set { UserDefaults.standard.set(newValue, forKey: "deskBtnFade") } }
    func startFade() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self, let w = self.window else { return }
            let rest: CGFloat = Self.fadeMode == 0 ? 1 : Self.fadeMode == 1 ? 0.28 : 0.02
            let target: CGFloat = self.hover || Date().timeIntervalSince(self.lastActive) < 3 ? 1 : rest
            if abs(w.alphaValue - target) > 0.01 { w.alphaValue += (target - w.alphaValue) * (target > w.alphaValue ? 0.5 : 0.12) }
        }
    }
    private var start: NSPoint = .zero
    private var moved = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ r: NSRect) {
        let c = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
        NSColor(white: 0.12, alpha: hover ? 0.85 : (allOff ? 0.5 : 0.62)).setFill(); c.fill()
        NSColor(white: 1, alpha: 0.25).setStroke(); c.lineWidth = 1; c.stroke()
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        if let img = NSImage(systemSymbolName: allOff ? "eye" : "eye.slash", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            let tinted = NSImage(size: img.size, flipped: false) { rect in
                img.draw(in: rect); NSColor(white: 1, alpha: self.hover ? 1 : 0.88).set(); rect.fill(using: .sourceAtop); return true
            }
            tinted.draw(in: NSRect(x: (bounds.width - img.size.width) / 2, y: (bounds.height - img.size.height) / 2, width: img.size.width, height: img.size.height))
        }
    }
    override func mouseEntered(with e: NSEvent) { hover = true; window?.alphaValue = 1; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hover = false; lastActive = Date(); needsDisplay = true }
    override func mouseDown(with e: NSEvent) { start = NSEvent.mouseLocation; moved = false }
    override func mouseDragged(with e: NSEvent) {
        guard let w = window else { return }
        let p = NSEvent.mouseLocation
        if !moved && abs(p.x - start.x) + abs(p.y - start.y) < 4 { return }
        moved = true
        w.setFrameOrigin(NSPoint(x: w.frame.origin.x + p.x - start.x, y: w.frame.origin.y + p.y - start.y))
        start = p
    }
    override func mouseUp(with e: NSEvent) {
        if moved, let w = window { UserDefaults.standard.set([w.frame.origin.x, w.frame.origin.y], forKey: "deskBtnPos") }
        else { onClick() }
    }
    override func rightMouseDown(with e: NSEvent) { onMenu(e) }
}

final class HideButton {
    static let shared = HideButton()
    private var panel: NSPanel?
    private var view: HideButtonView?

    func apply() {
        let m = DesktopModel.shared
        guard m.buttonOn else { panel?.orderOut(nil); return }
        if panel == nil {
            let d: CGFloat = 32
            let f = NSScreen.main?.visibleFrame ?? .zero
            var o = NSPoint(x: f.maxX - d - 16, y: f.minY + 16)
            if let a = UserDefaults.standard.array(forKey: "deskBtnPos") as? [Double], a.count == 2 { o = NSPoint(x: a[0], y: a[1]) }
            let p = NSPanel(contentRect: NSRect(origin: o, size: NSSize(width: d, height: d)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 2)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            let v = HideButtonView(frame: NSRect(x: 0, y: 0, width: d, height: d))
            v.onClick = { DesktopModel.shared.toggleAll() }
            v.startFade()
            v.onMenu = { e in
                let menu = NSMenu()
                let a = NSMenuItem(title: m.allHidden ? "Alles einblenden" : "Alles ausblenden", action: #selector(HideButton.toggle), keyEquivalent: ""); a.target = self
                let i = NSMenuItem(title: "Schreibtisch-Symbole mit ausblenden", action: #selector(HideButton.icons), keyEquivalent: ""); i.target = self; i.state = m.hideIcons ? .on : .off
                let r = NSMenuItem(title: "Knopf entfernen", action: #selector(HideButton.remove), keyEquivalent: ""); r.target = self
                let vis = NSMenuItem(title: "Knopf, wenn die Maus weg ist", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                for (n, t) in ["Immer sichtbar", "Ganz leicht", "Unsichtbar (erscheint bei Maus drüber)"].enumerated() {
                    let it = NSMenuItem(title: t, action: #selector(HideButton.setFade(_:)), keyEquivalent: ""); it.target = self; it.tag = n; it.state = HideButtonView.fadeMode == n ? .on : .off
                    sub.addItem(it)
                }
                vis.submenu = sub
                menu.items = [a, i, vis, .separator(), r]
                NSMenu.popUpContextMenu(menu, with: e, for: v)
            }
            p.contentView = v
            panel = p; view = v
        }
        view?.allOff = m.allHidden
        panel?.orderFront(nil)
    }
    @objc func toggle() { DesktopModel.shared.toggleAll() }
    @objc func icons() { DesktopModel.shared.hideIcons.toggle() }
    @objc func remove() { DesktopModel.shared.buttonOn = false }
    @objc func setFade(_ s: NSMenuItem) { HideButtonView.fadeMode = s.tag }
}
