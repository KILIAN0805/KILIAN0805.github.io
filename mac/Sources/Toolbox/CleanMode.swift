import SwiftUI
import AppKit
import ApplicationServices

/// Putzmodus: sperrt Tastatur, Trackpad-Bewegung und/oder Klicks per Event-Tap, bis das Wort getippt ist oder die Zeit um ist.
final class CleanMode: ObservableObject {
    static let shared = CleanMode()
    @AppStorage("cleanKeys") var keys = true
    @AppStorage("cleanMove") var move = true
    @AppStorage("cleanClicks") var clicks = true
    @AppStorage("cleanBlack") var black = false
    @AppStorage("cleanWord") var word = "FERTIG"
    @AppStorage("cleanMinutes") var minutes = 3

    @Published var active = false
    @Published var typed = 0
    @Published var end = Date()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var overlays: [NSWindow] = []
    private var timer: Timer?

    static func cleanWord(_ w: String) -> String {
        let s = String(w.uppercased().filter { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }.prefix(12))
        return s.count >= 3 ? s : "FERTIG"
    }

    /// Ohne Bedienungshilfen-Freigabe darf keine App Eingaben abfangen – dann fragt macOS einmal nach.
    var trusted: Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    func start() {
        guard !active else { return }
        word = Self.cleanWord(word)
        guard trusted else { return }
        var mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        if move { for t: CGEventType in [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged] { mask |= 1 << t.rawValue } }
        if clicks {
            for t: CGEventType in [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel] { mask |= 1 << t.rawValue }
            mask |= 1 << 29   // Gesten (Zoom, Wischen) des Trackpads
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                        callback: { _, type, event, ref in
                                            let m = Unmanaged<CleanMode>.fromOpaque(ref!).takeUnretainedValue()
                                            return m.handle(type, event)
                                        }, userInfo: me) else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        typed = 0; end = Date().addingTimeInterval(Double(max(1, min(30, minutes))) * 60); active = true
        showOverlays()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            if Date() >= self.end { self.stop() } else { self.objectWillChange.send() }
        }
    }

    func stop() {
        guard active else { return }
        active = false
        timer?.invalidate(); timer = nil
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS schaltet einen trödelnden Tap ab – sofort wieder an, sonst wäre die Sperre weg
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return nil
        }
        switch type {
        case .keyDown:
            let ch = (NSEvent(cgEvent: e)?.charactersIgnoringModifiers ?? "").uppercased()
            let w = Array(word)
            if let c = ch.first, c.isLetter || c.isNumber {
                if typed < w.count, c == w[typed] { typed += 1 } else { typed = c == w.first ? 1 : 0 }
                if typed >= w.count { DispatchQueue.main.async { self.stop() }; return nil }
            } else { typed = 0 }
            return keys ? nil : Unmanaged.passUnretained(e)
        case .keyUp, .flagsChanged:
            return keys ? nil : Unmanaged.passUnretained(e)
        default:
            return nil   // nur angemeldete Maus-Ereignisse kommen hier an
        }
    }

    private func showOverlays() {
        for (i, screen) in NSScreen.screens.enumerated() {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = NSColor.black.withAlphaComponent(black ? 1 : 0.78)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.ignoresMouseEvents = clicks
            if i == 0 { w.contentView = NSHostingView(rootView: CleanOverlayView(m: self)) }
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            overlays.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct CleanOverlayView: View {
    @ObservedObject var m: CleanMode
    var body: some View {
        let left = max(0, Int(m.end.timeIntervalSinceNow))
        VStack(spacing: 18) {
            Text("Gesperrt: " + [m.keys ? "Tastatur" : nil, m.move ? "Trackpad" : nil, m.clicks ? "Klicks" : nil].compactMap { $0 }.joined(separator: ", "))
                .font(.title3).foregroundStyle(.gray)
            HStack(spacing: 6) {
                ForEach(Array(m.word.enumerated()), id: \.offset) { i, c in
                    Text(String(c)).font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(i < m.typed ? Color.accentColor : .white)
                }
            }
            Text("zum Entsperren tippen").foregroundStyle(.gray)
            Text("Endet von selbst in \(left / 60):\(String(format: "%02d", left % 60))").foregroundStyle(.gray).monospacedDigit()
            if !m.clicks { Button("Entsperren") { m.stop() }.controlSize(.large).buttonStyle(.borderedProminent) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CleanSettingsView: View {
    @ObservedObject var m = CleanMode.shared
    var close: () -> Void
    var body: some View {
        Form {
            Section("Sperren") {
                Toggle("Tastatur", isOn: $m.keys)
                Toggle("Trackpad und Maus bewegen", isOn: $m.move)
                Toggle("Klicken und Scrollen", isOn: $m.clicks)
                Toggle("Bildschirm schwarz (zeigt Flecken)", isOn: $m.black)
            }
            Section("Entsperren") {
                TextField("Wort tippen", text: $m.word)
                Stepper("Spätestens nach \(m.minutes) Min.", value: $m.minutes, in: 1...30)
            }
            HStack {
                Spacer()
                Button("Abbrechen", action: close)
                Button("Sperren") {
                    close()
                    // kurz warten, damit der Klick auf „Sperren“ nicht schon mitzählt
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { m.start() }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(!(m.keys || m.move || m.clicks))
            }
        }
        .formStyle(.grouped).frame(width: 380)
    }
}

enum CleanWindow {
    static var win: NSWindow?
    static func open() {
        win?.close()
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Putzmodus"; w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: CleanSettingsView(close: { w.close() }))
        w.setContentSize(w.contentView!.fittingSize)
        w.center(); win = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    }
}
